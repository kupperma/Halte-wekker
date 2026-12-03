import Foundation

/// (0.54.0, D6 "Line with countdown ring") The trip dock while you wait: a countdown ring, two lines of words, the trip
/// as one proportional line (the walk dotted, each ride a chip as wide as it is long, a small gap at a change, a tick
/// where you arrive), the walker on the walk, and one primary button that says the next step. Only the dock's looks:
/// what it watches and when the ride starts stay `TripDock`'s, `BoardAsk`'s and `GoStore`'s. Plain values, Foundation
/// only (tested; the same rules on Android, docs/dock-line-vectors.json). Times in seconds since 1970, sizes in points.
enum DockLine {
    // MARK: the line

    /// A ride of the trip: when it leaves and arrives, its chip's words and kind.
    struct Ride: Equatable, Sendable {
        var departure: Double
        var arrival: Double
        var label: String
        var isTrain: Bool
    }

    enum Kind: String, Equatable, Sendable { case walk, ride, walkEnd }

    /// A part of the line, from `x` for `w` points; `ride`: the ride's index (rides only).
    struct Part: Equatable, Sendable {
        let kind: Kind
        let x: Double
        let w: Double
        let start: Double
        var ride: Int? = nil
        var end: Double { x + w }
    }

    /// The gap at a change (and before the tick), the tick's width, the shortest walk (the walker has room on it) and
    /// the shortest chip.
    static let gap = 4.0
    static let tick = 3.0
    static let minWalk = 44.0
    static let minChip = 8.0
    /// A walk shorter than this isn't drawn (the planner's rounding).
    static let minWalkSeconds = 60.0

    /// The parts across `width`: the walk to the first stop (when there is one), each ride, the walk at the end (when
    /// there is one), a gap between each and before the tick. Each part as wide as it is long (the waits at a change
    /// are the small gaps), never under its shortest (the rest share what's left).
    static func parts(width: Double, leave: Double, rides: [Ride], end: Double) -> [Part] {
        guard let first = rides.first, let last = rides.last, width > 0 else { return [] }
        var kinds: [(Kind, Double, Double, Int?)] = []       // kind, seconds, start, ride
        let walk: Double = first.departure - leave
        if walk >= minWalkSeconds { kinds.append((.walk, walk, leave, nil)) }
        for (k, r) in rides.enumerated() { kinds.append((.ride, max(0, r.arrival - r.departure), r.departure, k)) }
        let after: Double = end - last.arrival
        if after >= minWalkSeconds { kinds.append((.walkEnd, after, last.arrival, nil)) }
        let avail: Double = max(0, width - tick - gap * Double(kinds.count))
        let widths: [Double] = share(avail, seconds: kinds.map { $0.1 }, least: kinds.map { $0.0 == .walk ? minWalk : minChip })
        var out: [Part] = []
        var x: Double = 0
        for (k, w) in zip(kinds, widths) {
            out.append(Part(kind: k.0, x: x, w: w, start: k.2, ride: k.3))
            x += w + gap
        }
        return out
    }

    /// `total` shared by `seconds`, none under its `least` (those get their least; the others share the rest).
    static func share(_ total: Double, seconds: [Double], least: [Double]) -> [Double] {
        var fixed = Set<Int>()
        while true {
            let left: Double = total - fixed.reduce(0) { $0 + least[$1] }
            let open: [Int] = seconds.indices.filter { !fixed.contains($0) }
            let sum: Double = open.reduce(0) { $0 + seconds[$1] }
            var w: [Double] = least
            for i in open { w[i] = sum > 0 ? max(0, left) * seconds[i] / sum : max(0, left) / Double(open.count) }
            let under: [Int] = open.filter { w[$0] < least[$0] }
            if under.isEmpty || open.count == under.count {
                for i in under { w[i] = least[i] }
                return w
            }
            fixed.formUnion(under)
        }
    }

    // MARK: words on the line

    /// A chip's padding each side of its words.
    static let chipPad = 4.0

    /// A chip's words fit in it (centred, never cut): else they're dropped.
    static func chipLabelShows(chipWidth: Double, labelWidth: Double) -> Bool { labelWidth + 2 * chipPad <= chipWidth }

    /// Where a chip's words start: centred in it.
    static func chipLabelX(_ p: Part, labelWidth: Double) -> Double { p.x + (p.w - labelWidth) / 2 }

    /// The least room between two times under the line.
    static let labelGap = 4.0

    /// A time under the line: its words, where it starts and how wide.
    struct Label: Equatable, Sendable {
        let text: String
        let x: Double
        let w: Double
        var end: Double { x + w }
    }

    /// The times under the line: each ride's departure centred under its chip's start (kept inside the line), the
    /// arrival at the right edge. `fits`: none of them touch (else the dock lists them instead, `rows`).
    static func times(_ parts: [Part], width: Double, texts: [String], widths: [Double], arrive: String, arriveWidth: Double)
        -> (labels: [Label], fits: Bool) {
        let rides: [Part] = parts.filter { $0.kind == .ride }
        var out: [Label] = []
        for (k, p) in rides.enumerated() where k < texts.count && k < widths.count {
            let w: Double = widths[k]
            out.append(Label(text: texts[k], x: min(max(0, p.x - w / 2), max(0, width - w)), w: w))
        }
        out.append(Label(text: arrive, x: max(0, width - arriveWidth), w: arriveWidth))
        // right to left: a time moves left (still under its part's start) to keep clear of the next one
        for k in stride(from: out.count - 2, through: 0, by: -1) {
            let p: Part = rides[k]
            let w: Double = out[k].w
            let x: Double = min(out[k].x, out[k + 1].x - labelGap - w)
            out[k] = Label(text: out[k].text, x: max(x, p.x - w, 0), w: w)
        }
        var fits = true
        for k in out.indices.dropFirst() where out[k].x < out[k - 1].end + labelGap { fits = false }
        return (out, fits)
    }

    // MARK: the walker

    /// The walker's radius (it stays this far inside the walk).
    static let walker = 14.0

    /// How much of the walk has gone (0…1): from when you leave to when the first ride leaves.
    static func walked(now: Double, leave: Double, departure: Double) -> Double {
        guard departure > leave else { return 1 }
        return min(1, max(0, (now - leave) / (departure - leave)))
    }

    /// The walker's centre on the walk: as far along as the walk has gone, kept inside the walk (never on a chip; at
    /// the first stop it stops). Nil: no walk.
    static func walkerX(_ parts: [Part], now: Double, leave: Double, departure: Double) -> Double? {
        guard let w = parts.first(where: { $0.kind == .walk }) else { return nil }
        return clamp(w.x + walked(now: now, leave: leave, departure: departure) * w.w, w.x + walker, w.end - walker)
    }

    /// "you" under the walker: centred under it, kept inside the walk as the walker is; hidden once it would come too
    /// close to the first ride's time (`first`).
    static func you(walkerX: Double, width: Double, walk: Part, first: Label?) -> (x: Double, shows: Bool) {
        let c: Double = clamp(walkerX, walk.x + width / 2, walk.end - width / 2)
        let x: Double = c - width / 2
        let shows: Bool = first.map { x + width + labelGap <= $0.x } ?? true
        return (x, shows)
    }

    static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
        if hi < lo { return (lo + hi) / 2 }
        return min(max(v, lo), hi)
    }

    // MARK: the ring

    /// The ring is full this many minutes ahead.
    static let ringFull = 30
    /// Minutes left: 30 s or less is 0 (as "Leave now", `TripDock.leaveWords`), else up to the next minute.
    static func minutes(target: Double, now: Double) -> Int {
        let s: Double = target - now
        if s <= 30 { return 0 }
        return Int((s / 60).rounded(.up))
    }

    /// What the ring counts down to: when you leave; at the stop (or checking you're on it), when it leaves.
    static func ringTarget(state: TripDock.State, leave: Double, departure: Double) -> Double {
        state == .atStop || state == .boarding ? departure : leave
    }

    static func progress(_ m: Int) -> Double { Double(min(max(0, m), ringFull)) / Double(ringFull) }

    /// Grey while there's time, green from 10 minutes, orange from 5.
    enum Tone: String, Equatable, Sendable { case quiet, soon, now }
    static func tone(_ m: Int) -> Tone { m <= 5 ? .now : m <= 10 ? .soon : .quiet }

    /// The number in the ring and the word under it: "15" "min"; an hour or more "1:05" "h".
    static func ringText(_ m: Int) -> (number: String, unit: String) {
        let v: Int = max(0, m)
        if v < 60 { return ("\(v)", "min") }
        return ("\(v / 60):\(String(format: "%02d", v % 60))", "h")
    }

    // MARK: the button

    /// The one primary button: walk to the stop, "Yes, I'm on it" (`BoardAsk` asks), the short list (in its place),
    /// "I'm on the 305", take the next one, watch again; none.
    enum Primary: String, Equatable, Sendable { case walk, board, pick, onIt, takeNext, watchAgain, none }

    static func primary(state: TripDock.State, ask: BoardAsk.Prompt, canWalk: Bool, hasNext: Bool, planned: Bool) -> Primary {
        if planned { return .none }
        switch ask {
        case .confirm: return .board
        case .pick: return .pick
        case .nothing: break
        }
        switch state {
        case .picked, .watching, .leaveSoon: return canWalk ? .walk : .onIt
        case .atStop, .boarding: return .onIt
        case .gone: return hasNext ? .takeNext : .none
        case .ended: return .watchAgain
        case .empty, .riding, .change: return .none
        }
    }

    // MARK: words

    /// "Bus 305", "Intercity", "Sprinter", "Train ICD".
    static func name(line: String, isTrain: Bool) -> String {
        if isTrain {
            switch line {
            case "IC": return "Intercity"
            case "SPR": return "Sprinter"
            case "": return "Train"
            default: return "Train \(line)"
            }
        }
        return line.isEmpty ? "Bus" : "Bus \(line)"
    }

    /// "Bus 305 at 14:05".
    static func title(line: String, isTrain: Bool, time: String) -> String { "\(name(line: line, isTrain: isTrain)) at \(time)" }

    /// Where you arrive, as the line says it: "home", else the place's own name.
    static func arriveWord(home: Bool, place: String) -> String { home || place.isEmpty ? "home" : place }

    /// The second line: "Leave in 15 min · home 15:34"; at the stop "At Bolkenplein · home 15:34".
    static func sub(state: TripDock.State, leave: String, stop: String, arrive: String, time: String) -> String {
        let end: String = "\(arrive) \(time)"
        switch state {
        case .atStop: return "At \(stop) · \(end)"
        case .boarding: return "Checking you’re on it · \(end)"
        default: return "\(leave) · \(end)"
        }
    }

    /// The ring for a screen reader: "Leave in 15 minutes", "Leave now"; at the stop it counts to the departure.
    static func ringSpoken(_ m: Int, atStop: Bool) -> String {
        let unit: String = m == 1 ? "minute" : "minutes"
        if atStop { return m <= 0 ? "Leaves now" : "Leaves in \(m) \(unit)" }
        return m <= 0 ? "Leave now" : "Leave in \(m) \(unit)"
    }

    /// The whole line for a screen reader: "Walk 9 minutes to Bolkenplein, bus 305 at 14:05, intercity, bus 5, home 15:34".
    static func spoken(walk: Int, stop: String, rides: [(line: String, isTrain: Bool)], firstTime: String, arrive: String, arriveTime: String) -> String {
        var parts: [String] = []
        if walk > 0 { parts.append("Walk \(walk) \(walk == 1 ? "minute" : "minutes") to \(stop)") }
        for (k, r) in rides.enumerated() {
            let n: String = spokenName(line: r.line, isTrain: r.isTrain)
            parts.append(k == 0 ? "\(n) at \(firstTime)" : n)
        }
        parts.append("\(arrive) \(arriveTime)")
        let s: String = parts.joined(separator: ", ")
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    static func spokenName(line: String, isTrain: Bool) -> String {
        if isTrain {
            switch line {
            case "IC": return "intercity"
            case "SPR": return "sprinter"
            case "": return "train"
            default: return "train \(line)"
            }
        }
        return line.isEmpty ? "bus" : "bus \(line)"
    }
}
