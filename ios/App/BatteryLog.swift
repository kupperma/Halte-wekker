import Foundation

// The battery and data log (0.20.7): what the app itself costs, counted cheaply as it happens (a few integer adds under
// a lock, no strings, no I/O per event) and written with the field log's flush. iOS gives an app no energy figure of
// its own, so this is the app's own count: GPS minutes, requests and bytes, radio wakes, CPU time, time in front and
// behind, Live Activity updates, matcher checks, and the battery level around each ride. No coordinates, no place or
// stop names, no queries: kinds, counts, bytes, seconds and percent only.

/// GPS accuracy as the log counts it.
enum GPSMode: String, Codable, CaseIterable, Sendable {
    case best, tenMetres, hundredMetres

    var label: String {
        switch self {
        case .best: return "best"
        case .tenMetres: return "10 m"
        case .hundredMetres: return "100 m"
        }
    }

    /// A rough weight per minute, for the bars (the best is 1).
    var weight: Double {
        switch self {
        case .best: return 1
        case .tenMetres: return 0.8
        case .hundredMetres: return 0.2
        }
    }
}

/// Why GPS was on.
enum GPSReason: String, Codable, CaseIterable, Sendable {
    case ride, change, fastest, regionLook, lineWatch, home, walk

    var label: String {
        switch self {
        case .ride: return "rides"
        case .change: return "changes"
        case .fastest: return "Fastest trip"
        case .regionLook: return "station look"
        case .lineWatch: return "line watch"
        case .home: return "home screen"
        case .walk: return "walking with arrows"
        }
    }
}

/// What a request was for.
enum CostKind: String, Codable, CaseIterable, Sendable {
    case plan, trip, stoptimes, mapTrips, mapStops, geocode, ovapi, nsVehicles, relay, spotify, weather, directions, other
    // (0.56.0, power P1) the whole country's trip times (about 2 MB) on their own row, no longer under "OVapi positions";
    // and what was "other": Friends, the live link, music, calendar links, shared logs
    case tripUpdates, friends, liveLink, music, calendar, logs
    // (0.56.3, power P4) the same bus times through the app's relay, only for the lines you watch (a few KB)
    case tripLines

    var label: String {
        switch self {
        case .plan: return "plans"
        case .trip: return "trips"
        case .stoptimes: return "boards"
        case .mapTrips: return "map trips"
        case .mapStops: return "map stops"
        case .geocode: return "search"
        case .ovapi: return "OVapi positions"
        case .nsVehicles: return "NS positions"
        case .relay: return "NS and alerts"
        case .spotify: return "Spotify"
        case .weather: return "weather"
        case .directions: return "walking routes"
        case .other: return "other"
        case .tripUpdates: return "OVapi bus times (whole country)"
        case .tripLines: return "OVapi bus times (your lines)"
        case .friends: return "Friends"
        case .liveLink: return "live link"
        case .music: return "music"
        case .calendar: return "calendar links"
        case .logs: return "shared logs"
        }
    }

    /// The kind of a request by its address: the host for the feeds and services, else the path (a Transitous path as
    /// the field log names it, "/v5/plan", or a whole URL's path, "/api/v5/plan"). (0.56.0) In the order of
    /// docs/power-vectors.json `_costKindOf`, the same on Android.
    static func of(path: String, host: String? = nil) -> CostKind {
        let h = (host ?? "").lowercased(), p = path.lowercased()
        if h.contains("spotify") { return .spotify }
        if h.contains("open-meteo") { return .weather }
        if h.contains("itunes.apple.com") || p.hasPrefix("/music/") { return .music }
        if p.hasSuffix("tripupdates.pb") { return .tripUpdates }
        if p.hasPrefix("/ov/") { return .tripLines }           // (power P4) the relay's bus times for your lines
        if h.contains("ovapi") || p.hasSuffix("vehiclepositions.pb") { return .ovapi }
        if p.contains("/ns/vehicles") { return .nsVehicles }
        if p.hasPrefix("/f/") || p == "/add" { return .friends }
        if p == "/live/v1/road" { return .relay }
        if p.hasPrefix("/live/") { return .liveLink }
        if p.hasPrefix("/logs/") { return .logs }
        if p.contains("/map/trips") { return .mapTrips }
        if p.contains("/map/stops") { return .mapStops }
        if p.contains("/plan") { return .plan }
        if p.contains("stoptimes") { return .stoptimes }
        if p.contains("geocode") { return .geocode }
        if p.contains("/v5/trip") || p.hasSuffix("/trip") { return .trip }
        if h.contains("osrm") || p.contains("/route/v1/foot") { return .directions }
        if p.hasPrefix("/ns/") || p.contains("/ns/") || p.hasPrefix("/watch") || p.hasPrefix("/push") || p.hasPrefix("/be/")
            || p.hasPrefix("/rail/") { return .relay }
        if p.hasSuffix(".ics") { return .calendar }
        return .other
    }
}

/// Requests of one kind: how many, the bytes of their bodies, and (when measured: `URLSessionTaskMetrics`) the bytes
/// really sent and received, and of those over a mobile network.
struct NetCount: Codable, Equatable, Sendable {
    var requests = 0
    var body = 0
    var wire = 0
    var mobile = 0
    var measured = 0                 // requests whose real bytes were measured

    /// The bytes to show: the measured ones when there are any, else the body size.
    var shown: Int { measured > 0 ? wire : body }
}

/// One day's counts.
struct BatteryDay: Codable, Equatable, Sendable {
    var day: String                                  // "2026-11-17", the phone's own time zone
    var gps: [String: Double] = [:]                  // "mode|reason" → seconds
    var net: [String: NetCount] = [:]                // CostKind → requests
    var bursts = 0                                   // radio wakes: a request more than 12 s after the one before
    var burstSeconds: Double = 0                     // …roughly how long the radio stayed up (10 s after each)
    var cpu: Double = 0                              // seconds of CPU time (user and system)
    var foreground: Double = 0                       // seconds on screen
    var background: Double = 0                       // seconds running behind
    var activityUpdates = 0
    var checks = 0                                   // matcher looks
    var drop: Double = 0                             // battery percent lost while unplugged
    var unplugged: Double = 0                        // seconds those drops were measured over
    // (0.56.0, power P1, docs/power-vectors.json) the honest battery: outside rides, and the spans an unseen charge spoiled
    var offDrop: Double = 0
    var offUnplugged: Double = 0
    var skipped = 0
    var wakes: [String: Int] = [:]                   // background wakes by reason (`WakeReason`)
    var starts = 0                                   // (Android) the app's process started
    var circleSets = 0                               // (Android) the home circles set again
    var circles = 0                                  // (Android) …how many circles those were
    var circleFires = 0                              // (Android) a home circle told of leaving or reaching it
    var os: [String: Double] = [:]                   // the phone's own meters, new that day (`PowerReport.osKeys`)
    var apps: [String] = []                          // the app versions that counted that day
    var suspended: Double = 0                        // (iOS) seconds behind the screen asleep (`background`: running)

    init(day: String) { self.day = day }

    func gpsSeconds(_ mode: GPSMode) -> Double { gps.filter { $0.key.hasPrefix(mode.rawValue + "|") }.values.reduce(0, +) }
    func gpsSeconds(reason: GPSReason) -> Double { gps.filter { $0.key.hasSuffix("|" + reason.rawValue) }.values.reduce(0, +) }
    var gpsTotal: Double { gps.values.reduce(0, +) }
    var requests: Int { net.values.map(\.requests).reduce(0, +) }
    var bytes: Int { net.values.map(\.shown).reduce(0, +) }
    var mobile: Int { net.values.map(\.mobile).reduce(0, +) }
    var measured: Bool { net.values.contains { $0.measured > 0 } }
}

extension BatteryDay {
    /// (0.56.0) Read leniently: a day saved by an older version (without the new counts) still loads.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        day = try c.decode(String.self, forKey: .day)
        gps = try c.decodeIfPresent([String: Double].self, forKey: .gps) ?? [:]
        net = try c.decodeIfPresent([String: NetCount].self, forKey: .net) ?? [:]
        bursts = try c.decodeIfPresent(Int.self, forKey: .bursts) ?? 0
        burstSeconds = try c.decodeIfPresent(Double.self, forKey: .burstSeconds) ?? 0
        cpu = try c.decodeIfPresent(Double.self, forKey: .cpu) ?? 0
        foreground = try c.decodeIfPresent(Double.self, forKey: .foreground) ?? 0
        background = try c.decodeIfPresent(Double.self, forKey: .background) ?? 0
        activityUpdates = try c.decodeIfPresent(Int.self, forKey: .activityUpdates) ?? 0
        checks = try c.decodeIfPresent(Int.self, forKey: .checks) ?? 0
        drop = try c.decodeIfPresent(Double.self, forKey: .drop) ?? 0
        unplugged = try c.decodeIfPresent(Double.self, forKey: .unplugged) ?? 0
        offDrop = try c.decodeIfPresent(Double.self, forKey: .offDrop) ?? 0
        offUnplugged = try c.decodeIfPresent(Double.self, forKey: .offUnplugged) ?? 0
        skipped = try c.decodeIfPresent(Int.self, forKey: .skipped) ?? 0
        wakes = try c.decodeIfPresent([String: Int].self, forKey: .wakes) ?? [:]
        starts = try c.decodeIfPresent(Int.self, forKey: .starts) ?? 0
        circleSets = try c.decodeIfPresent(Int.self, forKey: .circleSets) ?? 0
        circles = try c.decodeIfPresent(Int.self, forKey: .circles) ?? 0
        circleFires = try c.decodeIfPresent(Int.self, forKey: .circleFires) ?? 0
        os = try c.decodeIfPresent([String: Double].self, forKey: .os) ?? [:]
        apps = try c.decodeIfPresent([String].self, forKey: .apps) ?? []
        suspended = try c.decodeIfPresent(Double.self, forKey: .suspended) ?? 0
    }
}

/// One ride, from its start to its end: what it cost.
struct RideCost: Codable, Equatable, Sendable {
    var start: Date
    var end: Date?
    var legs = 1
    var batteryStart: Double?                        // 0…1
    var batteryEnd: Double?
    var unplugged = true                             // unplugged at both ends and in between, as far as seen
    var gps: [String: Double] = [:]                  // mode → seconds
    var body = 0
    var wire = 0
    var mobile = 0
    var measured = 0
    var checks = 0
    var activityUpdates = 0
    var cpu: Double = 0
    // (0.56.0, power P1) the Live Activity's updates by cause, the phone's own meters, the app version it ran on
    // (optional, so a ride saved by an older version still loads)
    var updates: [String: Int]?
    var os: [String: Double]?
    var app: String?

    init(start: Date, batteryStart: Double? = nil, unplugged: Bool = true) {
        self.start = start
        self.batteryStart = batteryStart
        self.unplugged = unplugged
    }

    var bytes: Int { measured > 0 ? wire : body }
    /// Percent lost (nil: not known, or charging meanwhile).
    var drop: Double? {
        guard unplugged, let a = batteryStart, let b = batteryEnd, a >= 0, b >= 0 else { return nil }
        return max(0, (a - b) * 100)
    }
}

/// (0.56.0) A battery reading kept between two runs of the app: its level (0…1), whether unplugged, when.
struct BatteryMark: Codable, Equatable, Sendable {
    var level: Double
    var unplugged: Bool
    var at: Date
}

/// The log: today's and the last 13 days' counts, the last 30 rides, the ride on now. Thread-safe; written at most
/// every `every` seconds while something changed (and by `flush`, which the field log's flush calls too).
final class BatteryLog: @unchecked Sendable {
    static let shared: BatteryLog = {
        let l = BatteryLog(file: BatteryLog.appFile)
        l.app = BatteryLog.appVersion
        return l
    }()
    static let keepDays = 14
    static let keepRides = 30
    /// (0.56.0) The last this many watches are kept, as the rides.
    static let keepWatches = 30
    /// A request this long after the one before wakes the radio again (it stays up some 10 s after a transfer).
    static let burstGap: TimeInterval = 12
    static let tail: TimeInterval = 10
    /// (0.56.0) A background task keeps the app running at most this long (iOS gives a background refresh about 30 s): one
    /// whose end never came (iOS stopped it and put the app to sleep) counts no longer than this.
    static let keepMost: TimeInterval = 30
    /// (0.56.0) A wake within this long of the app waking up is what woke it; one later, with the app awake all along (a
    /// ride, a watch: running behind the screen), woke nothing and isn't counted.
    static let wakeGrace: TimeInterval = 10

    static var appFile: URL {
        let fm = FileManager.default
        let dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("batterylog.json")
    }

    /// (0.56.0) "0.56.0 (238)": the version and build that count, so days, rides and watches compare by version.
    static var appVersion: String {
        let i = Bundle.main.infoDictionary
        let v = i?["CFBundleShortVersionString"] as? String ?? "?"
        guard let b = i?["CFBundleVersion"] as? String else { return v }
        return "\(v) (\(b))"
    }

    struct Saved: Codable, Equatable {
        var days: [BatteryDay] = []                  // oldest first
        var rides: [RideCost] = []                   // oldest first
        var ride: RideCost?                          // the one on now
        // (0.56.0, power P1) the last 30 watches and the one on now; the last day whose day line went
        var watches: [WatchCost] = []
        var watch: WatchCost?
        var dayLines: String?
        // (0.56.0) the last battery reading and the last ride's end, so a span between two runs of the app counts too
        var battery: BatteryMark?
        var rideEndAt: Date?

        init() {}

        /// Read leniently: what an older version saved (without watches) still loads.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            days = try c.decodeIfPresent([BatteryDay].self, forKey: .days) ?? []
            rides = try c.decodeIfPresent([RideCost].self, forKey: .rides) ?? []
            ride = try c.decodeIfPresent(RideCost.self, forKey: .ride)
            watches = try c.decodeIfPresent([WatchCost].self, forKey: .watches) ?? []
            watch = try c.decodeIfPresent(WatchCost.self, forKey: .watch)
            dayLines = try c.decodeIfPresent(String.self, forKey: .dayLines)
            battery = try c.decodeIfPresent(BatteryMark.self, forKey: .battery)
            rideEndAt = try c.decodeIfPresent(Date.self, forKey: .rideEndAt)
        }
    }

    /// CPU time of the process so far (seconds), read at each settle (set by the app; nil in tests).
    var cpuReader: (@Sendable () -> Double?)?
    /// (0.56.0) The app version that counts ("0.56.0 (238)"), kept with each day, ride and watch ("" in tests unless set).
    var app = ""

    private let load: () -> Data?
    private let store: (Data) -> Void
    private let every: TimeInterval
    private let calendar: Calendar
    private let lock = NSLock()
    private let writing = NSLock()
    private var saved: Saved
    private var open: [String: (bucket: String, since: Date)] = [:]   // channel → the interval running now
    private var lastNet: Date?
    private var lastCPU: Double?
    private var dirty = false                        // an event changed the counts since the last write
    private var pending = false
    // (power P2, 1.7, `LogWrite`)
    private var ran = false                          // running time (GPS, on screen or behind, CPU) went on since the last write
    private var lastWrite: Date?                     // the last write in this run
    private var urgentNext = false                   // a ride or a watch ended: the next flush writes at once
    private let dayFormat: DateFormatter
    // (0.56.0, power P1)
    private var front: Bool?                         // in front (true), behind (false), not told yet (nil)
    private var keepers: [String: Date] = [:]        // what keeps the app running behind the screen ("task"), since when
    /// Since when the app has been awake without a break (on screen, or running behind it); nil: asleep, or not told yet.
    private var awakeSince: Date?
    /// Another wake reason came in this run of the app: a start behind the screen is then that one's, not one of its own.
    private var wokeOther = false
    /// The best GPS mode on now across the channels, and since when: a watch counts its GPS once per moment.
    private var watchGPS: (mode: String, since: Date)?
    /// The day lines handed out (`dayLinesPending`) and not kept yet: none handed out again meanwhile.
    private var daysPending: String?

    convenience init(file: URL, every: TimeInterval = 30, calendar: Calendar = .current) {
        self.init(load: { try? Data(contentsOf: file) }, store: { try? $0.write(to: file, options: .atomic) }, every: every, calendar: calendar)
    }

    init(load: @escaping () -> Data?, store: @escaping (Data) -> Void, every: TimeInterval, calendar: Calendar = .current) {
        self.load = load
        self.store = store
        self.every = every
        self.calendar = calendar
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = calendar.timeZone
        f.dateFormat = "yyyy-MM-dd"
        dayFormat = f
        if let d = load(), let s = try? JSONDecoder().decode(Saved.self, from: d) { saved = s } else { saved = Saved() }
        // (a ride doesn't outlive the app: as the trip itself. (0.56.0) The battery since a ride that was on can't be told
        // apart from the ride's: that span isn't counted)
        if saved.ride != nil { saved.battery = nil }
        saved.ride = nil
        saved.watch = nil                            // (nor a watch)
    }

    func dayKey(_ d: Date) -> String { dayFormat.string(from: d) }

    // MARK: counting

    /// GPS on `channel` ("trip", "home") now runs in `mode` for `reason` (nil: off). (0.56.0) The trip's GPS keeps the
    /// app running behind the screen (it follows you with the phone locked).
    func gps(_ channel: String, mode: GPSMode?, reason: GPSReason?, at: Date = Date()) {
        change {
            expireKeepers(at)
            watchAccrue(at)
            closeOpen("gps:" + channel, at: at)
            if let mode, let reason { open["gps:" + channel] = (mode.rawValue + "|" + reason.rawValue, at) }
            watchMode(at)
            if channel == "trip" { restage(at) }
        }
    }

    /// The app is now in front (or behind). (0.56.0) Behind, the time counts as running only while the trip's GPS is
    /// on, a ride is on (its keep-alive sound) or a background task runs (`keep`); else as asleep.
    func scene(foreground: Bool, at: Date = Date()) {
        change { expireKeepers(at); front = foreground; restage(at) }
    }

    /// (0.56.0) Something that keeps the app running behind the screen started (`on`) or ended: "task" for iOS's
    /// background refresh, for at most `keepMost` (an end that comes later, or never, adds nothing). The trip's GPS and a
    /// ride count by themselves.
    func keep(_ why: String, _ on: Bool, at: Date = Date()) {
        change {
            expireKeepers(at)
            keepers[why] = on ? at : nil
            restage(at)
        }
    }

    /// A request was answered (or failed after sending): `body` bytes came back.
    func request(_ kind: CostKind, body: Int, at: Date = Date()) {
        change {
            var wake = true
            withDay(at) { d in
                d.net[kind.rawValue, default: NetCount()].requests += 1
                d.net[kind.rawValue, default: NetCount()].body += max(0, body)
                if let l = lastNet, at.timeIntervalSince(l) >= 0, at.timeIntervalSince(l) <= Self.burstGap {
                    d.burstSeconds += at.timeIntervalSince(l)
                    wake = false
                } else {
                    d.bursts += 1; d.burstSeconds += Self.tail
                }
            }
            lastNet = at
            saved.ride?.body += max(0, body)
            if saved.watch != nil {
                if wake { saved.watch?.bursts += 1 }
                saved.watch?.net[kind.rawValue, default: NetCount()].requests += 1
                saved.watch?.net[kind.rawValue, default: NetCount()].body += max(0, body)
            }
        }
    }

    /// A request's real bytes, both ways (headers and the body as sent), from its metrics; `mobile`: over a mobile network.
    func wire(_ kind: CostKind, bytes: Int, mobile: Bool, at: Date = Date()) {
        change {
            let b = max(0, bytes)
            withDay(at) { d in
                d.net[kind.rawValue, default: NetCount()].wire += b
                d.net[kind.rawValue, default: NetCount()].measured += 1
                if mobile { d.net[kind.rawValue, default: NetCount()].mobile += b }
            }
            saved.ride?.wire += b
            saved.ride?.measured += 1
            if mobile { saved.ride?.mobile += b }
            if saved.watch != nil {
                saved.watch?.net[kind.rawValue, default: NetCount()].wire += b
                saved.watch?.net[kind.rawValue, default: NetCount()].measured += 1
                if mobile { saved.watch?.net[kind.rawValue, default: NetCount()].mobile += b }
            }
        }
    }

    /// The process's CPU time so far: what's new since the last reading is counted (a lower one starts over).
    func cpu(total: Double, at: Date = Date()) {
        change { addCPU(total, at: at) }
    }

    /// A Live Activity update went. (0.56.0) `cause`: why (`ActivityCause`), counted with the ride.
    func activityUpdate(at: Date = Date(), cause: ActivityCause? = nil) {
        change {
            withDay(at) { $0.activityUpdates += 1 }
            saved.ride?.activityUpdates += 1
            if let cause, var r = saved.ride {
                r.updates = r.updates ?? [:]
                r.updates?[cause.rawValue, default: 0] += 1
                saved.ride = r
            }
        }
    }

    /// (0.56.0) A background wake for `reason`; one while the app is on screen isn't counted. (iOS) Nor one while the app
    /// has been awake for a while already, running behind the screen (a ride, a watch: nothing woke it then); nor a start
    /// behind the screen (`launch`) once another reason came in this run (it was that one's start).
    func wake(_ reason: WakeReason, front: Bool, at: Date = Date()) {
        guard !front else { return }
        change {
            expireKeepers(at)
            if reason == .launch {
                if wokeOther { return }
            } else {
                wokeOther = true
            }
            if let s = awakeSince, at.timeIntervalSince(s) > Self.wakeGrace { return }
            withDay(at) { $0.wakes[reason.rawValue, default: 0] += 1 }
        }
    }

    /// (0.56.0, iOS) The phone's own meters for a stretch (MetricKit's daily payload: already what's new in it, from `from`
    /// to `to`), counted to the day it covers (the day of its middle) while that day's line hasn't gone yet; else, and
    /// without a stretch, to the day of `at` (when it came), as Android counts what's new since its reading before.
    /// `version`: the app version the phone counted it for (nil: the one counting now), kept with that day.
    func os(added: [String: Double], at: Date = Date(), from: Date? = nil, to: Date? = nil, version: String? = nil) {
        let good = added.filter { $0.value.isFinite && $0.value >= 0 }
        guard !good.isEmpty else { return }
        change {
            let day = osDay(at: at, from: from, to: to)
            withDay(day, version: version) { d in for (k, v) in good { d.os[k, default: 0] += v } }
        }
    }

    func check(at: Date = Date()) {
        change { withDay(at) { $0.checks += 1 }; saved.ride?.checks += 1 }
    }

    /// The battery level now (0…1; below 0: not known) and whether it's unplugged. A drop between two readings that were
    /// both unplugged counts. (0.56.0, docs/power-vectors.json `battery`) One that ends higher than it began had a charge
    /// nobody saw, and is skipped; one with no ride in it counts outside rides too.
    func battery(level: Double, unplugged: Bool, at: Date = Date()) {
        guard level.isFinite, level >= 0 else { return }
        change {
            if let l = saved.battery, l.unplugged, unplugged, at > l.at {
                if level > l.level + 1e-9 {
                    withDay(at) { $0.skipped += 1 }
                } else {
                    let drop = max(0, l.level - level) * 100
                    let span = at.timeIntervalSince(l.at)
                    let off = saved.ride == nil && (saved.rideEndAt.map { $0 <= l.at } ?? true)
                    withDay(at) { d in
                        d.drop += drop; d.unplugged += span
                        if off { d.offDrop += drop; d.offUnplugged += span }
                    }
                }
            }
            saved.battery = BatteryMark(level: level, unplugged: unplugged, at: at)
            if !unplugged { saved.ride?.unplugged = false; saved.watch?.unplugged = false }
        }
    }

    /// A ride started (one already on ends first, there). (0.56.0) A watch on ends there too: that watch, else nil.
    @discardableResult
    func rideStart(at: Date = Date(), battery: Double? = nil, unplugged: Bool = true) -> WatchCost? {
        var ended: WatchCost?
        change {
            settleLocked(at: at)
            if saved.watch != nil { ended = watchEndLocked(at: at, battery: battery, unplugged: unplugged) }
            if saved.ride != nil { endLocked(at: at, battery: battery, unplugged: unplugged, legs: nil) }
            saved.ride = RideCost(start: at, batteryStart: battery.flatMap { $0 >= 0 ? $0 : nil }, unplugged: unplugged)
            saved.ride?.app = app.isEmpty ? nil : app
            restage(at)
        }
        return ended
    }

    /// The ride ended: its costs, kept with the last 30 (nil: no ride was on).
    @discardableResult
    func rideEnd(at: Date = Date(), battery: Double? = nil, unplugged: Bool = true, legs: Int? = nil) -> RideCost? {
        var out: RideCost?
        change {
            settleLocked(at: at)
            out = endLocked(at: at, battery: battery, unplugged: unplugged, legs: legs)
            restage(at)
            urgentNext = true                         // (power P2) a ride's end is written at the next flush
        }
        return out
    }

    /// (0.56.0) A watch began (`WatchKind`); one on ends first, there (that one, else nil).
    @discardableResult
    func watchStart(_ kind: WatchKind, at: Date = Date(), battery: Double? = nil, unplugged: Bool = true) -> WatchCost? {
        var ended: WatchCost?
        change {
            settleLocked(at: at)
            if saved.watch != nil { ended = watchEndLocked(at: at, battery: battery, unplugged: unplugged) }
            saved.watch = WatchCost(kind: kind.rawValue, start: at, batteryStart: battery.flatMap { $0 >= 0 ? $0 : nil },
                                    unplugged: unplugged, app: app.isEmpty ? nil : app)
            watchMode(at)
        }
        return ended
    }

    /// (0.56.0) The watch on ended (only one of `kind`, when given): its costs, kept with the last 30 (nil: none on).
    @discardableResult
    func watchEnd(at: Date = Date(), battery: Double? = nil, unplugged: Bool = true, kind: WatchKind? = nil) -> WatchCost? {
        var out: WatchCost?
        change {
            guard let w = saved.watch, kind == nil || w.kind == kind?.rawValue else { return }
            settleLocked(at: at)
            out = watchEndLocked(at: at, battery: battery, unplugged: unplugged)
            urgentNext = true                         // (power P2) a watch's end too
        }
        return out
    }

    /// (0.56.0, docs/power-vectors.json `dayDue`) The day lines due at `at` (the first flush of a new day): one for each
    /// finished day after the last one written, at most 3, and the last day they're for. Not marked written yet: mark
    /// them with `dayLinesKept` once they're kept (in the field log, on the phone); meanwhile none are handed out again.
    func dayLinesPending(at: Date = Date(), longRides: Bool) -> (lines: [String], through: String?) {
        lock.lock(); defer { lock.unlock() }
        guard daysPending == nil else { return ([], nil) }
        let today = dayKey(at)
        let due = PowerReport.dayDue(saved.days.map(\.day), through: saved.dayLines, today: today)
        guard let last = due.last else { return ([], nil) }      // (none due, as at nearly every flush: nothing to write)
        settleLocked(at: at)
        let lines = due.compactMap { k in
            saved.days.last { $0.day == k }.map { PowerReport.dayLine($0, ago: PowerReport.ago(k, today: today), longRides: longRides) }
        }
        daysPending = last
        return (lines, last)
    }

    /// (0.56.0) The day lines through `day` are kept: marked written.
    func dayLinesKept(_ day: String) {
        change {
            daysPending = nil
            if saved.dayLines.map({ $0 < day }) ?? true { saved.dayLines = day }
        }
    }

    /// (0.56.0) The day lines due at `at`, marked written at once (`dayLinesPending`, then `dayLinesKept`).
    func dayLinesDue(at: Date = Date(), longRides: Bool) -> [String] {
        let d = dayLinesPending(at: at, longRides: longRides)
        if let t = d.through { dayLinesKept(t) }
        return d.lines
    }

    /// Everything so far, the running intervals counted up to `at`.
    func snapshot(at: Date = Date()) -> Saved {
        lock.lock(); defer { lock.unlock() }
        settleLocked(at: at)
        return saved
    }

    /// Everything goes. (0.56.0) What runs now goes on from `now` (the GPS, the scene), and so does a watch on: the rest
    /// of it is counted (it'd be lost, the trip's GPS not changing).
    func clear(at now: Date = Date()) {
        lock.lock()
        let watching = saved.watch?.kind
        saved = Saved()
        if let watching { saved.watch = WatchCost(kind: watching, start: now, app: app.isEmpty ? nil : app) }
        for (k, v) in open { open[k] = (v.bucket, now) }
        lastNet = nil
        watchGPS = nil
        watchMode(now)
        daysPending = nil
        dirty = true
        lock.unlock()
    }

    /// Written now (the running intervals counted up to `at` first). (power P2, 1.7, `LogWrite`) Only when something
    /// changed: `urgent` (going behind the screen, the Battery & data screen, a clear) at once; else an event's change
    /// `LogWrite.wait` after it (30 s in front, 2 minutes behind) and running time alone at most every 5 minutes. It used
    /// to be written whole at every flush, changed or not (each settle marked it changed). A ride's or a watch's end
    /// writes at the next flush.
    func flush(at now: Date = Date(), urgent: Bool = true) {
        writing.lock()
        defer { writing.unlock() }
        lock.lock()
        pending = false
        settleLocked(at: now)
        let since: TimeInterval? = lastWrite.map { now.timeIntervalSince($0) }
        let inFront: Bool = front != false
        guard LogWrite.due(event: dirty, running: ran, sinceWrite: since, front: inFront, urgent: urgent || urgentNext) else {
            // an event not written yet: written once it's due
            var later: TimeInterval?
            if dirty, every.isFinite, !pending {
                pending = true
                later = max(1, LogWrite.wait(front: inFront) - max(0, since ?? 0))
            }
            lock.unlock()
            if let later {
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + later) { [weak self] in self?.flush(urgent: false) }
            }
            return
        }
        dirty = false; ran = false; urgentNext = false
        lastWrite = now
        let copy = saved
        lock.unlock()
        if let data = try? JSONEncoder().encode(copy) { store(data) }
    }

    // MARK: inside the lock

    private func change(_ body: () -> Void) {
        lock.lock()
        body()
        dirty = true
        let schedule = !pending && every.isFinite
        pending = true
        // (power P2, `LogWrite`) 30 s after it in front, 2 minutes behind the screen
        let wait: TimeInterval = max(every, LogWrite.wait(front: front != false))
        lock.unlock()
        if schedule {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + wait) { [weak self] in self?.flush(urgent: false) }
        }
    }

    /// The running intervals are counted up to `at` and go on from there; the CPU time too.
    private func settleLocked(at: Date) {
        expireKeepers(at)
        watchAccrue(at)
        for (k, v) in open where at > v.since {
            add(k, v.bucket, from: v.since, to: at)
            open[k] = (v.bucket, at)
        }
        if let total = cpuReader?() { addCPU(total, at: at) }
        ran = true                                    // (power P2: running time, not an event: `LogWrite`)
    }

    private func addCPU(_ total: Double, at: Date) {
        guard total.isFinite, total >= 0 else { return }
        if let l = lastCPU, total >= l {
            let d = total - l
            withDay(at) { $0.cpu += d }
            saved.ride?.cpu += d
            saved.watch?.cpu += d
        }
        lastCPU = total
    }

    private func closeOpen(_ k: String, at: Date) {
        if let v = open[k], at > v.since { add(k, v.bucket, from: v.since, to: at) }
        open[k] = nil
    }

    /// (0.56.0) The scene's interval again: running behind the screen while the trip's GPS is on, a ride is on or a
    /// background task runs; else asleep.
    private func restage(_ at: Date) {
        let running = !keepers.isEmpty || open["gps:trip"] != nil || saved.ride != nil
        let b = BehindRule.bucket(foreground: front, running: running)
        if b == nil || b == BehindRule.asleep { awakeSince = nil } else if awakeSince == nil { awakeSince = at }
        if open["scene"]?.bucket == b { return }
        closeOpen("scene", at: at)
        if let b { open["scene"] = (b, at) }
    }

    /// (0.56.0) The keepers whose time is up (`keepMost`) end then, the earliest first: from that moment the scene goes on
    /// as it is without them (asleep behind the screen, unless something else runs).
    private func expireKeepers(_ at: Date) {
        while let first = keepers.min(by: { $0.value < $1.value }), at.timeIntervalSince(first.value) >= Self.keepMost {
            keepers[first.key] = nil
            let end = first.value.addingTimeInterval(Self.keepMost)
            restage(max(end, open["scene"]?.since ?? end))
        }
    }

    /// (0.56.0) The day the phone's meters for `from`…`to` count to: the day of its middle while that day's line hasn't
    /// gone (nor been handed out) and the day is still kept; else the day of `at`.
    private func osDay(at: Date, from: Date?, to: Date?) -> Date {
        guard let from, let to, to >= from else { return at }
        let mid = from.addingTimeInterval(to.timeIntervalSince(from) / 2)
        let k = dayKey(mid)
        guard k < dayKey(at) else { return at }
        if let w = saved.dayLines, w >= k { return at }
        if let p = daysPending, p >= k { return at }
        if saved.days.count >= Self.keepDays, let first = saved.days.first?.day, k < first { return at }
        return mid
    }

    /// An interval's seconds, each day's part to that day.
    private func add(_ channel: String, _ bucket: String, from: Date, to: Date) {
        var a = from
        while a < to {
            let next = calendar.nextDate(after: a, matching: DateComponents(hour: 0, minute: 0, second: 0), matchingPolicy: .nextTime) ?? to
            let b = min(to, next > a ? next : to)
            let s = b.timeIntervalSince(a)
            if channel == "scene" {
                withDay(a) { d in
                    switch bucket {
                    case BehindRule.front: d.foreground += s
                    case BehindRule.asleep: d.suspended += s
                    default: d.background += s
                    }
                }
            } else {
                withDay(a) { $0.gps[bucket, default: 0] += s }
                if let mode = bucket.split(separator: "|").first, saved.ride.map({ a >= $0.start }) ?? false {
                    saved.ride?.gps[String(mode), default: 0] += s
                }
            }
            a = b
        }
    }

    /// (0.56.0) The best GPS mode open now on any channel (best, then 10 m, then 100 m); nil: none.
    private func bestOpen() -> String? {
        let modes = open.filter { $0.key.hasPrefix("gps:") }.values.compactMap { GPSMode(rawValue: String($0.bucket.split(separator: "|").first ?? "")) }
        return GPSMode.allCases.first { modes.contains($0) }?.rawValue
    }

    /// (0.56.0, docs/power-vectors.json `watchLog`) The best mode on now, from `at` (never back before what's counted).
    private func watchMode(_ at: Date) {
        watchGPS = bestOpen().map { (mode: $0, since: max(at, watchGPS?.since ?? at)) }
    }

    /// (0.56.0) The watch's GPS up to `at`: once per moment, in the best mode on then on any channel (the GPS chip runs
    /// once, however many ask for it).
    private func watchAccrue(_ at: Date) {
        guard let g = watchGPS, at > g.since else { return }
        if let w = saved.watch {
            let from = max(g.since, w.start)
            if at > from { saved.watch?.gps[g.mode, default: 0] += at.timeIntervalSince(from) }
        }
        watchGPS = (mode: g.mode, since: at)
    }

    /// The day of `at`, its counts changed by `body`; `version` (nil: the app counting now) kept with it.
    private func withDay(_ at: Date, version: String? = nil, _ body: (inout BatteryDay) -> Void) {
        let k = dayKey(at)
        let v = version ?? app
        if let i = saved.days.lastIndex(where: { $0.day == k }) {
            if !v.isEmpty, !saved.days[i].apps.contains(v) { saved.days[i].apps.append(v) }
            body(&saved.days[i])
            return
        }
        var d = BatteryDay(day: k)
        if !v.isEmpty { d.apps = [v] }
        body(&d)
        saved.days.append(d)
        saved.days.sort { $0.day < $1.day }
        if saved.days.count > Self.keepDays { saved.days.removeFirst(saved.days.count - Self.keepDays) }
    }

    private func watchEndLocked(at: Date, battery: Double?, unplugged: Bool) -> WatchCost? {
        guard var w = saved.watch else { return nil }
        w.end = at
        if let b = battery, b >= 0 { w.batteryEnd = b }
        if !unplugged { w.unplugged = false }
        saved.watch = nil
        saved.watches.append(w)
        if saved.watches.count > Self.keepWatches { saved.watches.removeFirst(saved.watches.count - Self.keepWatches) }
        return w
    }

    @discardableResult
    private func endLocked(at: Date, battery: Double?, unplugged: Bool, legs: Int?) -> RideCost? {
        guard var r = saved.ride else { return nil }
        saved.rideEndAt = at
        r.end = at
        if let b = battery, b >= 0 { r.batteryEnd = b }
        if !unplugged { r.unplugged = false }
        if let legs { r.legs = max(1, legs) }
        saved.ride = nil
        saved.rides.append(r)
        if saved.rides.count > Self.keepRides { saved.rides.removeFirst(saved.rides.count - Self.keepRides) }
        return r
    }
}

/// What the Battery & data screen and the field log say, from the log's counts.
enum BatteryReport {
    struct Bar: Equatable {
        let title: String
        let value: String
        let detail: String
        let fraction: Double                         // 0…1, against the day's biggest
    }

    /// Rough weights for the bars (the screen says they're a guess): a minute of the best GPS is 1.
    static let burstWeight = 0.15                    // a radio wake
    static let cpuWeight = 1.0                       // a CPU minute
    static let backgroundWeight = 0.05               // a minute running behind (it keeps the phone from sleeping)

    static func mb(_ bytes: Int) -> String {
        let m = Double(max(0, bytes)) / 1_048_576
        return m >= 10 ? String(format: "%.0f MB", m) : String(format: "%.1f MB", m)
    }

    /// "6 min", "1 h 05", "40 s"
    static func duration(_ s: Double) -> String {
        guard s.isFinite, s > 0 else { return "0 min" }
        if s < 60 { return "\(Int(s.rounded())) s" }
        let m = Int((s / 60).rounded())
        return m >= 60 ? "\(m / 60) h \(String(format: "%02d", m % 60))" : "\(m) min"
    }

    /// Today's bars: GPS, network, CPU, background.
    static func bars(_ d: BatteryDay) -> [Bar] {
        let gpsW = GPSMode.allCases.map { d.gpsSeconds($0) / 60 * $0.weight }.reduce(0, +)
        let netW = Double(d.bursts) * burstWeight
        let cpuW = d.cpu / 60 * cpuWeight
        let bgW = d.background / 60 * backgroundWeight
        let top = max(gpsW, netW, cpuW, bgW)
        func f(_ w: Double) -> Double { top > 0 ? min(1, max(0, w / top)) : 0 }
        let modes = GPSMode.allCases.filter { d.gpsSeconds($0) > 0 }.map { "\($0.label) \(duration(d.gpsSeconds($0)))" }
        let why = GPSReason.allCases.filter { d.gpsSeconds(reason: $0) > 0 }.map { "\($0.label) \(duration(d.gpsSeconds(reason: $0)))" }
        let gpsDetail = (modes.isEmpty ? "off all day" : modes.joined(separator: " · ")) + (why.isEmpty ? "" : "\nwhy: " + why.joined(separator: " · "))
        let kinds = kinds(d).prefix(4).map { "\($0.kind.label) \(mb($0.bytes))" }.joined(separator: " · ")
        return [
            Bar(title: "GPS", value: duration(d.gpsTotal), detail: gpsDetail, fraction: f(gpsW)),
            Bar(title: "Network", value: mb(d.bytes), detail: "\(d.requests) requests · \(d.bursts) radio wakes" + (kinds.isEmpty ? "" : "\n" + kinds)
                + (d.measured ? "" : "\n(body sizes: real bytes not measured)"), fraction: f(netW)),
            Bar(title: "CPU", value: duration(d.cpu), detail: "\(d.checks) matcher checks · \(d.activityUpdates) Live Activity updates", fraction: f(cpuW)),
            Bar(title: "Background", value: duration(d.background), detail: "on screen \(duration(d.foreground))"
                + (d.suspended > 0 ? " · asleep \(duration(d.suspended))" : ""), fraction: f(bgW)),
        ]
    }

    /// The kinds of requests, the most bytes first.
    static func kinds(_ d: BatteryDay) -> [(kind: CostKind, bytes: Int, requests: Int)] {
        d.net.compactMap { k, v in CostKind(rawValue: k).map { (kind: $0, bytes: v.shown, requests: v.requests) } }
            .filter { $0.requests > 0 }
            .sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.kind.rawValue < $1.kind.rawValue }
    }

    /// Mobile data today and in the last 7 days (today included), in bytes; `measured`: any of it was measured.
    static func mobile(_ days: [BatteryDay], today: Date, calendar: Calendar, key: (Date) -> String) -> (today: Int, week: Int, measured: Bool) {
        let t = key(today)
        var week = Set<String>()
        for i in 0..<7 { if let d = calendar.date(byAdding: .day, value: -i, to: today) { week.insert(key(d)) } }
        let todayBytes = days.filter { $0.day == t }.map(\.mobile).reduce(0, +)
        let weekBytes = days.filter { week.contains($0.day) }.map(\.mobile).reduce(0, +)
        return (todayBytes, weekBytes, days.contains { week.contains($0.day) && $0.measured })
    }

    /// "−4%", "−<1%", "charging", "battery ?"
    static func drop(_ r: RideCost) -> String {
        if !r.unplugged { return "charging" }
        guard let d = r.drop else { return "battery ?" }
        return d < 1 ? "−<1%" : "−\(Int(d.rounded()))%"
    }

    /// The battery lost per hour while unplugged today ("1.9 %/h"), once 10 minutes of it were seen.
    static func perHour(_ d: BatteryDay) -> String? {
        guard d.unplugged >= 600 else { return nil }
        return String(format: "%.1f %%/h", d.drop / (d.unplugged / 3600))
    }

    /// "GPS best 6 min / 10 m 18 min"
    static func gps(_ r: RideCost) -> String {
        let parts = GPSMode.allCases.compactMap { m -> String? in
            guard let s = r.gps[m.rawValue], s >= 30 else { return nil }
            return "\(m.label) \(duration(s))"
        }
        return parts.isEmpty ? "GPS off" : "GPS " + parts.joined(separator: " / ")
    }

    /// (0.42.12) A ride's GPS, the best against the rough tiers (10 m and 100 m): "GPS best 6 min · reduced 18 min (75%)".
    /// Nil: GPS was off (or on under 30 s).
    static func gpsSplit(_ r: RideCost) -> String? {
        let best = r.gps[GPSMode.best.rawValue] ?? 0
        let reduced = (r.gps[GPSMode.tenMetres.rawValue] ?? 0) + (r.gps[GPSMode.hundredMetres.rawValue] ?? 0)
        let total = best + reduced
        guard total >= 30 else { return nil }
        let share = Int((reduced / total * 100).rounded())
        return "GPS best \(duration(best)) · reduced \(duration(reduced)) (\(share)%)"
    }

    /// "Ride 18:51–19:15 · 24 min · −4% · GPS best 6 min / 10 m 18 min · 2.1 MB"
    static func rideLine(_ r: RideCost, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "HH:mm"
        let end = r.end ?? r.start
        let minutes = Int((max(0, end.timeIntervalSince(r.start)) / 60).rounded())
        let legs = r.legs > 1 ? " (\(r.legs) legs)" : ""
        return "Ride \(f.string(from: r.start))–\(f.string(from: end)) · \(minutes) min\(legs) · \(drop(r)) · \(gps(r)) · \(mb(r.bytes))"
            + (r.measured > 0 ? "" : " (body size)")
    }

    /// The field log's line at a ride's end: the ride line, then its checks and Live Activity updates. (0.56.0) Then
    /// its updates by cause and the version it ran on (`PowerReport.rideTail`).
    static func fieldLine(_ r: RideCost, timeZone: TimeZone = .current) -> String {
        "cost · " + String(rideLine(r, timeZone: timeZone).dropFirst("Ride ".count))
            + (r.mobile > 0 ? " · mobile \(mb(r.mobile))" : "") + " · \(r.checks) checks · \(r.activityUpdates) LA updates · CPU \(duration(r.cpu))"
            + reducedShare(r) + PowerReport.rideTail(r)
    }

    /// " · GPS reduced 75%" (0.42.12), for the field log's ride line; "" with GPS off.
    static func reducedShare(_ r: RideCost) -> String {
        let best = r.gps[GPSMode.best.rawValue] ?? 0
        let reduced = (r.gps[GPSMode.tenMetres.rawValue] ?? 0) + (r.gps[GPSMode.hundredMetres.rawValue] ?? 0)
        guard best + reduced >= 30 else { return "" }
        return " · GPS reduced \(Int((reduced / (best + reduced) * 100).rounded()))%"
    }

    /// Everything as text, for "Copy as text". (0.56.0) With `longRides`, each day's day line; and the watches.
    static func text(_ s: BatteryLog.Saved, today: Date, calendar: Calendar, key: (Date) -> String, timeZone: TimeZone = .current,
                     longRides: Bool? = nil) -> String {
        var out: [String] = []
        let m = mobile(s.days, today: today, calendar: calendar, key: key)
        out.append("Battery & data · mobile today \(mb(m.today)) · this week \(mb(m.week))\(m.measured ? "" : " (not measured)")")
        for d in s.days.reversed() {
            out.append("\(d.day) · GPS \(duration(d.gpsTotal)) · \(mb(d.bytes)) in \(d.requests) requests (\(d.bursts) wakes) · mobile \(mb(d.mobile))"
                       + " · CPU \(duration(d.cpu)) · on screen \(duration(d.foreground)) · behind \(duration(d.background))"
                       + " · \(d.checks) checks · \(d.activityUpdates) LA" + (perHour(d).map { " · \($0) unplugged" } ?? ""))
            let k = kinds(d).map { "\($0.kind.label) \(mb($0.bytes))/\($0.requests)" }
            if !k.isEmpty { out.append("  " + k.joined(separator: " · ")) }
            if let longRides { out.append("  " + PowerReport.dayLine(d, ago: PowerReport.ago(d.day, today: key(today)), longRides: longRides)) }
        }
        for w in s.watches.reversed() { out.append(PowerReport.watchLine(w)) }
        for r in s.rides.reversed() { out.append(rideLine(r, timeZone: timeZone) + reducedShare(r) + PowerReport.rideTail(r)) }
        return out.joined(separator: "\n")
    }
}
