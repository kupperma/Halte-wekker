import Foundation

/// (0.54.16) Why the bus or train you wait for has no live position, in a few words on its stop's pin (it said only
/// "No live position"). From what the app knows: whether the trip can be in a positions feed at all, whether that feed
/// answers, and whether its run has begun. Plain values, tested in `LiveReasonTests` against
/// docs/live-reason-vectors.json (Android: `live/LiveReason.kt`, `LiveReasonTest`). Foundation only.
enum LiveReason: String, CaseIterable, Equatable, Sendable {
    case off            // Settings › real positions off, or Low Power Mode: nothing fetched
    case notGPS         // a trip no feed carries (not OpenOV's, no NS train number)
    case feedDown       // the feed fails, or what it gives is old
    case notStarted     // its run hasn't begun, and the feed has no vehicle for it
    case startsHere     // (0.54.22) its run begins at your stop and hasn't yet: nothing to be live about
    case noGPS          // its run has begun, and the feed has no vehicle for it

    /// s: a failing feed counts as down once its last good answer is this old (it's asked every 30 s)…
    static let downAfter: TimeInterval = 90
    /// …and a feed whose own time is this old is stale.
    static let staleAfter: TimeInterval = 300

    struct Input: Equatable, Sendable {
        var on: Bool                    // positions are fetched (the switch on, not Low Power Mode)
        var inFeed: Bool                // the trip can be in a feed (OpenOV's trip id, or a Dutch train's number)
        var failures: Int               // failed fetches in a row
        var lastOKAge: TimeInterval?    // s since its last good answer (nil: none yet)
        var feedAge: TimeInterval?      // s since the feed's own time (nil: not known)
        var firstDeparture: Date?       // when it leaves its first stop (live, else as planned)
        var now: Date
        /// (0.54.22) Its first stop is your stop (the IC of 10:43 at Eindhoven, which starts there: NS has no position
        /// for a train before it runs under its own number).
        var startsAtYourStop: Bool = false
        /// (travel S8b, live-15) A fetch of its feed came back (good or not) since the app came back to the front.
        /// Before it, what the app holds is from before the gap (its last good answer and the feed's time look half an
        /// hour old), so the feed is not judged: never "Live feed down" on pre-resume data.
        var askedSinceResume: Bool = true
    }

    /// The reason to show (only asked while it isn't drawn by its own GPS).
    static func pick(_ x: Input) -> LiveReason {
        if !x.on { return .off }
        if !x.inFeed { return .notGPS }
        let failing: Bool = x.askedSinceResume && x.failures > 0 && (x.lastOKAge.map { $0 > downAfter } ?? true)
        let stale: Bool = x.askedSinceResume && (x.feedAge.map { $0 > staleAfter } ?? false)
        if failing || stale { return .feedDown }
        if let d = x.firstDeparture, d > x.now { return x.startsAtYourStop ? .startsHere : .notStarted }
        return .noGPS
    }

    /// The pin's words.
    func text(train: Bool) -> String {
        switch self {
        case .off: return "Live positions off"
        case .notGPS: return train ? "Not a GPS train" : "Not a GPS bus"
        case .feedDown: return "Live feed down"
        case .notStarted: return "Not on the road yet · live once it leaves"
        case .startsHere: return "Starts here · live once it leaves"
        case .noGPS: return train ? "No GPS from this train" : "No GPS from this bus"
        }
    }

    /// For the log: "not started".
    var logText: String {
        switch self {
        case .off: return "positions off"
        case .notGPS: return "not a gps vehicle"
        case .feedDown: return "feed down"
        case .notStarted: return "not started"
        case .startsHere: return "starts here"
        case .noGPS: return "no gps"
        }
    }
}
