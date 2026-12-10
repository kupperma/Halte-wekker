import Foundation

/// (0.52.5) Field, 2 December, the 158 to Veghel that started by itself: "Bolkenplein is closer to my home", and "why
/// is the middle bar so long?". Two plain rules, tested against docs/ride-stops-vectors.json (Android checks the same):
/// - where to get off a bus or train you didn't plan (`nearest`): of its stops still to come, the one with the shortest
///   walk to the place (your Home, or where the trip goes), by straight line times `HomeAlight.streets`; with a note
///   when your own stop isn't one of them (`notOn`). Only the stop: the wake rules stay as they are.
/// - every stop still to come as a dot on the ride's bar, placed by its time (`bar`), a long run with no stop labelled
///   ("no stops · 18 min"), and the list: the next 3, "N more stops ›", then yours (`list`).
enum RideStops {
    /// One stop of the vehicle's trip.
    struct Call: Equatable, Sendable {
        var name: String
        var point: GeoPoint
        var arrival: Double?            // s (nil: no time)
    }

    static let streets = 1.3
    /// Whole minutes it must save on the walk against the stop it has, to move it.
    static let minGain = 2

    /// Minutes to walk from `a` to `b` at `speed` m/s (whole minutes up, at least one).
    static func walkMinutes(_ a: GeoPoint, _ b: GeoPoint, speed: Double) -> Int {
        let m: Double = Geo.metres(a, b) * streets
        return max(1, Int((m / max(0.3, speed) / 60).rounded(.up)))
    }

    /// Of the calls after `from` (where you are or got on) with a time, the one with the shortest walk to `place` (the
    /// earlier on a tie). Nil: it is `current` already, or `current` (a call index; -1: none set) is within `minGain`
    /// minutes of it.
    static func nearest(calls: [Call], from: Int, current: Int, place: GeoPoint, speed: Double) -> Int? {
        guard from >= -1, from + 1 < calls.count else { return nil }
        var best: (i: Int, walk: Int)? = nil
        for i in (from + 1)..<calls.count where calls[i].arrival != nil {
            let w = walkMinutes(calls[i].point, place, speed: speed)
            if best == nil || w < best!.walk { best = (i, w) }
        }
        guard let b = best, b.i != current else { return nil }
        if current > from, current < calls.count {
            let had = walkMinutes(calls[current].point, place, speed: speed)
            if had - b.walk < minGain { return nil }
        }
        return b.i
    }

    /// m: one of your own stops this near a call is that call.
    static let sameStop = 60.0

    /// Your own stop (`own`, its name and spot) isn't among the calls after `from`: "Bolkenplein isn't on the 158 ·
    /// nearest: Veghel, Noord". Nil: it is, or nothing is known.
    static func notOn(own: [(name: String, point: GeoPoint)], calls: [Call], from: Int, line: String, isTrain: Bool, nearest: String?) -> String? {
        guard let first = own.first, !first.name.isEmpty, from + 1 < calls.count else { return nil }
        let rest = calls.suffix(from: max(0, from + 1))
        let served = own.contains { o in rest.contains { Geo.metres($0.point, o.point) <= sameStop || $0.name == o.name } }
        guard !served else { return nil }
        let what = isTrain ? "this train" : "the \(line.isEmpty ? "bus" : line)"
        let n = nearest.map { " · nearest: \($0)" } ?? ""
        return "\(first.name) isn’t on \(what)\(n)"
    }

    // MARK: the bar and the list

    /// s: a run this long between two stops in a row (or the last and yours) is labelled.
    static let gapLabel = 10.0 * 60

    struct Gap: Equatable, Sendable {
        var from: Double                // 0…1 along the bar
        var to: Double
        var minutes: Int
    }

    struct Bar: Equatable, Sendable {
        var dots: [Double]              // 0…1, every stop still to come before yours, by its time
        var gaps: [Gap]                 // the long runs with no stop
    }

    /// `stops`: the times of the stops after where you got on up to yours (yours last, nil times left out); `start` the
    /// leg's start, `end` your stop's time; `now`. Dots for the ones after `now` (yours is the bar's end, not a dot);
    /// a gap wherever two in a row (from now's spot) are `gapLabel` or more apart.
    static func bar(stops: [Double?], start: Double, end: Double, now: Double) -> Bar {
        guard end > start else { return Bar(dots: [], gaps: []) }
        let span = end - start
        let f: (Double) -> Double = { min(1, max(0, ($0 - start) / span)) }
        let times: [Double] = stops.compactMap { $0 }.filter { $0 > now && $0 < end }.sorted()
        var gaps: [Gap] = []
        var prev: Double = max(start, min(now, end))
        for t in times + [end] {
            if t - prev >= gapLabel { gaps.append(Gap(from: f(prev), to: f(t), minutes: Int(((t - prev) / 60).rounded()))) }
            prev = t
        }
        return Bar(dots: times.map(f), gaps: gaps)
    }

    /// "no stops · 18 min"
    static func gapWords(_ minutes: Int) -> String { "no stops · \(minutes) min" }

    /// (0.54.26) The long run the bar says, with its ends: `from` the stop it starts at (nil: from where you are now),
    /// `to` the one it ends at. 9 December, on the IC to Breda at 09:46: "no stops · 14 min" (Tilburg → Breda) read as
    /// "no stops left" while Tilburg was 10 minutes ahead.
    struct Run: Equatable, Sendable {
        var from: String?
        var to: String
        var minutes: Int
    }

    /// Of the stops still to come (`stops`, before yours: name and time), then yours (`endName` at `end`), the first
    /// run of `gapLabel` or more with no stop, from now (or the leg's `start`, before it left). Nil: none.
    static func run(stops: [(name: String, at: Double?)], endName: String, start: Double, end: Double, now: Double) -> Run? {
        guard end > start else { return nil }
        var ahead: [(name: String, at: Double)] = []
        for s in stops {
            guard let t = s.at, t > now, t < end else { continue }
            ahead.append((name: s.name, at: t))
        }
        ahead.sort { $0.at < $1.at }
        ahead.append((name: endName, at: end))
        var prev: (name: String?, at: Double) = (nil, max(start, min(now, end)))
        for s in ahead {
            if s.at - prev.at >= gapLabel { return Run(from: prev.name, to: s.name, minutes: Int(((s.at - prev.at) / 60).rounded())) }
            prev = (s.name, s.at)
        }
        return nil
    }

    /// "Tilburg → Breda · no stops · 14 min"; from where you are: "no stops to Breda · 13 min".
    static func runWords(_ r: Run) -> String {
        guard let f = r.from else { return "no stops to \(r.to) · \(r.minutes) min" }
        return "\(f) → \(r.to) · no stops · \(r.minutes) min"
    }

    /// The list: of the stops still to come before yours (`count` of them), the next `shown` (3), then how many more
    /// fold away ("N more stops ›"), all of them when `open`. Yours is always the last row, after it.
    static let shown = 3
    static func list(count: Int, open: Bool) -> (rows: Int, more: Int) {
        let n = max(0, count)
        if open || n <= shown + 1 { return (n, 0) }
        return (shown, n - shown)
    }

    /// "1 more stop ›", "12 more stops ›"
    static func moreWords(_ n: Int) -> String { "\(n) more stop\(n == 1 ? "" : "s") ›" }

    /// The stop tapped is yours now: "Your stop: Bolkenplein" (with Undo).
    static func setWords(_ name: String) -> String { "Your stop: \(name)" }

    /// (night fix, ride-1) The vehicle's stops for this leg: from where you got on (`start`; 0 when that isn't found)
    /// up to your stop (`end`), by where they are on the trip, never by the clock. It was the whole trip once your stop's
    /// time was 2 minutes past (a late bus without live times): stops after yours above "get off", and "Next:" one of
    /// them. `fresh`: your stop's time is still to come (or at most `staleAfter` past): only then is it your arrival.
    /// `boarded`: where you got on was found. Nil: your stop isn't within `nearMetres` of any of its timed stops.
    struct Cut: Equatable, Sendable {
        let start: Int
        let end: Int
        let boarded: Bool
        let fresh: Bool
    }
    static let cutNearMetres: Double = 1500
    static let staleAfter: Double = 120

    static func legCut(_ calls: [Call], from: GeoPoint, to: GeoPoint, now: Double) -> Cut? {
        let timed: [Int] = calls.indices.filter { calls[$0].arrival != nil }
        guard let e = timed.min(by: { Geo.metres(calls[$0].point, to) < Geo.metres(calls[$1].point, to) }),
              Geo.metres(calls[e].point, to) < cutNearMetres, let arr = calls[e].arrival else { return nil }
        var start: Int = 0
        var boarded: Bool = false
        if let b = timed.min(by: { Geo.metres(calls[$0].point, from) < Geo.metres(calls[$1].point, from) }),
           Geo.metres(calls[b].point, from) < cutNearMetres, let dep = calls[b].arrival, dep < arr, b <= e {
            start = b
            boarded = true
        }
        return Cut(start: start, end: e, boarded: boarded, fresh: arr > now - staleAfter)
    }
}
