import Foundation

// 0.43.2: `replay --boarding <export.txt|export.json>`: for every ride start in an export's log lines, the time from
// the first moment you were clearly on a bus or train to `ride start`, and what the rules as they are now would have
// done with the same looks (`BoardStart`, with the app's own `BoardStart.swift` and `WaitStart.swift`).
//
// An export has no GPS points before a ride starts (they're kept only while a trip runs, docs/logs-export.md), so this
// replays the wait's logged looks, not its fixes:
// - **on board from** (the first moment you were clearly on one): the first look that says you moved at bus or train
//   speed for `WaitStart.movingFor` (`wait · moving 11 m/s 34 s` → 34 s before it), or "left HH:MM:SS" of a
//   `match depart` line followed by that, or at a change `not going yet (360 m in 30 s` (30 s before it);
// - **by itself / by hand / wrong**: the start's own reason ("Go hand", "by hand", "hand pick", "wrong way"), a
//   `wrong bus` look, a `hand pick` in the ride;
// - **never started**: moving at bus or train speed for `neverAfter` while it watched (or at a change), and no start by
//   itself: started by hand, or the watching ended;
// - **now**: the earliest look the rules as they are now start on: a start the look called but refused because its
//   stop was near (`BoardStart.refuses`, the leg count from the start that followed, moving now by the look's speed),
//   or for want of a way while it was the planned one (`BoardStart.way`), or the `BoardStart.routeLooks`-th look in a
//   row that held "no bus or train fits your gps" at bus speed when the bus it then started on was of the planned
//   line (`BoardStart.onRoute`: the route itself isn't in the log; such a start is marked "≈").

/// One log line of an export, at the phone's own clock (the times only matter relative to each other).
struct BoardLine: Equatable {
    var at: Date
    var install: String
    var app: String
    var kind: String
    var text: String
}

struct BoardStartRow: Codable, Equatable {
    var install: String
    var app: String
    var at: Date
    var leg: String
    var how: String
    var vehicle: String
    var byHand: Bool
    var wrong: String?          // "wrong way", "hand pick", "wrong bus"
    var onboardFrom: String?    // what said you were on one
    var seconds: Double?        // on board → ride start (nil: not known)
    var now: Double?            // on board → the start the rules as they are now make (nil: not known)
    var nowWhy: String?         // "stop near, more legs", "the way it watched", "≈ by its route"
}

struct BoardMiss: Codable, Equatable {
    var install: String
    var app: String
    var from: Date
    var to: Date
    var how: String             // "by hand", "watching off"
}

struct BoardReport: Codable, Equatable {
    var starts: [BoardStartRow]
    var missed: [BoardMiss]
}

enum Boarding {
    /// s at bus or train speed (while it watched) without a start by itself: it never started.
    static let neverAfter: TimeInterval = 120
    /// s: a moment it thought you might be on one (left the stop, the GPS boost) counts when the speed follows this soon.
    static let confirmWithin: TimeInterval = 180
    /// s: such a moment is where it began when it's at most this much before what the speed alone says.
    static let hintBefore: TimeInterval = 60
    /// m/s: the look's speed that says you were moving now (100 m in 30 s).
    static let movingNowSpeed: Double = BoardStart.movingMetres / BoardStart.movingWindow

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    /// "<received> <install> <app> (<build>) <yyyy-MM-dd HH:mm:ss> <kind> <text>" (format=text), one per line.
    static func lines(text: String) -> [BoardLine] {
        var out: [BoardLine] = []
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let p = raw.split(separator: " ", maxSplits: 6, omittingEmptySubsequences: false)
            guard p.count == 7, let at = clock.date(from: "\(p[4]) \(p[5])") else { continue }
            let rest = p[6].split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
            guard rest.count == 2 else { continue }
            out.append(BoardLine(at: at, install: String(p[1]), app: String(p[2]), kind: String(rest[0]), text: String(rest[1])))
        }
        return sorted(out)
    }

    /// The JSON export's uploads.
    static func lines(_ e: Export) -> [BoardLine] {
        var out: [BoardLine] = []
        for u in e.uploads {
            for s in u.lines {
                guard let l = LogLine.parse(s, tz: 0) else { continue }
                out.append(BoardLine(at: l.at, install: u.install, app: u.app.split(separator: " ").first.map(String.init) ?? u.app,
                                     kind: l.kind, text: l.text))
            }
        }
        return sorted(out)
    }

    /// By phone, then time; the same line sent twice once.
    private static func sorted(_ l: [BoardLine]) -> [BoardLine] {
        var seen = Set<String>()
        var out: [BoardLine] = []
        for x in l.sorted(by: { $0.install != $1.install ? $0.install < $1.install : $0.at < $1.at }) {
            let k = "\(x.install)|\(x.at.timeIntervalSince1970)|\(x.kind)|\(x.text)"
            if seen.insert(k).inserted { out.append(x) }
        }
        return out
    }

    // MARK: reading a look

    /// "wait · moving 11 m/s 34 s · …" → (11, 34).
    static func moving(_ text: String) -> (speed: Double, seconds: Double)? {
        guard let r = text.range(of: "wait · moving ") else { return nil }
        let w = text[r.upperBound...].split(separator: " ")
        guard w.count >= 4, w[1] == "m/s", w[3] == "s", let v = Double(w[0]), let s = Double(w[2]) else { return nil }
        return (v, s)
    }

    /// "wait · at a change: not going yet (360 m in 30 s, …" → 360.
    static func changeMetres(_ text: String) -> Double? {
        guard let r = text.range(of: "not going yet (") else { return nil }
        let w = text[r.upperBound...].split(separator: " ")
        guard w.count >= 4, w[1] == "m", w[2] == "in", let m = Double(w[0]) else { return nil }
        return m
    }

    /// "ride refused · Go board onto bus 375·8672: its stop 390 m from you (±9)" → (390, 9).
    static func refused(_ text: String) -> (metres: Double, accuracy: Double)? {
        guard text.hasPrefix("refused · Go board onto"), let r = text.range(of: "its stop ") else { return nil }
        let w = text[r.upperBound...].split(separator: " ")
        guard w.count >= 2, let m = Double(w[0]) else { return nil }
        var acc: Double = 0
        if let a = text.range(of: "(±") {
            let n = text[a.upperBound...].prefix { $0.isNumber || $0 == "." }
            acc = Double(n) ?? 0
        }
        return (m, acc)
    }

    /// "start · Go board · bus 305·6962 · its stop 18500 m from you · leg 1/1" → (how, vehicle, leg).
    static func start(_ text: String) -> (how: String, vehicle: String, leg: String)? {
        guard text.hasPrefix("start · ") else { return nil }
        let parts = text.dropFirst("start · ".count).components(separatedBy: " · ")
        guard let leg = parts.last(where: { $0.hasPrefix("leg ") }) else { return nil }
        // "by speed · 40 km/h for 76 s · bus 305·6962 · …": the how runs until the vehicle
        let v = parts.firstIndex { $0.hasPrefix("bus ") || $0.hasPrefix("train ") || $0 == "no vehicle yet" } ?? 1
        let how = parts[0..<max(1, v)].joined(separator: " · ")
        let vehicle = v < parts.count ? parts[v] : "?"
        return (how, vehicle, String(leg.dropFirst(4)))
    }

    /// "1/3" → 3.
    static func legs(_ leg: String) -> Int { Int(leg.split(separator: "/").last ?? "") ?? 1 }

    /// The line of "bus 305·6962" / "305·6962": "305".
    static func line(_ vehicle: String) -> String? {
        guard let k = vehicleKey(vehicle), let i = k.firstIndex(of: "·") else { return nil }
        return String(k[..<i])
    }

    // MARK: the replay

    private struct Episode {
        var onboard: Date?
        var onboardFrom: String?
        var hint: (at: Date, from: String)?     // left the stop, GPS boost: counts when the speed follows
        var fastSince: Date?                    // looks at bus speed (for "never started")
        var lastFast: Date?
        var calls: [(at: Date, why: String, vehicle: String?, planned: Bool, speed: Double)] = []
        var routeRun: [Date] = []               // looks in a row held by "no bus or train fits your gps" at speed
        var routeAt: Date?
        var plannedSuffix: String?              // "6964" of "(planned)" / "planned ·6964"
        var lastStartCall: (at: Date, vehicle: String, speed: Double, planned: Bool)?
        var wrong: String?
        var watching = false
    }

    static func analyse(_ all: [BoardLine]) -> BoardReport {
        var starts: [BoardStartRow] = []
        var missed: [BoardMiss] = []
        var lineOf: [String: String] = [:]          // trip suffix → line, from "vehicle shown · 305·6964"
        var ep = Episode()
        var install = ""
        func reset(keepWatching: Bool = false) { let w = ep.watching; ep = Episode(); if keepWatching { ep.watching = w } }
        func noteMiss(_ l: BoardLine, _ how: String) {
            if let a = ep.fastSince, let b = ep.lastFast, b.timeIntervalSince(a) >= neverAfter {
                missed.append(BoardMiss(install: l.install, app: l.app, from: ep.onboard ?? a, to: l.at, how: how))
            }
        }
        for l in all {
            if l.install != install { install = l.install; reset() }
            let t = l.text
            if l.kind == "match" {
                if t.hasPrefix("vehicle shown · "), let k = t.dropFirst("vehicle shown · ".count).split(separator: " ").first,
                   let i = k.firstIndex(of: "·") {
                    lineOf[String(k[k.index(after: i)...])] = String(k[..<i])
                }
                if t.hasPrefix("board"), let r = t.range(of: "planned ·") {
                    ep.plannedSuffix = String(t[r.upperBound...].prefix(4))
                } else if t.hasPrefix("board"), let r = t.range(of: " (planned)") {
                    let before = t[..<r.lowerBound]
                    if let k = before.split(separator: " ").last, let i = k.firstIndex(of: "·") { ep.plannedSuffix = String(k[k.index(after: i)...]) }
                }
                if t.hasPrefix("depart · "), let r = t.range(of: "left ") {
                    let hh = String(t[r.upperBound...].prefix(8))
                    let day = clock.string(from: l.at).prefix(10)
                    if let at = clock.date(from: "\(day) \(hh)") { ep.hint = (at, "left its stop") }
                }
                if let m = moving(t) {
                    let fast: Bool = m.seconds >= WaitStart.movingFor
                    if fast {
                        if ep.onboard == nil {
                            let bySpeed = l.at.addingTimeInterval(-m.seconds)
                            if let h = ep.hint, l.at.timeIntervalSince(h.at) <= confirmWithin, h.at < bySpeed,
                               bySpeed.timeIntervalSince(h.at) <= hintBefore {
                                ep.onboard = h.at; ep.onboardFrom = h.from
                            } else {
                                ep.onboard = bySpeed; ep.onboardFrom = "\(Int(m.speed)) m/s for \(Int(m.seconds)) s"
                            }
                        }
                        if ep.fastSince == nil { ep.fastSince = l.at }
                        ep.lastFast = l.at
                    } else if m.seconds <= 0 && m.speed < 2, let last = ep.lastFast, l.at.timeIntervalSince(last) > WaitStart.window {
                        // stood still for longer than the window: what came before was another moment
                        ep.onboard = nil; ep.onboardFrom = nil; ep.fastSince = nil; ep.lastFast = nil; ep.routeRun = []; ep.hint = nil
                    }
                    // the first look at bus or train speed (its seconds so far before it): a moment it may have begun
                    if !fast, m.speed >= WaitStart.vehicleSpeed, ep.onboard == nil, ep.hint == nil {
                        ep.hint = (l.at.addingTimeInterval(-m.seconds), "\(Int(m.speed)) m/s, then for \(Int(WaitStart.movingFor)) s")
                    }
                    if fast && t.contains("held by no bus or train fits your gps") {
                        ep.routeRun.append(l.at)
                        if ep.routeRun.count >= BoardStart.routeLooks, ep.routeAt == nil { ep.routeAt = l.at }
                    } else if !t.contains("no candidates") && !t.contains("· start ") {
                        ep.routeRun = []
                    }
                    if let r = t.range(of: " · start ") {
                        let v = String(t[r.upperBound...])
                        let planned = ep.plannedSuffix.map { v.hasSuffix("·" + $0) } ?? false
                        ep.lastStartCall = (l.at, v, m.speed, planned)
                    }
                    if t.contains(" · wrong bus ") { ep.wrong = ep.wrong ?? "wrong bus" }
                }
                if t.hasPrefix("wait · "), t.contains(" · not started: no way on from it"), let c = ep.lastStartCall,
                   l.at.timeIntervalSince(c.at) <= 10, c.planned {
                    // (`BoardStart.way`) the planned one: the way it watched rides it
                    if ep.onboard != nil { ep.calls.append((l.at, "the way it watched", c.vehicle, true, c.speed)) }
                }
            }
            if l.kind == "ride" {
                if t.hasPrefix("wait · watching on") || t.hasPrefix("wait · watching again") {
                    if !ep.watching { reset() }
                    ep.watching = true
                }
                if t.hasPrefix("wait · watching off") {
                    if !t.contains("the trip started") && !t.contains("closed") { noteMiss(l, "watching off") }
                    ep.watching = false
                }
                if t.hasPrefix("gps · bus or train speed suspected"), ep.hint == nil { ep.hint = (l.at, "gps boost") }
                if let m = changeMetres(t), m >= 180 {
                    if ep.onboard == nil { ep.onboard = l.at.addingTimeInterval(-30); ep.onboardFrom = "change \(Int(m)) m in 30 s" }
                    if ep.fastSince == nil { ep.fastSince = l.at }
                    ep.lastFast = l.at
                }
                if let r = refused(t), let c = ep.lastStartCall, l.at.timeIntervalSince(c.at) <= 10 {
                    ep.calls.append((l.at, "refused \(Int(r.metres)) m (±\(Int(r.accuracy)))", c.vehicle, c.planned, c.speed))
                }
                if t.hasPrefix("hand pick") { ep.wrong = ep.wrong ?? "hand pick" }
                if let s = start(t) {
                    let byHand = s.how.contains("hand")
                    var wrong = ep.wrong
                    if s.how.contains("wrong way") { wrong = "wrong way" }
                    var row = BoardStartRow(install: String(l.install.prefix(8)), app: l.app, at: l.at, leg: s.leg, how: s.how,
                                            vehicle: s.vehicle, byHand: byHand, wrong: wrong, onboardFrom: ep.onboardFrom,
                                            seconds: ep.onboard.map { l.at.timeIntervalSince($0) }, now: nil, nowWhy: nil)
                    if let on = ep.onboard {
                        var best: (Date, String)? = (l.at, byHand ? "by hand" : "as logged")
                        if byHand { best = nil }
                        let n = legs(s.leg)
                        for c in ep.calls {
                            var take = false, why = ""
                            if c.why.hasPrefix("refused"), let r = refusedNumbers(c.why) {
                                take = !BoardStart.refuses(stopMetres: r.0, accuracy: r.1, legsLeft: n, movingNow: c.speed >= movingNowSpeed)
                                why = "stop near, more legs"
                            } else if c.why == "the way it watched" {
                                take = true; why = c.why
                            }
                            if take, best == nil || c.at < best!.0 { best = (c.at, why) }
                        }
                        // (`BoardStart.onRoute`) the planned line's bus, nothing fitting: by its route
                        if let r = ep.routeAt, s.vehicle.hasPrefix("bus "), let p = ep.plannedSuffix, let pl = lineOf[p],
                           line(s.vehicle) == pl, best == nil || r < best!.0 {
                            best = (r, "≈ by its route")
                        }
                        if let b = best { row.now = b.0.timeIntervalSince(on); row.nowWhy = b.1 }
                    }
                    if byHand { noteMiss(l, "by hand") }
                    starts.append(row)
                    reset()
                }
                if t.hasPrefix("end · ") { reset(keepWatching: false) }
            }
        }
        return BoardReport(starts: starts, missed: missed)
    }

    private static func refusedNumbers(_ why: String) -> (Double, Double)? {
        // "refused 390 m (±9)"
        let w = why.split(separator: " ")
        guard w.count >= 3, let m = Double(w[1]) else { return nil }
        let a = Double(w[3].trimmingCharacters(in: CharacterSet(charactersIn: "(±)"))) ?? 0
        return (m, a)
    }

    // MARK: words

    static func table(_ r: BoardReport) -> String {
        var out: [String] = []
        out.append("install  app      leg   how                              vehicle          on board from             before   now      why now")
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "MM-dd HH:mm"
        for s in r.starts {
            let how = (s.how + (s.wrong.map { " [\($0)]" } ?? "")).padding(toLength: 32, withPad: " ", startingAt: 0)
            let veh = s.vehicle.padding(toLength: 16, withPad: " ", startingAt: 0)
            let from = (s.onboardFrom ?? "-").padding(toLength: 25, withPad: " ", startingAt: 0)
            let b = s.byHand ? "hand" : (s.seconds.map { "\(Int($0)) s" } ?? "-")
            let n = s.now.map { "\(Int($0)) s" } ?? "-"
            out.append("\(s.install) \(s.app.padding(toLength: 8, withPad: " ", startingAt: 0)) \(s.leg.padding(toLength: 5, withPad: " ", startingAt: 0)) \(how) \(veh) \(from) \(b.leftPad(6))  \(n.leftPad(6))  \(s.nowWhy ?? "")")
        }
        for m in r.missed {
            out.append("never started by itself: \(m.install.prefix(8)) \(m.app) for \(Int(m.to.timeIntervalSince(m.from))) s at bus or train speed, then \(m.how)")
        }
        let s = summary(r)
        out.append("")
        out.append("by itself with an on-board moment: \(s.count) · median \(s.medianBefore.map { "\(Int($0)) s" } ?? "-") as logged → \(s.medianNow.map { "\(Int($0)) s" } ?? "-") now"
                   + " · by hand \(s.byHand) · wrong \(s.wrong) · never started by itself \(r.missed.count)")
        return out.joined(separator: "\n")
    }

    struct Summary: Equatable {
        var count: Int
        var medianBefore: Double?
        var medianNow: Double?
        var byHand: Int
        var wrong: Int
    }

    static func summary(_ r: BoardReport) -> Summary {
        let auto = r.starts.filter { !$0.byHand && $0.seconds != nil }
        func median(_ x: [Double]) -> Double? {
            guard !x.isEmpty else { return nil }
            let s = x.sorted()
            return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
        }
        return Summary(count: auto.count, medianBefore: median(auto.compactMap(\.seconds)),
                       medianNow: median(auto.compactMap { $0.now ?? $0.seconds }),
                       byHand: r.starts.filter(\.byHand).count, wrong: r.starts.filter { $0.wrong != nil }.count)
    }
}
