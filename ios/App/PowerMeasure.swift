import Foundation

// (0.56.0, power wave P1 "measure first", Android 0.23.0 `PowerMeasure.kt`) What the battery and data log's new rows and
// shared lines say: what it asked for per kind, background wakes by reason, each watch's cost, lock-screen updates by
// cause, the phone's own meters, the day line and the ride line's new tail. The same words and numbers on both apps,
// checked against docs/power-vectors.json (`PowerMeasureTests`). It changes nothing about GPS, requests, timers, widgets,
// the Live Activity or the alarm: it only reads the counts. Counts, kinds, sizes and durations only: no places, no
// coordinates, no ids, no clock times in the shared lines. Foundation only, so the tests take it whole.

/// Why the app woke with no screen on (docs/power-vectors.json `wakeReasons`, in this order for ties). The iPhone
/// counts refresh, regionExit, regionEnter, backstop and launch (`iPhone`), each only when it woke the app (not while a
/// ride or a watch keeps it running), and launch only for a start no other reason explains. Not widget: its widgets
/// refresh in their own extension, which shares nothing with the app (no App Group: that would be a new entitlement), so
/// the app can't see them.
enum WakeReason: String, CaseIterable, Sendable {
    case refresh, calendar, friends, widget, alarm, regionExit, regionEnter, backstop, boot, clock, launch

    /// The ones the iPhone counts (`BatteryMeter`, `TripManager`'s region events, the background refresh).
    static let iPhone: [WakeReason] = [.refresh, .regionExit, .regionEnter, .backstop, .launch]

    var label: String {
        switch self {
        case .refresh: return "background refresh"
        case .calendar: return "calendar changes"
        case .friends: return "Friends checks"
        case .widget: return "widget reloads"
        case .alarm: return "alarms"
        case .regionExit: return "left a place"
        case .regionEnter: return "reached a place"
        case .backstop: return "ride backstop"
        case .boot: return "restart or update"
        case .clock: return "clock changes"
        case .launch: return "started in the background"
        }
    }
}

/// The watches the log keeps a cost for (`watchKinds`).
enum WatchKind: String, CaseIterable, Sendable {
    /// Fastest trip open or a trip in the dock (`GoStore`): the walk and the wait for the one you want.
    case beforeTrip
    /// A bus line watched.
    case lineWatch
    /// The look after leaving one of your places (auto-start).
    case autoLook

    var label: String {
        switch self {
        case .beforeTrip: return "before a trip"
        case .lineWatch: return "line watch"
        case .autoLook: return "auto-start look"
        }
    }

    /// (iOS) The watch the trip's GPS reason stands for: Fastest trip, a line watch, the look after leaving a place
    /// (nil: a ride, a change, or no watch).
    static func of(_ reason: GPSReason?) -> WatchKind? {
        switch reason {
        case .fastest: return .beforeTrip
        case .lineWatch: return .lineWatch
        case .regionLook: return .autoLook
        case .ride, .change, .home, .walk, nil: return nil
        }
    }
}

/// Why a lock-screen update went (`updateCauses`; `ActivityCadence.Change`, and the stale-date refresh).
enum ActivityCause: String, CaseIterable, Sendable {
    case say, meaningful, look, stale

    var label: String {
        switch self {
        case .say: return "status"
        case .meaningful: return "times and stops"
        case .look: return "distance only"
        case .stale: return "kept fresh"
        }
    }

    /// (iOS) The cause of an update that goes now: what changed when `ActivityCadence` lets it go, else the stale-date
    /// refresh (`LiveStale`, nil: nothing goes). The very decision the trip makes, only named.
    static func of(_ c: ActivityCadence.Change, near: Bool, sinceLast: TimeInterval, refreshDue: Bool) -> ActivityCause? {
        if ActivityCadence.send(c, near: near, sinceLast: sinceLast) {
            switch c {
            case .say: return .say
            case .meaningful: return .meaningful
            case .look: return .look
            case .none: break
            }
        }
        return refreshDue ? .stale : nil
    }
}

/// One watch, from its start to its end: what it cost (like a ride's, from the same counts).
struct WatchCost: Codable, Equatable, Sendable {
    var kind: String
    var start: Date
    var end: Date?
    var batteryStart: Double?
    var batteryEnd: Double?
    var unplugged = true
    var gps: [String: Double] = [:]                  // mode → seconds
    var net: [String: NetCount] = [:]                // CostKind → requests
    var bursts = 0
    var cpu: Double = 0
    var app: String?

    init(kind: String, start: Date, end: Date? = nil, batteryStart: Double? = nil, batteryEnd: Double? = nil, unplugged: Bool = true,
         gps: [String: Double] = [:], net: [String: NetCount] = [:], bursts: Int = 0, cpu: Double = 0, app: String? = nil) {
        self.kind = kind
        self.start = start
        self.end = end
        self.batteryStart = batteryStart
        self.batteryEnd = batteryEnd
        self.unplugged = unplugged
        self.gps = gps
        self.net = net
        self.bursts = bursts
        self.cpu = cpu
        self.app = app
    }

    /// The GPS chip's seconds (best and 10 m).
    var fullGPS: Double { (gps[GPSMode.best.rawValue] ?? 0) + (gps[GPSMode.tenMetres.rawValue] ?? 0) }
    /// Cheap location's seconds (100 m: Wi-Fi and masts).
    var cheap: Double { gps[GPSMode.hundredMetres.rawValue] ?? 0 }
    var requests: Int { net.values.map(\.requests).reduce(0, +) }
    var bytes: Int { net.values.map(\.shown).reduce(0, +) }
    var mobile: Int { net.values.map(\.mobile).reduce(0, +) }
    /// The 2 MB file's requests in it.
    var big: NetCount? { net[CostKind.tripUpdates.rawValue].flatMap { $0.requests > 0 ? $0 : nil } }
    var drop: Double? {
        guard unplugged, let a = batteryStart, let b = batteryEnd, a >= 0, b >= 0 else { return nil }
        return max(0, (a - b) * 100)
    }
    var seconds: Double { max(0, (end ?? start).timeIntervalSince(start)) }
}

/// (iOS) Time behind the screen is either running (the trip's GPS following you with the phone locked, a ride with its
/// keep-alive sound, a background task) or asleep (suspended by iOS: it costs nothing then). Only running counts as
/// "behind"; asleep is kept apart.
enum BehindRule {
    static let front = "fg"
    static let running = "bg"
    static let asleep = "sus"

    /// The bucket the time goes in now (nil: not told yet, not counted).
    static func bucket(foreground: Bool?, running: Bool) -> String? {
        guard let foreground else { return nil }
        if foreground { return front }
        return running ? Self.running : asleep
    }
}

enum PowerReport {
    enum OSUnit: String { case seconds, count, bytes }
    struct OSKey: Equatable { let key: String; let label: String; let unit: OSUnit }

    /// The phone's own meters, in this order (`osKeys`). The iPhone's (MetricKit): gps, cpu, audio, background, cellular.
    static let osKeys: [OSKey] = [
        OSKey(key: "gps", label: "GPS", unit: .seconds), OSKey(key: "radio", label: "mobile radio", unit: .seconds),
        OSKey(key: "cpu", label: "CPU", unit: .seconds), OSKey(key: "audio", label: "audio", unit: .seconds),
        OSKey(key: "background", label: "behind the screen", unit: .seconds), OSKey(key: "fgService", label: "foreground service", unit: .seconds),
        OSKey(key: "wakelock", label: "kept awake", unit: .seconds), OSKey(key: "alarms", label: "wake-up alarms", unit: .count),
        OSKey(key: "jobs", label: "jobs", unit: .count), OSKey(key: "cellular", label: "mobile data", unit: .bytes),
    ]

    private static func d1(_ x: Double) -> String { String(format: "%.1f", x) }

    /// "84 KB" under a MB, else as `BatteryReport.mb`.
    static func size(_ bytes: Int) -> String {
        bytes < 1_048_576 ? "\(Int((Double(max(0, bytes)) / 1024).rounded())) KB" : BatteryReport.mb(bytes)
    }

    // MARK: what it asked for (M1)

    struct Asked: Equatable {
        let kind: CostKind
        let requests: Int
        let bytes: Int
        let value: String
        let detail: String
    }

    /// Today's kinds, the most bytes first (then by key): their size and count, the size of each, how many an hour today
    /// (since midnight, at least 1 h) and a day this week (the days kept of the last 7, from the oldest of them).
    static func asked(today: [String: NetCount], week: [(ago: Int, net: [String: NetCount])], hoursToday: Double) -> [Asked] {
        let days = week.filter { (0...6).contains($0.ago) }
        let span = (days.map(\.ago).max() ?? 0) + 1
        return today.compactMap { k, v -> (CostKind, NetCount)? in
            guard v.requests > 0, let kind = CostKind(rawValue: k) else { return nil }
            return (kind, v)
        }
        .sorted { $0.1.shown != $1.1.shown ? $0.1.shown > $1.1.shown : $0.0.rawValue < $1.0.rawValue }
        .map { kind, n in
            let wk = days.compactMap { $0.net[kind.rawValue] }
            let perDay = Double(wk.map(\.requests).reduce(0, +)) / Double(span)
            let bytesDay = wk.map(\.shown).reduce(0, +) / span
            return Asked(kind: kind, requests: n.requests, bytes: n.shown, value: "\(BatteryReport.mb(n.shown)) · \(n.requests)×",
                         detail: "\(size(n.shown / n.requests)) each · \(d1(Double(n.requests) / max(1, hoursToday))) an hour"
                            + " · \(d1(perDay)) a day this week (\(size(bytesDay)))")
        }
    }

    /// The day line's part of what it asked for: the kinds with requests, the most bytes first (then by key), at most
    /// `askedDayMax` of them ("asked: OVapi bus times (whole country) 12× 24 MB, plans 28× 2.3 MB"); "" with none.
    static func askedDay(_ net: [String: NetCount]) -> String {
        let l = net.compactMap { k, v -> (CostKind, NetCount)? in
            guard v.requests > 0, let kind = CostKind(rawValue: k) else { return nil }
            return (kind, v)
        }
        .sorted { $0.1.shown != $1.1.shown ? $0.1.shown > $1.1.shown : $0.0.rawValue < $1.0.rawValue }
        .prefix(askedDayMax)
        guard !l.isEmpty else { return "" }
        return "asked: " + l.map { "\($0.0.label) \($0.1.requests)× \(size($0.1.shown))" }.joined(separator: ", ")
    }
    static let askedDayMax = 5

    // MARK: background wakes (M4)

    /// The reasons with a count, the most first; ties in the list's order.
    static func wakeList(_ w: [String: Int]) -> [(reason: WakeReason, count: Int)] {
        WakeReason.allCases.enumerated().compactMap { i, r -> (Int, WakeReason, Int)? in
            guard let n = w[r.rawValue], n > 0 else { return nil }
            return (i, r, n)
        }
        .sorted { $0.2 != $1.2 ? $0.2 > $1.2 : $0.0 < $1.0 }
        .map { (reason: $0.1, count: $0.2) }
    }

    static func wakeTotal(_ w: [String: Int]) -> Int { wakeList(w).map(\.count).reduce(0, +) }

    /// "14: widget reloads 8 · background refresh 4 · left a place 2"; "none".
    static func wakesPage(_ w: [String: Int]) -> String {
        let l = wakeList(w)
        guard !l.isEmpty else { return "none" }
        return "\(wakeTotal(w)): " + l.map { "\($0.reason.label) \($0.count)" }.joined(separator: " · ")
    }

    /// "wakes 14 (widget reloads 8, background refresh 4, left a place 2)"; "wakes 0".
    static func wakesDay(_ w: [String: Int]) -> String {
        let l = wakeList(w)
        guard !l.isEmpty else { return "wakes 0" }
        return "wakes \(wakeTotal(w)) (" + l.map { "\($0.reason.label) \($0.count)" }.joined(separator: ", ") + ")"
    }

    // MARK: watches (M2)

    static func watchLabel(_ kind: String) -> String { WatchKind(rawValue: kind)?.label ?? kind }

    /// "−4%", "−<1%", "charging", "battery ?" (as a ride's).
    static func dropWords(unplugged: Bool, drop: Double?) -> String {
        if !unplugged { return "charging" }
        guard let d = drop else { return "battery ?" }
        return d < 1 ? "−<1%" : "−\(Int(d.rounded()))%"
    }

    /// "Before a trip · 34 min · full GPS 20 min · cheap 14 min · 12 requests · 20 MB"
    static func watchRow(_ w: WatchCost) -> String {
        let l = watchLabel(w.kind)
        return l.prefix(1).uppercased() + l.dropFirst() + " · \(BatteryReport.duration(w.seconds))"
            + " · full GPS \(BatteryReport.duration(w.fullGPS)) · cheap \(BatteryReport.duration(w.cheap)) · \(w.requests) requests · \(size(w.bytes))"
    }

    /// "big file 10× (20 MB) · mobile 59 KB · CPU 40 s · −2%"
    static func watchDetail(_ w: WatchCost) -> String {
        var parts: [String] = []
        if let b = w.big { parts.append("big file \(b.requests)× (\(size(b.shown)))") }
        if w.mobile > 0 { parts.append("mobile \(size(w.mobile))") }
        parts.append("CPU \(BatteryReport.duration(w.cpu))")
        parts.append(dropWords(unplugged: w.unplugged, drop: w.drop))
        return parts.joined(separator: " · ")
    }

    /// The field log's line at a watch's end ("watch cost · before a trip · 34 min · …"): no clock times.
    static func watchLine(_ w: WatchCost) -> String {
        "watch cost · \(watchLabel(w.kind)) · \(BatteryReport.duration(w.seconds))"
            + " · full GPS \(BatteryReport.duration(w.fullGPS)) · cheap \(BatteryReport.duration(w.cheap)) · \(w.requests) requests (\(w.bursts) radio wakes)"
            + " · \(size(w.bytes))" + (w.mobile > 0 ? " · mobile \(size(w.mobile))" : "") + (w.big.map { " · big file \($0.requests)× \(size($0.shown))" } ?? "")
            + " · CPU \(BatteryReport.duration(w.cpu)) · \(dropWords(unplugged: w.unplugged, drop: w.drop)) · version \(version(w.app))"
    }

    private static func version(_ app: String?) -> String {
        guard let app, !app.isEmpty else { return "?" }
        return app
    }

    // MARK: lock-screen updates by cause (M6)

    private static func causes(_ c: [String: Int]) -> [String] {
        ActivityCause.allCases.compactMap { u in c[u.rawValue].flatMap { $0 > 0 ? "\(u.label) \($0)" : nil } }
    }

    private static func rate(start: Date, end: Date?, total: Int) -> String? {
        let s = (end ?? start).timeIntervalSince(start)
        return s >= 60 ? d1(Double(total) / (s / 60)) + "/min" : nil
    }

    /// "30 lock-screen updates · 1.2/min · status 4, times and stops 20, distance only 6" (the ride list).
    static func updatesPage(start: Date, end: Date?, total: Int, causes c: [String: Int]) -> String {
        var parts = ["\(total) lock-screen update" + (total == 1 ? "" : "s")]
        if let r = rate(start: start, end: end, total: total) { parts.append(r) }
        let l = causes(c)
        if !l.isEmpty { parts.append(l.joined(separator: ", ")) }
        return parts.joined(separator: " · ")
    }

    static func updatesPage(_ r: RideCost) -> String {
        updatesPage(start: r.start, end: r.end, total: r.activityUpdates, causes: r.updates ?? [:])
    }

    /// " · updates 1.2/min (status 4, times and stops 20, distance only 6)" (the ride's cost line); "" with no causes.
    static func updatesLine(start: Date, end: Date?, total: Int, causes c: [String: Int]) -> String {
        let l = causes(c)
        guard !l.isEmpty else { return "" }
        return " · updates" + (rate(start: start, end: end, total: total).map { " " + $0 } ?? "") + " (" + l.joined(separator: ", ") + ")"
    }

    // MARK: the phone's own meters (M7)

    /// "phone: GPS 40 min, CPU 2 min, audio 42 min, behind the screen 50 min, mobile data 30 MB"; "" with none.
    static func osLine(_ os: [String: Double]) -> String {
        let parts = osRows(os).map { "\($0.label) \($0.value)" }
        return parts.isEmpty ? "" : "phone: " + parts.joined(separator: ", ")
    }

    /// The same, a row each (the Battery & data screen): in `osKeys` order, only the ones the phone gave.
    static func osRows(_ os: [String: Double]) -> [(label: String, value: String)] {
        osKeys.compactMap { k in
            guard let v = os[k.key], v.isFinite, v >= 0 else { return nil }
            switch k.unit {
            case .seconds: return (k.label, BatteryReport.duration(v))
            case .count: return (k.label, "\(Int(v.rounded()))")
            case .bytes: return (k.label, BatteryReport.mb(Int(v)))
            }
        }
    }

    /// (iOS) MetricKit's location time that is the GPS chip: navigation, best and 10 m accuracy (100 m and coarser is
    /// Wi-Fi and masts, left out), in seconds.
    static func phoneGPS(navigation: Double, best: Double, tenMetres: Double, hundredMetres: Double, kilometre: Double,
                         threeKilometres: Double) -> Double {
        navigation + best + tenMetres
    }

    /// (iOS) A MetricKit payload's figures as the log keeps them (`osKeys`): seconds, and mobile data in bytes both ways
    /// together. Only the ones the phone gave (nil: not in the payload).
    static func phoneFigures(gps: Double?, cpu: Double?, background: Double?, audio: Double?, cellular: Double?) -> [String: Double] {
        var out: [String: Double] = [:]
        if let gps { out["gps"] = gps }
        if let cpu { out["cpu"] = cpu }
        if let background { out["background"] = background }
        if let audio { out["audio"] = audio }
        if let cellular { out["cellular"] = cellular }
        return out
    }

    // MARK: the ride's cost line (M6, M7, M8)

    /// What the ride's cost line ends with now: its updates by cause, the phone's meters, the version.
    static func rideTail(_ r: RideCost) -> String {
        let os = osLine(r.os ?? [:])
        return updatesLine(start: r.start, end: r.end, total: r.activityUpdates, causes: r.updates ?? [:])
            + (os.isEmpty ? "" : " · " + os) + " · version \(version(r.app))"
    }

    // MARK: the day line (M5)

    /// The finished days (before `today`) after `through`, at most the 3 latest; with none written yet, only the latest.
    static func dayDue(_ days: [String], through: String?, today: String) -> [String] {
        let done = Array(Set(days.filter { $0 < today })).sorted()
        guard let through else { return Array(done.suffix(1)) }
        return Array(done.filter { $0 > through }.suffix(3))
    }

    static func agoWords(_ ago: Int) -> String {
        switch ago {
        case 0: return "today"
        case 1: return "yesterday"
        default: return "\(ago) days ago"
        }
    }

    /// Whole days from `day` to `today` ("yyyy-MM-dd" both; 0 when either can't be read).
    static func ago(_ day: String, today: String) -> Int {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        guard let a = f.date(from: day), let b = f.date(from: today) else { return 0 }
        return Int((b.timeIntervalSince(a) / 86_400).rounded())
    }

    private static func dayDrop(_ d: Double) -> String { d < 1 ? "−<1%" : "−\(Int(d.rounded()))%" }

    /// The battery lost an hour outside rides ("1.0 %/h"), once 10 minutes of it were seen.
    static func offPerHour(_ d: BatteryDay) -> String? {
        d.offUnplugged < 600 ? nil : String(format: "%.1f %%/h", d.offDrop / (d.offUnplugged / 3600))
    }

    /// The `day ·` line of a finished day (docs/power-vectors.json `day`), for the field log and the opt-in share.
    static func dayLine(_ d: BatteryDay, ago: Int, longRides: Bool) -> String {
        let dur = BatteryReport.duration
        let full = d.gpsSeconds(.best) + d.gpsSeconds(.tenMetres)
        var out = "day · \(agoWords(ago)) · GPS full \(dur(full)) · cheap \(dur(d.gpsSeconds(.hundredMetres)))"
        if d.gpsTotal > 0 {
            let why = GPSReason.allCases.filter { d.gpsSeconds(reason: $0) > 0 }.map { "\($0.label) \(dur(d.gpsSeconds(reason: $0)))" }
            if !why.isEmpty { out += " · why: " + why.joined(separator: ", ") }
        }
        out += " · \(BatteryReport.mb(d.bytes)) in \(d.requests) requests (\(d.bursts) radio wakes) · mobile \(BatteryReport.mb(d.mobile))"
        if let big = d.net[CostKind.tripUpdates.rawValue], big.requests > 0 { out += " · big file \(big.requests)× \(BatteryReport.mb(big.shown))" }
        let asked = askedDay(d.net)
        if !asked.isEmpty { out += " · " + asked }
        out += " · CPU \(dur(d.cpu)) · on screen \(dur(d.foreground)) · behind \(dur(d.background))"
        out += " · \(d.checks) checks · \(d.activityUpdates) lock-screen updates"
        out += d.unplugged >= 60 ? " · battery \(dayDrop(d.drop)) over \(dur(d.unplugged)) unplugged" : " · battery not seen"
        if let o = offPerHour(d) { out += " · outside rides " + o }
        if d.skipped > 0 { out += " · charges skipped \(d.skipped)" }
        out += " · " + wakesDay(d.wakes)
        if d.starts > 0 { out += " · app starts \(d.starts)" }
        if d.circleSets > 0 { out += " · home circles set \(d.circleSets)× (\(d.circles) circles)" }
        if d.circleFires > 0 { out += " · home circles fired \(d.circleFires)×" }
        let os = osLine(d.os)
        if !os.isEmpty { out += " · " + os }
        out += " · long rides saver " + (longRides ? "on" : "off")
        out += " · version " + (d.apps.isEmpty ? "?" : d.apps.joined(separator: ", "))
        return out
    }
}
