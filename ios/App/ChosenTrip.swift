import Foundation

/// (0.55.0, Android 0.22.0, concept T2 "Leave-in hero") The chosen trip page: the dock, opened all the way. One ring that
/// says when to leave, the times under it, three times of the same lines to swap between, the steps folded away, and one
/// green button. Only what it shows: the watching, the dock and the ride stay `TripDock`'s, `DockLine`'s and `GoStore`'s.
/// Plain values (tested; docs/chosen-trip-vectors.json, the same as Android). Times in seconds since 1970.
enum ChosenTrip {
    /// The ring is full at an hour to go.
    static let ringFull = 60
    static let soonAt = 10
    static let nowAt = 5
    static let ringSize: Double = 170
    /// At large text the ring gives the words its room.
    static let ringSizeLarge: Double = 120
    /// The hero's share of the page: 1 / (1 + 1.618), the golden ratio's smaller part.
    static let heroShare: Double = 0.382

    enum Tone: String, Equatable, Sendable { case quiet, soon, now }
    struct Ring: Equatable, Sendable { let tone: Tone; let progress: Double }

    /// Grey above 10 minutes, green at 10 or less, orange at 5 or less; how full: the minutes out of 60.
    static func ring(_ minutes: Int) -> Ring {
        let tone: Tone = minutes <= nowAt ? .now : minutes <= soonAt ? .soon : .quiet
        return Ring(tone: tone, progress: Double(min(max(minutes, 0), ringFull)) / Double(ringFull))
    }

    static func ringSize(largeText: Bool) -> Double { largeText ? ringSizeLarge : ringSize }

    struct Time: Equatable, Sendable { let id: String; let departure: Double; let lines: [String] }

    /// The three times under the hero: the one before, `anchor`, the one after, on the same lines (another bus is another
    /// way, not another time). Gone ones are dropped (the anchor never is), one departure seen twice counts once; at either
    /// end the window slides so it's still three. Never more than three; nothing when `anchor` isn't there.
    static func times(anchor: String, all: [Time], now: Double) -> [String] {
        guard let a = all.first(where: { $0.id == anchor }) else { return [] }
        let same: [Time] = all.filter { !$0.lines.isEmpty && $0.lines == a.lines && ($0.id == anchor || $0.departure >= now - 60) }
        var kept: [Time] = [a]
        for t in same.sorted(by: { $0.departure < $1.departure }) where t.id != anchor {
            if kept.contains(where: { abs($0.departure - t.departure) < 60 }) { continue }
            kept.append(t)
        }
        kept.sort { $0.departure < $1.departure }
        if kept.count <= 3 { return kept.map(\.id) }
        let i: Int = kept.firstIndex { $0.id == anchor } ?? 0
        let s: Int = min(max(i - 1, 0), kept.count - 3)
        return kept[s..<(s + 3)].map(\.id)
    }

    struct Ride: Equatable, Sendable {
        let line: String
        let isTrain: Bool
        let departure: Double
        let arrival: Double
        let fromStop: String
        let toStop: String
        var platform: String? = nil
        var walkBefore: Int = 0
    }

    enum Kind: String, Equatable, Sendable { case walk, ride, change, walkEnd, arrive }

    /// One step: when, and what to do. `ride`: which ride it belongs to; `board`: the first ride's (its departures board,
    /// "Buses from …", is this step's detail).
    struct Step: Equatable, Sendable {
        let kind: Kind
        let at: Double
        let what: String
        var ride: Int? = nil
        var board: Bool = false
    }

    /// Walk to the stop, each ride, each change (where to stand, the walk), the walk at the end, arrive.
    static func steps(leave: Double, end: Double, rides: [Ride], dest: String, home: Bool, walkAfter: Int) -> [Step] {
        guard let f = rides.first, let l = rides.last else { return [] }
        var out: [Step] = []
        if f.walkBefore > 0 { out.append(Step(kind: .walk, at: leave, what: "Walk \(f.walkBefore) min to \(f.fromStop)")) }
        for (k, r) in rides.enumerated() {
            if k > 0 {
                var w: String = "Change at \(r.fromStop)"
                if let sp = spot(isTrain: r.isTrain, platform: r.platform) { w += " · \(sp)" }
                if r.walkBefore > 0 { w += " · \(r.walkBefore) min walk" }
                out.append(Step(kind: .change, at: rides[k - 1].arrival, what: w, ride: k))
            }
            let name: String = DockLine.name(line: r.line, isTrain: r.isTrain)
            out.append(Step(kind: .ride, at: r.departure, what: "\(name) to \(r.toStop)", ride: k, board: k == 0))
        }
        let place: String = home || dest.isEmpty ? "home" : dest
        if walkAfter > 0 { out.append(Step(kind: .walkEnd, at: l.arrival, what: "Walk \(walkAfter) min to \(place)")) }
        out.append(Step(kind: .arrive, at: end, what: place == "home" ? "Arrive home" : "Arrive at \(place)"))
        return out
    }

    /// "platform 6b", "stop C": where to stand at a change, a short code only.
    static func spot(isTrain: Bool, platform: String?) -> String? {
        var p: String = (platform ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        for w in ["perron", "platform", "spoor", "track", "bay", "stand", "stop", "halte"] where p.lowercased().hasPrefix(w + " ") {
            p = String(p.dropFirst(w.count + 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        if p.isEmpty || p.count > 6 { return nil }
        return "\(isTrain ? "platform" : "stop") \(p)"
    }

    static func stepsTitle(_ n: Int) -> String { n == 1 ? "1 step" : "\(n) steps" }

    /// The stops a ride passes between where you get on and off (from its stops and their times, when the app has them).
    static func between(names: [String], times: [Double?], departure: Double, arrival: Double, from: String, to: String) -> [String] {
        var out: [String] = []
        for (k, n) in names.enumerated() {
            guard k < times.count, let t = times[k] else { continue }
            if t <= departure + 30 || t >= arrival - 30 { continue }
            if n.trimmingCharacters(in: .whitespaces).isEmpty || n == from || n == to { continue }
            if out.last == n { continue }
            out.append(n)
        }
        return out
    }

    /// After the chips: "· 1 h 32 · change at Den Bosch", "· 20 min", "· 1 h 30 · 2 changes".
    static func summary(duration: String, changes: [String]) -> String {
        switch changes.count {
        case 0: return "· \(duration)"
        case 1: return "· \(duration) · change at \(changes[0])"
        default: return "· \(duration) · \(changes.count) changes"
        }
    }

    enum Button: String, Equatable, Sendable { case take, walk, board, onIt, wait, takeNext, watchAgain, none }

    /// The one green button. A time you haven't taken: "Take the 21:33" (what Take does). The one you took: the dock's own
    /// next step (`DockLine.primary`): the walk to the stop, "Yes, I'm on it", "I'm on the 158", the next one, Watch
    /// again. Nil title: no button.
    static func button(docked: Bool, primary: DockLine.Primary, time: String, walkTitle: String, lineName: String,
                       nextTime: String?) -> (kind: Button, title: String?) {
        if !docked { return (.take, "Take the \(time)") }
        switch primary {
        case .walk: return (.walk, walkTitle)
        case .board: return (.board, BoardAsk.yes)
        case .onIt, .pick: return (.onIt, "I’m on the \(lineName)")
        // (0.54.9) at the stop: what's going on (not green), with "I'm on the 305" under it
        case .wait: return (.wait, "Waiting for the \(lineName)")
        case .takeNext:
            if let n = nextTime { return (.takeNext, "Take the \(n)") }
            return (.none, nil)
        case .watchAgain: return (.watchAgain, "Watch again")
        case .none: return (.none, nil)
        }
    }

    // MARK: (0.54.23) the in-app notice while the page is up

    /// Where an in-app notice shows: the banner at the top, in the page under its header, or not drawn (the page says
    /// it already: "Time to go" is the ring and the walk button, "You're on it" the dock). Field, 8 Dec 2026: "Time to
    /// go" covered the header and the top of the ring. The sound and the notices list keep it either way.
    enum NoticeSpot: String, Equatable, Sendable { case top, inline, hidden }

    static func noticeSpot(kind: String, pageUp: Bool) -> NoticeSpot {
        guard pageUp else { return .top }
        return kind == "go" || kind == "ok" ? .hidden : .inline
    }
}
