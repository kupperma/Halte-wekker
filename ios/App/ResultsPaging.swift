import Foundation

/// (0.54.20) Later on Plan's results chart: the next page of trips after the last one shown. Field, 8 Dec 2026 08:37,
/// Veghel to Eindhoven: "No later trips loaded" and a grey Later that did nothing. Later trips were asked once per last
/// trip loaded (09:19), and Later could only move as far as the trips already loaded: one answer that failed (or that
/// brought nothing new) and the window was stuck for good. Now each page is asked from the last departure the planner
/// gave (a minute after it; the same question to the minute is shared, the rate limiter decides when), Later stays
/// live and loads the next page when it's at the end (a small spinner while it comes), and only an answer with nothing
/// left in the service day (to 04:00) says "No more trips today" and greys it. Plain values, Foundation only (tested;
/// the same rules on Android, docs/results-paging-vectors.json).
enum ResultsPaging {
    /// The service day ends at 04:00 local (a night bus at 01:30 is still today's).
    static let dayStartHour: Double = 4
    /// How far past the end a drag must pull before it asks for the next page (points).
    static let pullSlack: Double = 24

    /// The next page's question: a minute after the last departure seen.
    static func nextAt(_ cursor: Double) -> Double { cursor + 60 }

    /// Where the next page starts: the later of the last trip loaded and the last departure a page brought (a page
    /// whose trips were all dropped still moves it on, so the same page is never asked twice).
    static func askFrom(loadedUntil: Double?, cursor: Double?) -> Double? {
        guard let l = loadedUntil else { return cursor }
        guard let c = cursor else { return l }
        return max(l, c)
    }

    /// The end of the service day `t` is in: the next 04:00 local after it.
    static func dayEnd(_ t: Double, off: Int) -> Double {
        let local: Double = t + Double(off)
        let midnight: Double = (local / 86400).rounded(.down) * 86400
        var e: Double = midnight + dayStartHour * 3600
        if e <= local { e += 86400 }
        return e - Double(off)
    }

    struct Outcome: Equatable {
        /// The last departure this page brought (the next page is asked after it); unchanged when none or failed.
        let cursor: Double
        /// Only trips that leave before this are kept (today's).
        let keepBefore: Double
        /// The planner has nothing more today: Later says so and greys out.
        let end: Bool
        /// No answer: Later stays live to try again (never by itself, so a planner that's down isn't asked in a loop).
        let failed: Bool
    }

    /// What one page's answer means. `after`: where it was asked from; `departs`: when each of its trips' first ride
    /// leaves (all of them, before any are dropped); `failed`: no answer (`TripLoad.failed`).
    static func outcome(after: Double, departs: [Double], failed: Bool, off: Int) -> Outcome {
        let end: Double = dayEnd(after, off: off)
        if failed { return Outcome(cursor: after, keepBefore: end, end: false, failed: true) }
        let today: [Double] = departs.filter { $0 > after && $0 < end }
        guard let last = today.max() else { return Outcome(cursor: after, keepBefore: end, end: true, failed: false) }
        return Outcome(cursor: last, keepBefore: end, end: false, failed: false)
    }

    /// What Later does now.
    enum Later: String, Equatable {
        case move       // more trips loaded: half an hour on
        case load       // at the last one loaded: ask for the next page
        case loading    // the next page is on its way (a tap waits for it)
        case retry      // the last page didn't come: ask again
        case end        // nothing more today
    }

    static func later(start: Double, hi: Double, loading: Bool, end: Bool, failed: Bool) -> Later {
        if start < hi { return .move }
        if loading { return .loading }
        if end { return .end }
        return failed ? .retry : .load
    }

    /// Later is never a dead button, apart from when there's nothing more today.
    static func laterOn(_ l: Later) -> Bool { l != .end }

    /// The line under the chart.
    static func hint(_ l: Later) -> String {
        switch l {
        case .move: return "\u{2190} drag left for later"
        case .load: return "Tap Later for the next trips"
        case .loading: return "Loading later trips\u{2026}"
        case .retry: return "Couldn\u{2019}t load later trips \u{00B7} tap Later"
        case .end: return "No more trips today"
        }
    }

    /// What a tap on Later (or a pull past the end) does.
    enum Action: String, Equatable { case step, ask, wait, none }

    static func tap(_ l: Later) -> Action {
        switch l {
        case .move: return .step
        case .load, .retry: return .ask
        case .loading: return .wait
        case .end: return .none
        }
    }

    /// A drag pulled the chart past its end (later): `offset` how far it's scrolled, `maxOffset` as far as it goes.
    static func pulledPast(offset: Double, maxOffset: Double) -> Bool { offset > maxOffset + pullSlack }

    /// A tap that waited for the page: once it's in and the window can move, it moves half an hour.
    static func stepAfterLoad(start: Double, hi: Double, pending: Bool) -> Bool { pending && start < hi }
}
