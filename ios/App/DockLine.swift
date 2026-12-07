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
    /// (0.54.1) The walk to the first stop is never under this share of the line (the walker visibly moves on it); the
    /// walk at the end never over this share (the rides keep the room, the tick stays clearly the end).
    static let walkShare = 0.2
    static let walkEndShare = 0.12

    /// The parts across `width`: the walk to the first stop (always, 0.54.9: even a walk of 0 minutes, so the walker
    /// has somewhere to wait), each ride, the walk at the end (when
    /// there is one), a gap between each and before the tick. Each part as wide as it is long (the waits at a change
    /// are the small gaps), never under its shortest (the rest share what's left). (0.54.1) The first walk at least
    /// `walkShare` of the line, the walk at the end at most `walkEndShare`.
    static func parts(width: Double, leave: Double, rides: [Ride], end: Double) -> [Part] {
        guard let first = rides.first, let last = rides.last, width > 0 else { return [] }
        var kinds: [(Kind, Double, Double, Int?)] = []       // kind, seconds, start, ride
        let walk: Double = first.departure - leave
        kinds.append((.walk, max(0, walk), leave, nil))
        for (k, r) in rides.enumerated() { kinds.append((.ride, max(0, r.arrival - r.departure), r.departure, k)) }
        let after: Double = end - last.arrival
        if after >= minWalkSeconds { kinds.append((.walkEnd, after, last.arrival, nil)) }
        let avail: Double = max(0, width - tick - gap * Double(kinds.count))
        let walkLeast: Double = max(minWalk, walkShare * width)
        let least: [Double] = kinds.map { $0.0 == .walk ? walkLeast : minChip }
        let most: [Double] = kinds.map { $0.0 == .walkEnd ? max(minChip, walkEndShare * width) : .infinity }
        let widths: [Double] = share(avail, seconds: kinds.map { $0.1 }, least: least, most: most)
        var out: [Part] = []
        var x: Double = 0
        for (k, w) in zip(kinds, widths) {
            out.append(Part(kind: k.0, x: x, w: w, start: k.2, ride: k.3))
            x += w + gap
        }
        return out
    }

    /// `total` shared by `seconds`, none under its `least` nor over its `most` (those get their bound; the others
    /// share the rest). Over first, then under; what's left once every part is bound goes to the unbounded ones.
    static func share(_ total: Double, seconds: [Double], least: [Double], most: [Double]? = nil) -> [Double] {
        let top: [Double] = most ?? least.map { _ in .infinity }
        var bound: [Int: Double] = [:]
        while true {
            let left: Double = max(0, total - bound.values.reduce(0, +))
            let open: [Int] = seconds.indices.filter { bound[$0] == nil }
            let sum: Double = open.reduce(0) { $0 + seconds[$1] }
            var w: [Double] = seconds.indices.map { bound[$0] ?? 0 }
            for i in open { w[i] = sum > 0 ? left * seconds[i] / sum : left / Double(open.count) }
            let over: [Int] = open.filter { w[$0] > top[$0] }
            let under: [Int] = open.filter { w[$0] < least[$0] }
            if open.isEmpty {
                return spread(w, total: total, seconds: seconds, top: top)
            }
            if !over.isEmpty {
                for i in over { bound[i] = top[i] }
                continue
            }
            if under.isEmpty { return w }
            if open.count == under.count {
                for i in under { w[i] = least[i] }
                return w
            }
            for i in under { bound[i] = least[i] }
        }
    }

    /// Room left once every part sits at a bound: to the parts with no upper bound, as long as they are.
    private static func spread(_ w: [Double], total: Double, seconds: [Double], top: [Double]) -> [Double] {
        let extra: Double = total - w.reduce(0, +)
        let free: [Int] = w.indices.filter { top[$0] == .infinity }
        guard extra > 0, !free.isEmpty else { return w }
        let sum: Double = free.reduce(0) { $0 + seconds[$1] }
        var out: [Double] = w
        for i in free { out[i] += sum > 0 ? extra * seconds[i] / sum : extra / Double(free.count) }
        return out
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
    /// (0.54.1) A position older than this isn't used (time places the walker instead).
    static let freshFix = 120.0
    /// A start closer to the stop than this says nothing about the walk (time places the walker).
    static let minStartMetres = 30.0
    /// Before the leave time you count as walking once you are this much (and this far) closer to the stop.
    static let earlyShare = 0.1
    static let earlyMetres = 40.0

    /// How much of the walk has gone by the clock (0…1): from when you leave to when the first ride leaves.
    static func walked(now: Double, leave: Double, departure: Double) -> Double {
        guard departure > leave else { return 1 }
        return min(1, max(0, (now - leave) / (departure - leave)))
    }

    /// (0.54.1) Where the walker is: `walked` (0…1), `ready` (before the leave time, still at the start: the gentle
    /// idle), `byPlace` (from your position, not the clock).
    struct Walk: Equatable, Sendable {
        let walked: Double
        let ready: Bool
        let byPlace: Bool
        /// (0.54.9) At the stop you board at: the walker stands at the end of the walk, by the first chip, and waits
        /// (no step bob).
        var waiting: Bool = false
    }

    /// (0.54.9) Within this of the stop you board at, you are there (the walk is done, whatever the clock says).
    static let atStopMetres = 60.0
    /// (0.54.9) A walk of 0 minutes (the trip was planned from the stop) counts as there, unless a fresh position says
    /// you are farther than this from it.
    static let awayMetres = 120.0

    /// (0.54.9) Field, 7 Dec: standing at Veghel, Busstation a minute before the 305, the walker sat at the start of the
    /// walk (the clock said you hadn't left yet) and the button said "Walk to Veghel". You are at the stop you board at
    /// once a fresh position is within `atStopMetres` of it, or when there is no walk to it (`walkSeconds` under
    /// `minWalkSeconds`) and no fresh position puts you more than `awayMetres` away.
    static func atBoardingStop(walkSeconds: Double, metres: Double?, fixAge: Double?) -> Bool {
        let fresh: Double? = (fixAge ?? 0) <= freshFix ? metres : nil
        if let m = fresh, m <= atStopMetres { return true }
        guard walkSeconds < minWalkSeconds else { return false }
        if let m = fresh { return m <= awayMetres }
        return true
    }

    /// (0.54.1) The walk so far. With a fresh position and a start (`walkStart`): the share of the distance to the stop
    /// already covered; without one, the clock (`walked`). Before the leave time it sits at the start (`ready`), unless
    /// you have clearly set off already.
    /// (0.54.9) At the stop you board at (`atBoardingStop`): the end of the walk, waiting.
    static func walk(now: Double, leave: Double, departure: Double, start: Double?, metres: Double?, fixAge: Double?) -> Walk {
        if atBoardingStop(walkSeconds: departure - leave, metres: metres, fixAge: fixAge) {
            let fresh: Bool = metres != nil && (fixAge ?? 0) <= freshFix
            return Walk(walked: 1, ready: false, byPlace: fresh, waiting: true)
        }
        guard departure > leave else { return Walk(walked: 1, ready: false, byPlace: false) }
        var place: Double? = nil
        var covered: Double = 0
        if let s = start, let m = metres, s >= minStartMetres, (fixAge ?? 0) <= freshFix {
            covered = s - m
            place = min(1, max(0, covered / s))
        }
        if now < leave {
            if let g = place, g >= earlyShare, covered >= earlyMetres { return Walk(walked: g, ready: false, byPlace: true) }
            return Walk(walked: 0, ready: true, byPlace: place != nil)
        }
        if let g = place { return Walk(walked: g, ready: false, byPlace: true) }
        return Walk(walked: walked(now: now, leave: leave, departure: departure), ready: false, byPlace: false)
    }

    /// (0.54.1) How far from the stop the walk started: the farthest seen (`previous`, `metres`). Seen first only once
    /// the walk is under way (`timeWalked`, the clock's share), it's worked back from there, as if the clock was right.
    static func walkStart(previous: Double?, metres: Double?, timeWalked: Double) -> Double? {
        guard let m = metres else { return previous }
        guard let p = previous else { return m / max(0.1, 1 - min(1, max(0, timeWalked))) }
        return max(p, m)
    }

    /// The walker's centre on the walk: `walked` along it, kept inside the walk (never on a chip; at the first stop
    /// it stops). Nil: no walk.
    static func walkerX(_ parts: [Part], walked: Double) -> Double? {
        guard let w = parts.first(where: { $0.kind == .walk }) else { return nil }
        return clamp(w.x + walked * w.w, w.x + walker, w.end - walker)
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

    /// The number in the ring and the word under it: "15" "min"; an hour or more "1 h 05" (no word under it). (0.54.18,
    /// field: "1:05" with "h" under it ran into the ring's stroke)
    static func ringText(_ m: Int) -> (number: String, unit: String) {
        let v: Int = max(0, m)
        if v < 60 { return ("\(v)", "min") }
        return ("\(v / 60) h \(String(format: "%02d", v % 60))", "")
    }

    /// (0.54.18) Over this many minutes to go the ring doesn't count down: it says when ("05:39", "leave at"), grey, empty.
    static let ringFar = 180

    /// What the ring says: the word over the number (nil: none), the number, the word under it; `far`: the time itself.
    struct Face: Equatable, Sendable {
        let top: String?
        let number: String
        let unit: String
        let far: Bool
    }

    /// "leave in / 15 / min", "leave in / 1 h 20", and over three hours "05:39 / leave at" (at the stop: "leaves …").
    /// `time`: the clock time it counts to.
    static func face(_ m: Int, atStop: Bool, time: String) -> Face {
        if m > ringFar { return Face(top: nil, number: time, unit: atStop ? "leaves at" : "leave at", far: true) }
        let t = ringText(m)
        return Face(top: atStop ? "leaves in" : "leave in", number: t.number, unit: t.unit, far: false)
    }

    /// How full the ring is: by the minutes, empty when it says the time (`ringFar`).
    static func faceProgress(_ m: Int) -> Double { m > ringFar ? 0 : progress(m) }

    // MARK: the button

    /// The one primary button: walk to the stop, "Yes, I'm on it" (`BoardAsk` asks), the short list (in its place),
    /// "I'm on the 305", take the next one, watch again; none. (0.54.9) `wait`: at the stop you board at, "Waiting for
    /// the 305" (a quiet state, not a button: nothing to do yet), never "Walk to …".
    enum Primary: String, Equatable, Sendable { case walk, board, pick, onIt, wait, takeNext, watchAgain, none }

    static func primary(state: TripDock.State, ask: BoardAsk.Prompt, canWalk: Bool, hasNext: Bool, planned: Bool,
                        atStop: Bool = false) -> Primary {
        if planned { return .none }
        switch ask {
        case .confirm: return .board
        case .pick: return .pick
        case .nothing: break
        }
        let waits: [TripDock.State] = [.picked, .watching, .leaveSoon, .atStop]
        if atStop, waits.contains(state) { return .wait }
        switch state {
        // (0.54.18, field: "Walk to …" hours before) no green step until it's about time to leave (`TripDock.watchWindow`)
        case .picked: return .none
        case .watching, .leaveSoon: return canWalk ? .walk : .onIt
        case .atStop, .boarding: return .onIt
        case .gone: return hasNext ? .takeNext : .none
        case .ended: return .watchAgain
        case .empty, .riding, .change: return .none
        }
    }

    // MARK: words

    /// (0.54.1) The stop you board at, by its own name ("Veghel, Busstation", not just the town), with where to stand
    /// when it's known: "Veghel, Busstation · Stop C". `fallback`: when the planner gave no name.
    static func stopName(_ stop: String, spot: String? = nil, fallback: String = "the stop") -> String {
        let n: String = stop.trimmingCharacters(in: .whitespacesAndNewlines)
        let name: String = n.isEmpty ? fallback : n
        guard let sp = spot?.trimmingCharacters(in: .whitespacesAndNewlines), !sp.isEmpty else { return name }
        if name.lowercased().hasSuffix(sp.lowercased()) { return name }
        return "\(name) · \(sp)"
    }

    /// "Walk to Veghel, Busstation · Stop C".
    /// (0.54.18) The longest the one button says, so it never wraps (the stop's full name is in the words above it).
    static let ctaMax = 28

    /// The walk on the one button, one line: "Walk to Stop C" where to stand is known, else the stop ("Walk to Veghel
    /// Busstation"), its own part when the town makes it too long ("Walk to Centraal Station"), else "Walk to the stop".
    static func walkTitle(_ stop: String, spot: String? = nil) -> String {
        if let sp = spot?.trimmingCharacters(in: .whitespacesAndNewlines), !sp.isEmpty { return fitWalk(sp) }
        let n: String = stop.trimmingCharacters(in: .whitespacesAndNewlines)
        if n.isEmpty { return "Walk to the stop" }
        let whole: String = "Walk to " + n.replacingOccurrences(of: ", ", with: " ").replacingOccurrences(of: ",", with: " ")
        if whole.count <= ctaMax { return whole }
        if let last = n.split(separator: ",").last.map({ $0.trimmingCharacters(in: .whitespaces) }), !last.isEmpty {
            return fitWalk(last)
        }
        return "Walk to the stop"
    }

    private static func fitWalk(_ place: String) -> String {
        let w: String = "Walk to \(place)"
        return w.count <= ctaMax ? w : "Walk to the stop"
    }

    /// (0.54.9) At the stop: "Waiting for the 305", "Waiting for the Intercity".
    static func waitTitle(line: String, isTrain: Bool) -> String { "Waiting for the \(BoardAsk.name(line: line, isTrain: isTrain))" }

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
    /// `from`: (0.54.18) the stop's full name while the button says only "Walk to Stop C".
    static func sub(state: TripDock.State, leave: String, stop: String, arrive: String, time: String, from: String? = nil) -> String {
        let end: String = "\(arrive) \(time)"
        switch state {
        case .atStop: return "At \(stop) · \(end)"
        case .boarding: return "Checking you’re on it · \(end)"
        default:
            guard let f = from, !f.isEmpty else { return "\(leave) · \(end)" }
            return "\(leave) · \(end) · from \(f)"
        }
    }

    /// The ring for a screen reader: "Leave in 15 minutes", "Leave now"; at the stop it counts to the departure.
    static func ringSpoken(_ m: Int, atStop: Bool, time: String? = nil) -> String {
        // (0.54.18) far off the ring says the time: so does VoiceOver
        if m > ringFar, let t = time { return atStop ? "Leaves at \(t)" : "Leave at \(t)" }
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
