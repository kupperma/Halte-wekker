import Foundation

/// (0.54.2) What Plan's results do when the planner doesn't answer. Field, 4 Dec 2026 20:09 at Eindhoven Centraal, To
/// Home: the chart was a bare axis with "Transitous didn't answer in time", while the planner answered by hand in 1 s.
/// The extra "via" questions (`TripVariety`, 7 s to the first byte there) shared the urgent lane, its places and its
/// trouble note with the main question; one failed try was the end of it. Now: the main question is tried once more
/// after a short pause; still nothing, the last good answer for the same from and to stands in ("from 2 min ago");
/// nothing to stand in, the card says so with Try again and the stop's departures board. Plain values, Foundation only
/// (tested; the same rules on Android, docs/trip-load-vectors.json).
enum TripLoad {
    /// The pause before the one automatic retry, and the longest a pause after a 429 may make it.
    static let retryBase: Double = 1.5
    static let retryLongest: Double = 6
    /// How old a last good answer may be to stand in, and how far you may have moved since (from where you are).
    static let staleMaxAge: Double = 30 * 60
    static let staleMaxMoved: Double = 1000
    /// What the note under the card says when the planner can't be reached (no vendor's name).
    static let toast = "Couldn\u{2019}t reach the trip planner"

    /// The main question failed when no question of it brought a trip and at least one of them failed (a timeout, no
    /// connection, a 429 or a 5xx: not an answer with no trips, not a 4xx for a stop the planner doesn't know).
    static func failed(trips: Int, errors: Int) -> Bool { trips <= 0 && errors > 0 }

    /// Seconds to wait before trying the main question again (`attempt` 0: the first try just failed), nil for no retry:
    /// once only, and only after a failure. A pause after a 429 on its way makes it wait that long (`retryLongest` at most).
    static func retryDelay(attempt: Int, failed: Bool, coolingLeft: Double?) -> Double? {
        guard failed, attempt == 0 else { return nil }
        var wait: Double = retryBase
        if let c = coolingLeft, c.isFinite, c > wait { wait = c }
        return min(retryLongest, wait)
    }

    /// A last good answer for the same from and to: when it came, where you were (nil: a place, not where you are), and
    /// when its trips leave.
    struct Stale: Equatable, Sendable {
        let savedAt: Double
        let fromLat: Double?
        let fromLon: Double?
        let departures: [Double]
    }

    /// Whether `s` may stand in now: at most `staleMaxAge` old, from within `staleMaxMoved` of where you are now (when it
    /// was from where you were), and with a trip still to leave (a minute's grace).
    static func staleUsable(_ s: Stale?, now: Double, fromLat: Double?, fromLon: Double?) -> Bool {
        guard let s else { return false }
        let age: Double = now - s.savedAt
        guard age >= 0, age <= staleMaxAge else { return false }
        if let a = s.fromLat, let o = s.fromLon {
            guard let la = fromLat, let lo = fromLon else { return false }
            if TripVariety.distance(a, o, la, lo) > staleMaxMoved { return false }
        }
        return s.departures.contains { $0 > now - 60 }
    }

    /// What the results show.
    enum Show: String, Sendable {
        case fresh          // the answer
        case stale          // the last good answer, marked with its age
        case failed         // nothing: the planner couldn't be reached
        case none           // nothing: it answered, with no trips
    }

    static func decide(freshCount: Int, failed: Bool, staleOK: Bool) -> Show {
        if freshCount > 0 { return .fresh }
        if !failed { return .none }
        return staleOK ? .stale : .failed
    }

    /// The mark on a last good answer: "Couldn't refresh · from 2 min ago".
    static func staleText(age: Double) -> String {
        let m: Int = Int((max(0, age) / 60).rounded(.down))
        let when: String = m < 1 ? "from just now" : "from \(m) min ago"
        return "Couldn\u{2019}t refresh \u{00B7} " + when
    }

    /// The card with no trips in it (never a bare axis).
    struct Empty: Equatable, Sendable {
        let title: String
        let detail: String
        let primary: String
        let secondary: String?
    }

    /// `board`: a stop near the start is known or can be looked up (the departures board).
    static func empty(_ show: Show, board: Bool) -> Empty? {
        let second: String? = board ? "Use departures board" : nil
        switch show {
        case .failed:
            return Empty(title: "Couldn\u{2019}t load trips", detail: toast + ".", primary: "Try again", secondary: second)
        case .none:
            return Empty(title: "No trips found", detail: "Try another time, or check the places.", primary: "Try again", secondary: second)
        case .fresh, .stale:
            return nil
        }
    }

    /// The note under the card: only once nothing can be shown, and never a vendor's name.
    static func note(_ show: Show) -> String? { show == .failed ? toast : nil }
}
