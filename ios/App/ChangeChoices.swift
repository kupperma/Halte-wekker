import Foundation

/// (0.46.1) At a change: every bus from the station's stops (all its stop letters) that gets you to the next leg's stop,
/// ranked by when it gets there, live, with the walk to its own stop letter counted; and a quiet "Faster:" when another
/// one gets there clearly sooner than the planned one (late, say) and can still be made.
///
/// Why (field, 2026-12-01 18:53, 's-Hertogenbosch, going home to Veghel): the change list came from the planner, which
/// only returns ways no other way beats (leaves later and still gets there as soon), and the app then hid those too.
/// With the 306 planned 18:58 running 21 min late (19:19, Veghel 19:40) the 158 at 19:00 from stop D (Veghel 19:46: it
/// goes round by Rosmalen, Berlicum and Heeswijk-Dinther, 46 min against the 306's 30) was beaten, so it never showed:
/// only 306s did. Now the list is the stop's own board, each bus by where its own next stops take it.
///
/// Plain values only (seconds since 1970, metres), so it can be tested; `docs/change-choices-vectors.json` holds the
/// cases both platforms check.
enum ChangeChoices {
    /// At least this much sooner than the planned one, to be offered.
    static let gain: TimeInterval = 300
    /// The walk there and at least this to spare before it leaves, to be offered.
    static let spare: TimeInterval = 60
    /// A call within this of the next leg's stop is that stop (another letter of the same bus station, say).
    static let radius: Double = 300
    /// Walking is this much longer than as the crow flies.
    static let detour: Double = 1.25
    /// The walking speed when yours isn't learned yet (m/s).
    static let walkSpeed: Double = 1.25

    /// One bus (or train) from the station, with when it gets to the next leg's stop.
    struct Option: Equatable, Sendable, Identifiable {
        var id: String { tripId }
        var tripId: String
        var line: String
        /// The stop letter or platform ("D"), or "".
        var letter: String
        /// The stop's name, as the board has it.
        var stop: String
        var departure: TimeInterval
        var scheduled: TimeInterval
        var live: Bool
        var cancelled: Bool
        /// When it gets to the next leg's stop (live when the board's times are).
        var arrival: TimeInterval
        /// Seconds of walking from where you are to its stop letter.
        var walk: TimeInterval
        var isTrain: Bool = false
        var stopId: String = ""
        var lat: Double? = nil
        var lon: Double? = nil
        var headsign: String = ""
        /// Its trip starts at this stop: a delay here, before it has left, is only a prediction.
        var origin: Bool = false

        var delayMinutes: Int { live ? Int(((departure - scheduled) / 60).rounded()) : 0 }
    }

    /// One of a departure's next stops.
    struct Call: Equatable, Sendable {
        var stopId: String
        var lat: Double
        var lon: Double
        var arrival: TimeInterval?
    }

    /// When a departure gets to the next leg's stop: the first of its next stops that is one of `ids`, or within
    /// `radius` of it (and has a time). Nil: it doesn't go there.
    static func reach(_ calls: [Call], ids: [String], at dest: GeoPoint) -> TimeInterval? {
        let wanted = Set(ids)
        for c in calls {
            guard let a = c.arrival else { continue }
            if wanted.contains(c.stopId) { return a }
            let d: Double = Geo.metres(GeoPoint(lat: c.lat, lon: c.lon), dest)
            if d <= radius { return a }
        }
        return nil
    }

    /// Seconds to walk `metres` (as the crow flies) at `speed` m/s (0 or less: `walkSpeed`), in whole minutes, a minute
    /// at least.
    static func walkSeconds(metres: Double, speed: Double) -> TimeInterval {
        let v: Double = speed > 0 ? speed : walkSpeed
        let s: Double = max(0, metres) * detour / v
        let mins: Double = max(1, (s / 60).rounded(.up))
        return mins * 60
    }

    /// The ones you can still walk to (not cancelled, leaving no sooner than the walk there), each trip once (the first),
    /// earliest there first; the same time there: the one that leaves first.
    static func rank(_ options: [Option], now: TimeInterval) -> [Option] {
        var seen = Set<String>()
        let kept: [Option] = options.filter { o in
            guard !o.cancelled, o.departure >= now + o.walk else { return false }
            return seen.insert(o.tripId).inserted
        }
        return kept.enumerated().sorted { a, b in
            if a.element.arrival != b.element.arrival { return a.element.arrival < b.element.arrival }
            if a.element.departure != b.element.departure { return a.element.departure < b.element.departure }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// (travel S3b, change-5, logs-9, INV-18) `rank` up to `ahead` s from now, with yours (`yoursKey`) kept while `keep`
    /// (the core keeps it in its choices: it can still come or you can run for it, though it leaves sooner than your
    /// walk to it by this board), where it gets there among the rest. A cancelled one is never put back.
    static func keepingYours(_ options: [Option], now: TimeInterval, ahead: TimeInterval, yoursKey: String?, keep: Bool) -> [Option] {
        var rows: [Option] = rank(options, now: now).filter { $0.departure <= now + ahead }
        guard keep, let k = yoursKey, !rows.contains(where: { $0.tripId == k }),
              let p = options.first(where: { $0.tripId == k && !$0.cancelled }) else { return rows }
        let at: Int = rows.firstIndex { o in
            o.arrival > p.arrival || (o.arrival == p.arrival && o.departure > p.departure)
        } ?? rows.count
        rows.insert(p, at: at)
        return rows
    }

    /// The one to offer instead of the planned one: it gets there at least `gain` sooner than the planned one does
    /// (as listed, else `plannedArrival`), and can be walked to with `spare` to go. The earliest there of those. Nil:
    /// none, or nothing to compare with. A delay of the planned one at the stop its trip starts from is only predicted
    /// (field, 1 December: the 306 "+21" left at 18:59): it's compared by its timetable then.
    static func faster(_ options: [Option], planned: String, plannedArrival: TimeInterval? = nil, now: TimeInterval) -> (option: Option, sooner: Int)? {
        let listed: Option? = options.first(where: { $0.tripId == planned && !$0.cancelled })
        var mine: TimeInterval? = listed?.arrival ?? plannedArrival
        if let l = listed, l.origin, l.departure > l.scheduled { mine = l.arrival - (l.departure - l.scheduled) }
        guard let p = mine else { return nil }
        let best: Option? = rank(options, now: now).first { o in
            o.tripId != planned && o.departure >= now + o.walk + spare && o.arrival <= p - gain
        }
        guard let b = best else { return nil }
        return (option: b, sooner: Int(((p - b.arrival) / 60).rounded()))
    }

    /// "stop D", "Perron 2", or the stop's name.
    static func fromWords(letter: String, stop: String) -> String {
        let l = letter.trimmingCharacters(in: .whitespaces)
        if l.isEmpty { return stop }
        let short: Bool = l.count <= 3 && l.allSatisfy { $0.isLetter || $0.isNumber }
        return short ? "stop \(l)" : l
    }

    /// "Faster: 158 at 19:00 from stop D, home 19:46"
    static func text(line: String, letter: String, stop: String, departure: String, dest: String, arrival: String) -> String {
        "Faster: \(line) at \(departure) from \(fromWords(letter: letter, stop: stop)), \(dest) \(arrival)"
    }
}
