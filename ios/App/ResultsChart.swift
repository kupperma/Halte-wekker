import Foundation

/// (0.53.0) Plan's trip results as a chart you pan like a camera (concept S3): a two-hour window over a time axis, one
/// row per trip, drag left for later. The window and snap math, which trips get a row, whether a trip can still be
/// caught, the best trip (`SafePick` over the ones you can catch) and every word the screen and VoiceOver say. Plain
/// values, Foundation only (tested; the same rules on Android, docs/results-chart-vectors.json).
///
/// Times are seconds since 1970; `off` is the local time's offset from UTC in seconds (the ticks are local half hours).
enum ResultsChart {
    static let window: Double = 7200            // the window: two hours
    static let tick: Double = 1800              // it snaps to half hours
    static let maxRows = 5
    static let back: Double = 1800              // the earliest window starts half an hour before now
    static let labelEdge: Double = 16           // no axis label within this of the chart's edges
    static let rowHeight: Double = 44
    static let minWalk: Double = 6
    static let minChange: Double = 14
    /// (0.53.2) The longest track: rows hold whole trips, so a long one widens it (at most five hours).
    static let maxSpan: Double = 18000
    /// (0.57.0) The most the track grows to for a long trip to or from Germany (Utrecht to Berlin takes 7 to 7.5 hours).
    static let longestSpan: Double = 57600

    /// (0.57.0) The longest track for this answer: `maxSpan` (five hours) as before, unless the Plan's from or to is plainly
    /// German (`german`) and even its shortest trip (`shortest`: the least arrive − start) is longer; then whole half
    /// hours of that plus the two-hour window, at most 16 hours. A Dutch plan keeps five hours, whatever its trips.
    static func cap(shortest: Double?, german: Bool) -> Double {
        guard german, let s = shortest, s > maxSpan else { return maxSpan }
        return min(longestSpan, (s / tick).rounded(.up) * tick + window)
    }

    /// (0.53.2) Room right of the track for the arrival flag ("15:50" at the end of each bar).
    static let capRoom: Double = 52

    // MARK: the window

    static func floorTick(_ t: Double, off: Int) -> Double { ((t + Double(off)) / tick).rounded(.down) * tick - Double(off) }
    static func ceilTick(_ t: Double, off: Int) -> Double { ((t + Double(off)) / tick).rounded(.up) * tick - Double(off) }
    static func roundTick(_ t: Double, off: Int) -> Double { ((t + Double(off)) / tick + 0.5).rounded(.down) * tick - Double(off) }

    /// The earliest window: from the half hour at or before half an hour ago.
    static func minStart(now: Double, off: Int) -> Double { floorTick(now - back, off: off) }

    /// The latest window: the last service an hour into it (never before the earliest).
    static func maxStart(lastDepart: Double?, now: Double, off: Int) -> Double {
        let lo: Double = minStart(now: now, off: off)
        guard let l = lastDepart else { return lo }
        return max(lo, floorTick(l, off: off) - 3600)
    }

    /// Where the window opens: leaving now, the half hour before now; leaving at a time, the half hour before it;
    /// to be there by a time, the two hours up to the half hour after it.
    static func initialStart(now: Double, anchor: Double?, arriveBy: Bool, off: Int) -> Double {
        let s: Double
        if let a = anchor {
            s = arriveBy ? ceilTick(a, off: off) - window : floorTick(a, off: off)
        } else {
            s = floorTick(now, off: off)
        }
        return max(s, minStart(now: now, off: off))
    }

    private static func clamp(_ x: Double, _ lo: Double, _ hi: Double) -> Double { min(max(x, lo), max(lo, hi)) }

    /// Where a drag comes to rest. `current`: where the finger let go; `projected`: where its fling would carry it.
    /// Reduce Motion: no momentum. A fling goes at most two hours from where the drag began; it snaps to the nearest
    /// half hour, within the limits.
    static func settle(start: Double, current: Double, projected: Double, min lo: Double, max hi: Double, reduceMotion: Bool, off: Int) -> Double {
        let t: Double = clamp(reduceMotion ? current : projected, start - window, start + window)
        return clamp(roundTick(t, off: off), lo, hi)
    }

    /// Earlier (−1) or Later (+1) by one half hour: the buttons and VoiceOver's swipe up or down.
    static func step(start: Double, by: Int, min lo: Double, max hi: Double) -> Double {
        clamp(start + Double(by) * tick, lo, hi)
    }

    /// Ask for more trips: the window ends within half an hour of the last one loaded (or none are).
    static func needsMore(start: Double, loadedUntil: Double?) -> Bool {
        guard let u = loadedUntil else { return true }
        return start + window + tick >= u
    }

    struct Tick: Equatable {
        let t: Double
        let x: Double
        let full: Bool
        let text: String
        let visible: Bool
    }

    /// The axis for a view starting at `view` on a chart `width` points wide: a mark each half hour, "21:00" on the
    /// hour, ":30" between; no label within `labelEdge` of either edge.
    /// (0.53.2) `scale`: points per second (the fitted track, `scale(width:span:)`); nil: the width is two hours.
    static func ticks(view: Double, width: Double, off: Int, scale: Double? = nil) -> [Tick] {
        var out: [Tick] = []
        let k: Double = scale ?? width / window
        var t: Double = floorTick(view, off: off)
        while t <= view + width / k {
            let x: Double = (t - view) * k
            let full: Bool = Int((t + Double(off)).truncatingRemainder(dividingBy: 3600)) == 0
            let vis: Bool = x > labelEdge && x < width - labelEdge
            out.append(Tick(t: t, x: x, full: full, text: full ? hhmm(t, off: off) : ":30", visible: vis))
            t += tick
        }
        return out
    }

    /// Hour marks and now passed between two positions (the window's middle): a selection tick for each hour, a rigid
    /// one for now.
    static func crossings(from a: Double, to b: Double, now: Double, off: Int) -> (hours: Int, now: Bool) {
        let ha: Double = ((a + Double(off)) / 3600).rounded(.down)
        let hb: Double = ((b + Double(off)) / 3600).rounded(.down)
        return (Int(abs(hb - ha)), (a < now) != (b < now))
    }

    // MARK: trips

    struct Leg: Equatable {
        let kind: String        // "bus", "train", "tram", "metro", "ferry"
        let label: String       // "306", "IC"
        let depart: Double
        let arrive: Double
    }

    struct Trip: Equatable, Identifiable {
        let id: String
        let start: Double       // leave your door (or where you are)
        let depart: Double      // the first ride leaves
        let arrive: Double      // there, door to door
        let legs: [Leg]
        var tight = false
        /// "2 min to change at Eindhoven" (the way's own words, `OptionCard.changeWarning`).
        var tightWords: String?
        /// "IC to Eindhoven, then bus 305" (`OptionCard.via`).
        var via: String?
        var cancelled = false
    }

    enum State: String, Equatable { case open, departed, tooLate, cancelled }

    /// Gone (left more than 30 s ago), too late (you'd have had to set off more than a minute and a half ago: as
    /// `LiveKeep.keep`), cancelled, or still to catch.
    static func state(_ t: Trip, now: Double) -> State {
        if t.cancelled { return .cancelled }
        if t.depart < now - 30 { return .departed }
        if t.start < now - 90 { return .tooLate }
        return .open
    }

    static func catchable(_ t: Trip, now: Double) -> Bool { state(t, now: now) == .open }

    /// (0.53.2) The trips with a row in the window starting at `start`: whole ones only (you set off in the window, and
    /// it's there within `maxSpan`), the best one and one per first line first, the rest by when they're there
    /// (`TripVariety.pick`); by when they leave.
    /// (travel S8a) `open`: whether a trip can still be taken, as the Plan frame says; nil: `catchable` at `now`.
    /// (0.57.0) `cap`: the longest track (`cap(shortest:german:)`); `maxSpan` as before.
    static func rows(_ trips: [Trip], start: Double, now: Double, best: String? = nil, max mx: Int = maxRows,
                     open: ((Trip) -> Bool)? = nil, cap: Double = maxSpan) -> [Trip] {
        let inWin: [Trip] = trips.filter { $0.start >= start && $0.depart < start + window && $0.arrive <= start + cap }
        return TripVariety.pick(inWin, now: now, best: best, max: mx, open: open)
    }

    /// (0.53.2) The track's time for these rows: to the half hour after the last one is there, at least two hours, at
    /// most `maxSpan`.
    static func span(_ rows: [Trip], start: Double, cap: Double = maxSpan) -> Double {
        guard let end = rows.map(\.arrive).max() else { return window }
        let s: Double = ((end - start) / tick).rounded(.up) * tick
        return min(cap, max(window, s))
    }

    /// (0.53.2) Points per second on a chart `width` wide showing `span` (the flag's room kept free on the right).
    static func scale(width: Double, span: Double) -> Double { max(1, width - capRoom) / span }

    /// (0.53.2) A bar's line number only where it fits whole, 4 to spare each side (never a cut "1"); else its
    /// colour and the trip's label say it.
    static func labelFits(text: Double, bar: Double) -> Bool { text + 8 <= bar }

    /// (0.53.2) The line under the chart: how to see later trips, or why Later can't (at the last one loaded).
    static func laterHint(atEnd: Bool, loading: Bool) -> String {
        guard atEnd else { return "\u{2190} drag left for later" }
        return loading ? "Loading later trips\u{2026}" : "No later trips loaded"
    }

    /// The best trip: the hotfix's pick (`SafePick`: the soonest there, unless its change is tight and a safe one is
    /// there at most 10 min later) among the ones you can still catch.
    static func best(_ trips: [Trip], now: Double, fastest: String?) -> String? {
        best(trips, open: { catchable($0, now: now) }, fastest: fastest)
    }

    /// (travel S8a, plan-5) The best trip among the ones the Plan frame says can be taken (`frame.plan`, INV-33).
    static func best(_ trips: [Trip], open can: (Trip) -> Bool, fastest: String?) -> String? {
        let open: [Trip] = trips.filter(can)
        let ways: [SafePick.Way] = open.map { SafePick.Way(id: $0.id, arrive: $0.arrive, tight: $0.tight) }
        let f: String? = open.contains(where: { $0.id == fastest }) ? fastest : nil
        return SafePick.suggested(ways, fastest: f)
    }

    /// (travel S8a review, plan-4) The best trip: among the ones that are sure (`sure`: the frame's `open`) while there is
    /// one, else among the ones that can be taken. A row that may be late (a no-live bus you catch only if it runs late)
    /// stays on the chart and can be tapped, but is never the suggestion over a sure one.
    static func best(_ trips: [Trip], open can: (Trip) -> Bool, sure: (Trip) -> Bool, fastest: String?) -> String? {
        let sureOnes: [Trip] = trips.filter { can($0) && sure($0) }
        return best(sureOnes.isEmpty ? trips : sureOnes, open: can, fastest: fastest)
    }

    struct Segment: Equatable {
        enum Kind: String { case walk, ride, change }
        let kind: Kind
        let from: Double
        let to: Double
        var label = ""
        var mode = ""
    }

    /// A trip's bars: the walk to the first ride, each ride, a change between rides, the walk at the end.
    static func segments(_ t: Trip) -> [Segment] {
        var out: [Segment] = []
        guard let first = t.legs.first, let last = t.legs.last else { return out }
        if first.depart > t.start { out.append(Segment(kind: .walk, from: t.start, to: first.depart)) }
        for (i, l) in t.legs.enumerated() {
            if i > 0 { out.append(Segment(kind: .change, from: t.legs[i - 1].arrive, to: l.depart)) }
            out.append(Segment(kind: .ride, from: l.depart, to: l.arrive, label: l.label, mode: l.kind))
        }
        if t.arrive > last.arrive { out.append(Segment(kind: .walk, from: last.arrive, to: t.arrive)) }
        return out
    }

    static func minWidth(_ k: Segment.Kind) -> Double { k == .change ? minChange : minWalk }

    /// A bar's place on a chart `width` points wide whose left edge is `origin`: never thinner than `minWidth`, a
    /// widened one centred on its time. (0.53.2) `scale`: points per second (nil: the width is two hours).
    static func place(from a: Double, to b: Double, origin: Double, width: Double, minWidth mw: Double, scale: Double? = nil) -> (x: Double, w: Double) {
        let ppm: Double = scale ?? width / window
        let raw: Double = (b - a) * ppm
        let w: Double = max(mw, raw)
        return ((a - origin) * ppm - (w - raw) / 2, w)
    }

    /// The large-text list's strip: each part's share of the trip, door to door ("bus", "train", "walk", "change").
    static func strip(_ t: Trip) -> [(kind: String, f: Double)] {
        let tot: Double = t.arrive - t.start
        return segments(t).map { g in (g.kind == .ride ? g.mode : g.kind.rawValue, tot > 0 ? (g.to - g.from) / tot : 0) }
    }

    // MARK: words

    static func hhmm(_ t: Double, off: Int) -> String {
        let m: Int = ((Int(((t + Double(off)) / 60).rounded(.down)) % 1440) + 1440) % 1440
        return String(format: "%02d:%02d", m / 60, m % 60)
    }

    /// The range chip: "20:00–22:00".
    static func rangeText(start: Double, off: Int) -> String { hhmm(start, off: off) + "\u{2013}" + hhmm(start + window, off: off) }

    /// The bubble while dragging: "Later · 21:00 – 23:00".
    static func bubble(later: Bool, start: Double, off: Int) -> String {
        (later ? "Later" : "Earlier") + " \u{00B7} " + hhmm(start, off: off) + " \u{2013} " + hhmm(start + window, off: off)
    }

    /// Said after every window change: "Showing 20:30 to 22:30, 4 trips".
    static func announcement(start: Double, count: Int, off: Int) -> String {
        let c: String = count == 0 ? "no trips" : (count == 1 ? "1 trip" : "\(count) trips")
        return "Showing \(hhmm(start, off: off)) to \(hhmm(start + window, off: off)), \(c)"
    }

    static func duration(_ minutes: Int) -> String {
        let m: Int = max(0, minutes)
        if m < 60 { return "\(m) min" }
        return String(format: "%d h %02d min", m / 60, m % 60)
    }

    static func bestWord(dest: String, home: Bool) -> String { home ? "Best way home" : "Best way to \(dest)" }

    static func word(_ l: Leg) -> String { l.kind == "train" ? l.label : "\(l.kind) \(l.label)" }
    static func lines(_ legs: [Leg]) -> String { legs.map(word).joined(separator: ", then ") }

    enum Tone: String { case best, warning, plain }

    /// The line under the times: a tight change in its own words (orange), the best one ("Best way home · direct
    /// bus 306"), else how it goes.
    static func tag(_ t: Trip, best: Bool, bestWord bw: String) -> (text: String, tone: Tone) {
        let ln: String = lines(t.legs)
        let direct: Bool = t.legs.count == 1
        if t.tight { return (t.tightWords ?? "Tight change", .warning) }
        let n: Int = t.legs.count - 1
        if best { return (bw + " \u{00B7} " + (direct ? "direct " + ln : (n == 1 ? "1 change" : "\(n) changes")), .best) }
        return (direct ? "Direct \u{00B7} " + ln : (t.via ?? ln), .plain)
    }

    /// One trip for VoiceOver and TalkBack: "Leave 20:49, arrive 21:14, 25 min, bus 306. Best way home."
    static func label(_ t: Trip, now: Double, best: Bool, bestWord bw: String, off: Int) -> String {
        let p: String
        switch state(t, now: now) {
        case .open: p = "Leave"
        case .departed: p = "Departed"
        case .tooLate: p = "Too late for"
        case .cancelled: p = "Cancelled"
        }
        return said(t, p, best: best, bestWord: bw, off: off)
    }

    /// (travel S8a, SPEC 4.14) A Plan row's state as the frame gives it (`frame.plan`, INV-33): the core's
    /// `open|mayBeLate|tooLate|departed|cancelled|afterDeadline`.
    enum Row: String, Equatable { case open, mayBeLate, tooLate, departed, cancelled, afterDeadline }

    /// (travel S8a) The label with the frame's state: a no-live late bus you can still reach "may be late" (plan-4); a
    /// trip there after the deadline is drawn as too late (plan-3).
    static func label(_ t: Trip, row: Row, best: Bool, bestWord bw: String, off: Int) -> String {
        let p: String
        switch row {
        case .open: p = "Leave"
        case .mayBeLate: p = "May be late, leave"
        case .departed: p = "Departed"
        case .tooLate, .afterDeadline: p = "Too late for"
        case .cancelled: p = "Cancelled"
        }
        return said(t, p, best: best, bestWord: bw, off: off)
    }

    /// (travel S8a) The line under the times with the frame's state: "May be late · …" (orange) for a no-live late bus
    /// you can still reach, "Too late · …" for one there after the deadline; else `tag`.
    static func tag(_ t: Trip, row: Row, best: Bool, bestWord bw: String) -> (text: String, tone: Tone) {
        let base = tag(t, best: best, bestWord: bw)
        switch row {
        case .mayBeLate: return ("May be late \u{00B7} " + base.text, .warning)
        case .afterDeadline: return ("Too late \u{00B7} " + base.text, .warning)
        default: return base
        }
    }

    private static func said(_ t: Trip, _ p: String, best: Bool, bestWord bw: String, off: Int) -> String {
        let mins: Int = Int(((t.arrive - t.depart) / 60).rounded())
        var s: String = "\(p) \(hhmm(t.depart, off: off)), arrive \(hhmm(t.arrive, off: off)), \(duration(mins)), \(lines(t.legs))."
        if t.tight { s += " " + (t.tightWords ?? "Tight change") + "." }
        if best { s += " " + bw + "." }
        return s
    }
}
