import Foundation

/// (0.54.5, Android 0.21.5 `Ics`) A calendar link's iCal (ICS) text read, plain and tested against docs/ics-vectors.json:
/// the VEVENTs (their title, room, start, end, all-day, cancelled), with TZID times (an IANA name, the Windows names
/// Outlook writes, or the calendar's X-WR-TIMEZONE, else Amsterdam), and repeats expanded (`IcsExpand`). No network:
/// the store fetches and keeps the text (`CalLinkStore`).
///
/// Times inside are "local seconds": a wall-clock time as days since 1970-01-01 × 86400 plus the seconds of the day,
/// in the event's zone (the same arithmetic as java.time's LocalDateTime on Android).
enum Ics {
    static let amsterdam = TimeZone(identifier: "Europe/Amsterdam") ?? .current
    static let utc = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0)!
    static let maxBytes = 5 * 1024 * 1024

    /// One VEVENT as written.
    struct Event: Sendable {
        var uid: String
        var title: String
        var location: String?
        /// The start as written, in `zone` (all-day: midnight of its date), in local seconds.
        var start: Int
        var zone: TimeZone
        /// Seconds from start to end (all-day: whole days × 86400).
        var duration: Int
        var allDay: Bool
        var cancelled: Bool
        var rrule: [String: String]?
        /// EXDATEs in local seconds in `zone` (all-day: midnight).
        var exdates: Set<Int>
        /// RECURRENCE-ID: this one replaces the repeat of its master that started then.
        var recurrenceId: Int?
    }

    struct Feed: Sendable {
        var name: String?
        var events: [Event]
        var isCalendar: Bool
    }

    // MARK: dates

    /// Days since 1970-01-01 of a civil date (proleptic Gregorian).
    static func days(_ y: Int, _ m: Int, _ d: Int) -> Int {
        let yy = m <= 2 ? y - 1 : y
        let era = (yy >= 0 ? yy : yy - 399) / 400
        let yoe = yy - era * 400
        let mp = (m + 9) % 12
        let doy = (153 * mp + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146097 + doe - 719468
    }

    /// The civil date of a day number.
    static func civil(_ z0: Int) -> (y: Int, m: Int, d: Int) {
        let z = z0 + 719468
        let era = (z >= 0 ? z : z - 146096) / 146097
        let doe = z - era * 146097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, d)
    }

    static func daysIn(_ y: Int, _ m: Int) -> Int {
        switch m {
        case 2: return (y % 4 == 0 && y % 100 != 0) || y % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    static func floorDiv(_ a: Int, _ b: Int) -> Int { a >= 0 ? a / b : -((-a + b - 1) / b) }
    static func day(_ local: Int) -> Int { floorDiv(local, 86400) }
    /// Monday 0 … Sunday 6.
    static func weekday(_ day: Int) -> Int { ((day % 7) + 7 + 3) % 7 }

    /// A wall-clock time in `tz` as Unix seconds.
    static func toUTC(_ local: Int, _ tz: TimeZone) -> Int {
        let guess = local - tz.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(local)))
        let off = tz.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(guess)))
        let t = local - off
        // near a change of the clocks the first guess can be an hour off: check once more
        let off2 = tz.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(t)))
        return off2 == off ? t : local - off2
    }

    /// Unix seconds as the wall-clock time in `tz`.
    static func toLocal(_ utc: Int, _ tz: TimeZone) -> Int {
        utc + tz.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(utc)))
    }

    // MARK: reading

    /// Outlook and Exchange write Windows zone names; the ones a Dutch student meets, and a few more.
    private static let windowsZones: [String: String] = [
        "w. europe standard time": "Europe/Amsterdam", "romance standard time": "Europe/Paris",
        "central europe standard time": "Europe/Budapest", "central european standard time": "Europe/Warsaw",
        "gmt standard time": "Europe/London", "greenwich standard time": "Atlantic/Reykjavik",
        "e. europe standard time": "Europe/Chisinau", "fle standard time": "Europe/Helsinki",
        "utc": "UTC", "coordinated universal time": "UTC",
        "eastern standard time": "America/New_York", "central standard time": "America/Chicago",
        "mountain standard time": "America/Denver", "pacific standard time": "America/Los_Angeles",
    ]

    /// A TZID (or X-WR-TIMEZONE) as a zone: as written, its last two parts ("/mozilla.org/…/Europe/Amsterdam"), a Windows name.
    static func zone(_ id: String?, fallback: TimeZone) -> TimeZone {
        guard var raw = id?.trimmingCharacters(in: .whitespaces) else { return fallback }
        raw = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        while raw.hasPrefix("/") { raw.removeFirst() }
        guard !raw.isEmpty else { return fallback }
        if let z = TimeZone(identifier: raw) { return z }
        let parts = raw.split(separator: "/").map(String.init)
        if parts.count > 2, let z = TimeZone(identifier: parts.suffix(2).joined(separator: "/")) { return z }
        if let w = windowsZones[raw.lowercased()], let z = TimeZone(identifier: w) { return z }
        return fallback
    }

    /// Lines unfolded (a line that starts with a space or a tab goes on the one before), CRLF or LF.
    static func unfold(_ text: String) -> [String] {
        let t = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var out: [String] = []
        for raw in t.components(separatedBy: "\n") {
            if (raw.hasPrefix(" ") || raw.hasPrefix("\t")), !out.isEmpty {
                out[out.count - 1] += raw.dropFirst()
            } else if !raw.isEmpty {
                out.append(raw)
            }
        }
        return out
    }

    /// A content line: its name (upper case), its parameters (names upper case) and its value.
    struct Line { var name: String; var params: [String: String]; var value: String }

    static func line(_ s: String) -> Line? {
        let b = Array(s.utf8)
        var inQ = false
        var colon = -1
        for (i, ch) in b.enumerated() {
            if ch == 34 { inQ.toggle() } else if ch == 58 && !inQ { colon = i; break }
        }
        guard colon > 0 else { return nil }
        var parts: [String] = []
        var cur: [UInt8] = []
        inQ = false
        for ch in b[0..<colon] {
            if ch == 34 { inQ.toggle(); continue }
            if ch == 59 && !inQ { parts.append(String(decoding: cur, as: UTF8.self)); cur = [] } else { cur.append(ch) }
        }
        parts.append(String(decoding: cur, as: UTF8.self))
        var params: [String: String] = [:]
        for p in parts.dropFirst() {
            guard let eq = p.firstIndex(of: "="), eq > p.startIndex else { continue }
            params[String(p[..<eq]).uppercased()] = String(p[p.index(after: eq)...])
        }
        let value = String(decoding: b[(colon + 1)...], as: UTF8.self)
        return Line(name: parts[0].trimmingCharacters(in: .whitespaces).uppercased(), params: params, value: value)
    }

    /// TEXT unescaped: \n, \, \; \\ .
    static func text(_ v: String) -> String {
        var out = ""
        var esc = false
        for ch in v {
            if esc {
                out.append(ch == "n" || ch == "N" ? "\n" : ch)
                esc = false
            } else if ch == "\\" {
                esc = true
            } else {
                out.append(ch)
            }
        }
        if esc { out.append("\\") }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A DATE or DATE-TIME value: the local time (local seconds), whether it's a date, and whether it's UTC ("Z").
    struct Stamp { var local: Int; var date: Bool; var utc: Bool }

    static func stamp(_ raw: String) -> Stamp? {
        let v = Array(raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "-", with: "").replacingOccurrences(of: ":", with: ""))
        func num(_ a: Int, _ n: Int) -> Int? {
            guard a + n <= v.count else { return nil }
            let s = String(v[a..<(a + n)])
            guard s.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            return Int(s)
        }
        guard v.count >= 8, let y = num(0, 4), let m = num(4, 2), let d = num(6, 2), (1...12).contains(m), d >= 1, d <= daysIn(y, m) else { return nil }
        let base = days(y, m, d) * 86400
        if v.count == 8 { return Stamp(local: base, date: true, utc: false) }
        guard v.count >= 15, v[8] == "T", let h = num(9, 2), let mi = num(11, 2), let se = num(13, 2), h < 24, mi < 60, se < 60 else { return nil }
        let z = v.last == "Z" || v.last == "z"
        return Stamp(local: base + h * 3600 + mi * 60 + se, date: false, utc: z)
    }

    /// A stamp in the event's zone: UTC ones moved into it, TZID ones read in their own zone and moved into it.
    private static func inZone(_ s: Stamp, _ tzid: String?, _ eventZone: TimeZone, _ fallback: TimeZone) -> Int {
        if s.date { return s.local }
        if s.utc { return toLocal(s.local, eventZone) }
        if let tzid {
            let z = zone(tzid, fallback: fallback)
            return z.identifier == eventZone.identifier ? s.local : toLocal(toUTC(s.local, z), eventZone)
        }
        return s.local
    }

    /// "PT1H30M", "P1D", "-PT15M": seconds.
    static func duration(_ v: String) -> Int? {
        let s = v.trimmingCharacters(in: .whitespaces).uppercased()
        guard let re = try? NSRegularExpression(pattern: "^([+-])?P(?:(\\d+)W)?(?:(\\d+)D)?(?:T(?:(\\d+)H)?(?:(\\d+)M)?(?:(\\d+)S)?)?$"),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        func g(_ i: Int) -> Int {
            guard let r = Range(m.range(at: i), in: s) else { return 0 }
            return Int(s[r]) ?? 0
        }
        let w: Int = g(2) * 7 * 86400
        let d: Int = g(3) * 86400
        let h: Int = g(4) * 3600
        let mi: Int = g(5) * 60
        let total: Int = w + d + h + mi + g(6)
        let neg = Range(m.range(at: 1), in: s).map { s[$0] == "-" } ?? false
        return neg ? -total : total
    }

    static func rrule(_ v: String) -> [String: String] {
        var out: [String: String] = [:]
        for p in v.split(separator: ";") {
            guard let eq = p.firstIndex(of: "="), eq > p.startIndex else { continue }
            out[p[..<eq].trimmingCharacters(in: .whitespaces).uppercased()] = p[p.index(after: eq)...].trimmingCharacters(in: .whitespaces).uppercased()
        }
        return out
    }

    /// The text read: the calendar's name (X-WR-CALNAME, else NAME) and its events. `isCalendar`: it had a VCALENDAR.
    static func parse(_ text: String, fallback: TimeZone = amsterdam) -> Feed {
        let body = text.utf8.count > maxBytes ? String(decoding: Array(text.utf8.prefix(maxBytes)), as: UTF8.self) : text
        var name: String?
        var calZone: TimeZone?
        var isCal = false
        var stack: [String] = []
        var props: [Line] = []
        var events: [Event] = []
        for raw in unfold(body) {
            guard let l = line(raw) else { continue }
            if l.name == "BEGIN" {
                let what = l.value.trimmingCharacters(in: .whitespaces).uppercased()
                if what == "VCALENDAR" { isCal = true }
                stack.append(what)
                if what == "VEVENT" { props = [] }
                continue
            }
            if l.name == "END" {
                let what = l.value.trimmingCharacters(in: .whitespaces).uppercased()
                if what == "VEVENT", stack.last == "VEVENT", let e = event(props, calZone ?? fallback, fallback) { events.append(e) }
                if let i = stack.lastIndex(of: what) { stack.removeSubrange(i...) }
                continue
            }
            switch stack.last {
            case "VCALENDAR"?:
                switch l.name {
                case "X-WR-CALNAME": let t = Ics.text(l.value); name = t.isEmpty ? nil : t
                case "NAME": if name == nil { let t = Ics.text(l.value); name = t.isEmpty ? nil : t }
                case "X-WR-TIMEZONE": calZone = zone(l.value, fallback: fallback)
                default: break
                }
            case "VEVENT"?: props.append(l)
            default: break
            }
        }
        return Feed(name: name, events: events, isCalendar: isCal)
    }

    private static func event(_ props: [Line], _ defaultZone: TimeZone, _ fallback: TimeZone) -> Event? {
        func first(_ n: String) -> Line? { props.first { $0.name == n } }
        guard let dts = first("DTSTART"), let start = stamp(dts.value) else { return nil }
        let allDay = start.date || dts.params["VALUE"]?.uppercased() == "DATE"
        // the event's zone: its TZID, else UTC when written with Z (its repeats keep the UTC time), else the calendar's
        let zone: TimeZone = allDay ? fallback : (start.utc ? utc : Ics.zone(dts.params["TZID"], fallback: defaultZone))
        let local = inZone(start, dts.params["TZID"], zone, defaultZone)
        let dte: Int? = first("DTEND").flatMap { e in stamp(e.value).map { inZone($0, e.params["TZID"], zone, defaultZone) } }
        var dur: Int
        if let dte {
            dur = allDay ? (day(dte) - day(local)) * 86400 : toUTC(dte, zone) - toUTC(local, zone)
        } else {
            dur = first("DURATION").flatMap { duration($0.value) } ?? (allDay ? 86400 : 0)
        }
        dur = max(0, dur)
        var ex = Set<Int>()
        for e in props where e.name == "EXDATE" {
            for v in e.value.split(separator: ",") {
                guard let s = stamp(String(v)) else { continue }
                ex.insert(allDay ? day(s.local) * 86400 : inZone(s, e.params["TZID"], zone, defaultZone))
            }
        }
        let rid: Int? = first("RECURRENCE-ID").flatMap { r in
            stamp(r.value).map { allDay ? day($0.local) * 86400 : inZone($0, r.params["TZID"], zone, defaultZone) }
        }
        let status = first("STATUS")?.value.trimmingCharacters(in: .whitespaces).uppercased()
        let loc = first("LOCATION").map { text($0.value) }
        return Event(uid: first("UID")?.value.trimmingCharacters(in: .whitespaces) ?? "",
                     title: first("SUMMARY").map { text($0.value) } ?? "",
                     location: (loc ?? "").isEmpty ? nil : loc,
                     start: allDay ? day(local) * 86400 : local, zone: zone,
                     duration: allDay && dur == 0 ? 86400 : dur, allDay: allDay, cancelled: status == "CANCELLED",
                     rrule: first("RRULE").map { rrule($0.value) }, exdates: ex, recurrenceId: rid)
    }
}

/// One time an event happens.
struct IcsOccurrence: Equatable, Sendable {
    let title: String
    let location: String?
    let start: Date
    let end: Date
    let allDay: Bool
    let cancelled: Bool
}

/// (0.54.5) Repeats expanded: RRULE FREQ=DAILY, WEEKLY (BYDAY, WKST), MONTHLY and YEARLY (on the start's day), with
/// INTERVAL, UNTIL (a date counts all of its day) and COUNT; EXDATEs left out (they still count); a RECURRENCE-ID event
/// in place of the repeat it replaces. Rules it can't follow (BYMONTHDAY, BYSETPOS, "2TU" in a month) give the first
/// time only. The times that overlap [from, to) come out, sorted.
enum IcsExpand {
    static let maxSteps = 20_000
    private static let dayCodes: [String: Int] = ["MO": 0, "TU": 1, "WE": 2, "TH": 3, "FR": 4, "SA": 5, "SU": 6]

    static func occurrences(_ feed: Ics.Feed, from: Date, to: Date, fallback: TimeZone = Ics.amsterdam) -> [IcsOccurrence] {
        let f = from.timeIntervalSince1970, t = to.timeIntervalSince1970
        var replaced: [String: Set<Int>] = [:]
        for e in feed.events { if let r = e.recurrenceId, !e.uid.isEmpty { replaced[e.uid, default: []].insert(r) } }
        var out: [IcsOccurrence] = []
        for e in feed.events {
            if e.recurrenceId != nil { add(&out, e, e.start, f, t, fallback); continue }
            let skip = e.exdates.union(e.uid.isEmpty ? [] : (replaced[e.uid] ?? []))
            for s in starts(e, to: t, fallback: fallback) where !skip.contains(s) { add(&out, e, s, f, t, fallback) }
        }
        return out.sorted { $0.start != $1.start ? $0.start < $1.start : $0.title < $1.title }
    }

    private static func add(_ out: inout [IcsOccurrence], _ e: Ics.Event, _ local: Int, _ from: Double, _ to: Double, _ fallback: TimeZone) {
        let z = e.allDay ? fallback : e.zone
        let s = Double(Ics.toUTC(local, z))
        let end = e.allDay ? Double(Ics.toUTC(local + (e.duration / 86400) * 86400, z)) : s + Double(e.duration)
        // overlap the window; an event of no length counts at its start
        guard s < to, end > from || (end == s && s >= from) else { return }
        out.append(IcsOccurrence(title: e.title, location: e.location, start: Date(timeIntervalSince1970: s),
                                 end: Date(timeIntervalSince1970: end), allDay: e.allDay, cancelled: e.cancelled))
    }

    /// Every start (local seconds, in the event's zone) up to `to`, the first one included.
    static func starts(_ e: Ics.Event, to: Double, fallback: TimeZone = Ics.amsterdam) -> [Int] {
        guard let r = e.rrule, let freq = r["FREQ"] else { return [e.start] }
        let z = e.allDay ? fallback : e.zone
        let interval = max(1, Int(r["INTERVAL"] ?? "") ?? 1)
        let count = r["COUNT"].flatMap { Int($0) }
        let until: Int? = r["UNTIL"].flatMap { Ics.stamp($0) }.map { (s: Ics.Stamp) -> Int in
            if s.date { return (Ics.day(s.local) + 1) * 86400 - 1 }
            if s.utc { return Ics.toLocal(s.local, z) }
            return s.local
        }
        let unsupported = ["BYMONTHDAY", "BYYEARDAY", "BYWEEKNO", "BYSETPOS", "BYHOUR", "BYMINUTE", "BYMONTH"].contains { r[$0] != nil }
            || (freq != "WEEKLY" && r["BYDAY"] != nil)
        guard !unsupported, ["DAILY", "WEEKLY", "MONTHLY", "YEARLY"].contains(freq) else { return [e.start] }
        var out: [Int] = []
        var n = 0
        func past(_ t: Int) -> Bool {
            if let until, t > until { return true }
            if let count, n >= count { return true }
            return Double(Ics.toUTC(t, z)) >= to
        }
        let d0 = Ics.day(e.start)
        let time = e.start - d0 * 86400
        if freq == "WEEKLY" {
            let wkst = r["WKST"].flatMap { dayCodes[$0] } ?? 0
            var by: [Int] = []
            for code in (r["BYDAY"] ?? "").split(separator: ",") {
                if let d = dayCodes[String(code.trimmingCharacters(in: .whitespaces).suffix(2))], !by.contains(d) { by.append(d) }
            }
            if by.isEmpty { by = [Ics.weekday(d0)] }
            let order = by.sorted { ($0 - wkst + 7) % 7 < ($1 - wkst + 7) % 7 }
            let week0 = d0 - ((Ics.weekday(d0) - wkst + 7) % 7)
            var k = 0
            steps: while k < maxSteps {
                let base = week0 + 7 * interval * k
                for d in order {
                    let t = (base + (d - wkst + 7) % 7) * 86400 + time
                    if t < e.start { continue }
                    if past(t) { break steps }
                    out.append(t); n += 1
                }
                k += 1
            }
        } else {
            let c0 = Ics.civil(d0)
            var k = 0
            while k < maxSteps {
                let t: Int
                switch freq {
                case "DAILY":
                    t = e.start + k * interval * 86400
                default:
                    let months = freq == "MONTHLY" ? k * interval : k * interval * 12
                    let total = c0.y * 12 + (c0.m - 1) + months
                    let y = Ics.floorDiv(total, 12), m = total - y * 12 + 1
                    k += 1
                    // the 31st in a short month (or 29 Feb) doesn't happen that month
                    guard c0.d <= Ics.daysIn(y, m) else { continue }
                    t = Ics.days(y, m, c0.d) * 86400 + time
                    if past(t) { return out }
                    out.append(t); n += 1
                    continue
                }
                k += 1
                if past(t) { break }
                out.append(t); n += 1
            }
        }
        return out
    }
}
