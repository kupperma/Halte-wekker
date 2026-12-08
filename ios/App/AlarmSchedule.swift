import Foundation

/// (0.54.19) The school wake-up's one source of truth: the week's plan and the days that are off decide the exact set of
/// alarms and wake-up notifications the phone should hold, and what it does hold is made to match. Before this, each
/// alarm had a new random id that only the day's record knew, and nothing ever looked at what was really set: an id the
/// record lost (a plan cut off before it saved, a cancel that failed without a word) left an alarm that turning the day
/// off, planning again and opening the app all missed, so it rang (8 Dec: twice, on a day turned off).
///
/// Now a day's alarm has the day's own id (`wakeId`), so it can always be taken away by the day alone, and `reconcile`
/// (each plan, a day turned off, the app starting or coming to the front) removes whatever the plan doesn't want: an old
/// alarm with an id of before, one for a day that is off, one at a time the plan no longer has, a second one for a day,
/// and a day-off's "Leave now", morning check and repeat notifications. Plain values (times in seconds since 1970),
/// tested against docs/alarm-schedule-vectors.json; Android checks the same (`AlarmScheduleTest`).
enum AlarmSchedule {
    /// The fallback's notifications a day ("wake-<day>-0…2"), two minutes apart (as `AlarmStop.wakeCount`).
    static let repeats = 3
    static let repeatGap: Double = 120
    static let testDay = "test"

    /// One school day as the plan has it: its alarm's time (nil: none planned) and whether the day is off.
    struct Day: Equatable {
        var day: String
        var alarm: Double?
        var off: Bool
    }

    /// Something set on the phone: an AlarmKit alarm (its id) or a pending notification (its identifier).
    struct Pending: Equatable {
        var id: String
        var at: Double?
        var alerting = false
    }

    /// An alarm the plan wants set.
    struct Want: Equatable {
        var day: String
        var at: Double
    }

    /// Why something goes.
    enum Why: String, Equatable {
        case old            // an alarm whose id no plan knows (set before the day's own ids, or lost)
        case off            // the day is off
        case unplanned      // no alarm planned for that day (or no such day in the plan)
        case stale          // at a time the plan no longer has
        case twice          // a second one for the same day
    }

    struct Removal: Equatable {
        var id: String
        var day: String?
        var why: Why
    }

    struct Plan: Equatable {
        var remove: [Removal] = []
        var add: [Want] = []
        var keep: [String] = []
        var nothing: Bool { remove.isEmpty && add.isEmpty }
    }

    // MARK: ids

    /// The day's own alarm id: a UUID made from the day ("2026-12-08"), the same each time (FNV-1a over two salts, with
    /// the version and variant bits of a name-based UUID). Upper case, as `UUID().uuidString`.
    static func wakeId(_ day: String) -> String {
        let a = fnv("hw-wake|" + day), b = fnv("hw-wake2|" + day)
        var bytes: [UInt8] = []
        for h in [a, b] { for k in 0..<8 { bytes.append(UInt8((h >> UInt64(56 - 8 * k)) & 0xff)) } }
        bytes[6] = (bytes[6] & 0x0f) | 0x50
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        let hex: String = bytes.map { String(format: "%02X", $0) }.joined()
        let parts: [String] = [String(hex.prefix(8)), sub(hex, 8, 4), sub(hex, 12, 4), sub(hex, 16, 4), sub(hex, 20, 12)]
        return parts.joined(separator: "-")
    }

    /// The fallback's notification ids for a day.
    static func noteIds(_ day: String) -> [String] { (0..<repeats).map { "wake-\(day)-\($0)" } }

    /// The other notifications of a school morning, by day: "Leave now" and the morning check.
    static func morningIds(_ day: String) -> [String] { ["leavenow-\(day)", "leavenow-\(day)-x", "morningcheck-\(day)"] }

    // MARK: the decision

    /// The alarms the plan wants set: a day that's on, with an alarm planned more than a minute ahead.
    static func want(_ days: [Day], now: Double) -> [Want] {
        days.filter { !$0.off && ($0.alarm ?? -1) > now + 60 }.map { Want(day: $0.day, at: $0.alarm ?? 0) }.sorted { $0.day < $1.day }
    }

    /// What to remove and what to set so that the phone holds exactly what `days` wants. A ringing alarm and the test
    /// alarm are left alone (opening the app stops a ringing one).
    static func reconcile(days: [Day], pending: [Pending], now: Double) -> Plan {
        var byDay: [String: Day] = [:]
        for d in days where byDay[d.day] == nil { byDay[d.day] = d }
        var alarmDay: [String: String] = [:]
        for d in days { alarmDay[wakeId(d.day)] = d.day }
        let testId: String = wakeId(testDay)
        var out = Plan()
        var coveredByAlarm = Set<String>(), notesKept: [String: [String]] = [:]
        for p in pending.sorted(by: { $0.id < $1.id }) {
            if p.alerting || p.id == testId || p.id.hasPrefix("wake-\(testDay)-") { out.keep.append(p.id); continue }
            if let m = morningDay(p.id) {
                if byDay[m]?.off == true { out.remove.append(Removal(id: p.id, day: m, why: .off)) } else { out.keep.append(p.id) }
                continue
            }
            if let (day, i) = noteDay(p.id) {
                if let why = problem(byDay[day], at: p.at, offset: Double(i) * repeatGap) {
                    out.remove.append(Removal(id: p.id, day: day, why: why))
                } else {
                    notesKept[day, default: []].append(p.id)
                }
                continue
            }
            guard let day = alarmDay[p.id.uppercased()] else {
                out.remove.append(Removal(id: p.id, day: nil, why: .old)); continue
            }
            if let why = problem(byDay[day], at: p.at, offset: 0) {
                out.remove.append(Removal(id: p.id, day: day, why: why))
            } else if coveredByAlarm.contains(day) {
                out.remove.append(Removal(id: p.id, day: day, why: .twice))
            } else {
                coveredByAlarm.insert(day); out.keep.append(p.id)
            }
        }
        // a day with a real alarm needs no notifications as well
        var coveredByNotes = Set<String>()
        for (day, ids) in notesKept.sorted(by: { $0.key < $1.key }) {
            if coveredByAlarm.contains(day) {
                for id in ids.sorted() { out.remove.append(Removal(id: id, day: day, why: .twice)) }
            } else {
                out.keep += ids.sorted()
                if ids.contains("wake-\(day)-0") { coveredByNotes.insert(day) }
            }
        }
        out.add = want(days, now: now).filter { !coveredByAlarm.contains($0.day) && !coveredByNotes.contains($0.day) }
        out.keep.sort()
        return out
    }

    /// What's wrong with something set for `d` at `at` (`offset` after the alarm's time), if anything.
    private static func problem(_ d: Day?, at: Double?, offset: Double) -> Why? {
        guard let d else { return Why.unplanned }
        if d.off { return .off }
        guard let a = d.alarm else { return Why.unplanned }
        guard let t = at, minute(t) == minute(a + offset) else { return .stale }
        return nil
    }

    private static func minute(_ t: Double) -> Int { Int((t / 60).rounded(.down)) }

    /// "wake-2026-12-08-1" → ("2026-12-08", 1).
    static func noteDay(_ id: String) -> (String, Int)? {
        guard id.hasPrefix("wake-") else { return nil }
        let rest = String(id.dropFirst(5))
        guard let dash = rest.lastIndex(of: "-"), let i = Int(rest[rest.index(after: dash)...]) else { return nil }
        let day = String(rest[..<dash])
        return day.count == 10 ? (day, i) : nil
    }

    /// "leavenow-2026-12-08", "leavenow-2026-12-08-x", "morningcheck-2026-12-08" → "2026-12-08".
    static func morningDay(_ id: String) -> String? {
        for pre in ["leavenow-", "morningcheck-"] where id.hasPrefix(pre) {
            let day = String(id.dropFirst(pre.count).prefix(10))
            return day.count == 10 ? day : nil
        }
        return nil
    }

    // MARK: the screen

    /// The school line at the top of Your day / Your week, from the plan as it is now (not an old notification):
    /// "No school alarm Tuesday" when the day is off, else its alarm, when to leave and the first class.
    static func header(dayWord: String, off: Bool, offWhy: String?, alarm: String?, leave: String?, classStart: String, title: String) -> (title: String, body: String) {
        if off {
            return ("No school alarm \(dayWord)", offWhy.map { "Off: you’re \($0)" } ?? "Off for this day · first class \(classStart) \(title)")
        }
        let t: String = alarm.map { "School alarm \(dayWord) \($0)" } ?? "School alarm \(dayWord): set once the trip is planned"
        let b: String = [leave.map { "Leave \($0)" }, "first class \(classStart) \(title)"].compactMap { $0 }.joined(separator: " · ")
        return (t, b)
    }

    /// The notifications that told of a school alarm being set or moved: an old plan once a newer one is there.
    static func isPlanNotice(_ key: String) -> Bool { key.hasPrefix("school-set-") || key.hasPrefix("school-move-") }

    // MARK: helpers

    private static func fnv(_ s: String) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in s.utf8 { h ^= UInt64(b); h = h &* 0x0000_0100_0000_01b3 }
        return h
    }

    private static func sub(_ s: String, _ from: Int, _ n: Int) -> String {
        let a = s.index(s.startIndex, offsetBy: from)
        return String(s[a..<s.index(a, offsetBy: n)])
    }
}
