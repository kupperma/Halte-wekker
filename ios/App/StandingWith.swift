import Foundation

/// (0.43.5) The bus standing at the stop with you. From the field log of 1 December: watching from 06:06 to 06:30 UTC
/// next to (likely on) the waiting 305, every look said "moving 0 m/s · no candidates · held by standing": the matcher
/// only looks once you move, and the start holds while you stand. Now, while you stand, the ways on screen that leave
/// soon have their own GPS fetched (OVapi, NS), and one whose fresh fix stays within `near` of you, at its stop and not
/// past its departure, for `holdFor` is "probably the one you're on": the card or the dock asks "Looks like you're on the
/// 305 (leaves 07:34) · Yes / No". Once it leaves and you move with it (its fix still with you), the ride starts by
/// itself with no further looks. Plain values, Foundation only (tested; the same rules on Android,
/// docs/standing-with-vectors.json).
enum StandingWith {
    /// m: you and its fix this close are "together".
    static let near: Double = 40
    /// s together, standing, before it's probably the one.
    static let holdFor: TimeInterval = 45
    /// s: its fix at most this old counts.
    static let fresh: TimeInterval = 90
    /// m: its fix this close to its stop is "at its stop" (the stop not known: counts).
    static let atStop: Double = 80
    /// s after its departure it still counts (a bus a little late leaving).
    static let lateBy: TimeInterval = 120
    /// m: once moving, its fix this close to you still says you're on it.
    static let movingNear: Double = 80
    /// s: how often its GPS is fetched while you stand next to a way that leaves soon.
    static let fetchEvery: TimeInterval = 45
    /// s: a way leaving within this is worth fetching for while you stand.
    static let fetchAhead: TimeInterval = 20 * 60

    /// One of the ways on screen: its first ride.
    struct Ride: Equatable, Sendable {
        let id: String              // its trip id
        let line: String
        let departure: Double       // seconds since 1970
        var stop: GeoPoint? = nil   // where it leaves from
    }

    /// One look: where you are, and its fix (nil: none) and how old that is.
    struct Look: Equatable, Sendable {
        let now: Double
        let you: GeoPoint
        var bus: GeoPoint? = nil
        var busAt: Double? = nil
        var moving: Bool = false    // you move like a bus or train (`WaitStart.movingRule` lets it)
    }

    struct State: Equatable, Sendable {
        var id: String? = nil       // the one you've been with
        var since: Double? = nil    // together since
        var probable: Bool = false  // asked: "Looks like you're on …"
        var declined: Set<String> = []      // you said No to these
    }

    enum Call: Equatable, Sendable {
        case none
        case probably(String)       // ask Yes / No
        case start(String)          // it left with you on it: start now
    }

    /// Fetch its GPS while you stand: something leaves within `fetchAhead`, and the last fetch is `fetchEvery` old.
    static func fetchDue(departures: [Double], now: Double, lastFetch: Double?) -> Bool {
        guard departures.contains(where: { $0 >= now - lateBy && $0 - now <= fetchAhead }) else { return false }
        guard let l = lastFetch else { return true }
        return now - l >= fetchEvery
    }

    static func step(_ s: State, ride r: Ride, look l: Look) -> (state: State, call: Call) {
        var st: State = s
        if st.id != r.id { st = State(id: r.id, since: nil, probable: false, declined: s.declined) }
        if st.declined.contains(r.id) { return (st, .none) }
        let fix: GeoPoint? = (l.bus != nil && l.busAt.map { l.now - $0 <= fresh } == true) ? l.bus : nil
        if l.moving {
            // it left with you: sure when it was probably the one and its fix is still with you
            if st.probable, let f = fix, Geo.metres(f, l.you) <= movingNear { return (st, .start(r.id)) }
            st.since = nil
            return (st, .none)
        }
        guard let f = fix, Geo.metres(f, l.you) <= near, l.now <= r.departure + lateBy else {
            st.since = nil; st.probable = false
            return (st, .none)
        }
        if let stop = r.stop, Geo.metres(f, stop) > atStop {
            st.since = nil; st.probable = false
            return (st, .none)
        }
        let since: Double = st.since ?? l.now
        st.since = since
        if st.probable || l.now - since >= holdFor {
            st.probable = true
            return (st, .probably(r.id))
        }
        return (st, .none)
    }

    /// "Looks like you’re on the 305 (leaves 07:34)".
    static func question(line: String, leaves: String) -> String { "Looks like you’re on the \(line) (leaves \(leaves))" }
}

/// (0.43.5) "Keep looking with the screen off": the watching (and its Live Activity, on iOS) goes on in the background
/// until a ride starts, you tap Stop, the watching ends, or `limit` passes with nothing found (then one quiet notice).
enum BackgroundLook {
    static let limit: TimeInterval = 45 * 60

    enum Outcome: String, Equatable, Sendable {
        case keep           // still looking
        case ride           // a ride started: the same Live Activity becomes the ride's
        case stopped        // you tapped Stop
        case ended          // the watching ended (you're there, the trip went, closed)
        case timedOut       // nothing found in time: one quiet notice
    }

    static func outcome(since: Double, now: Double, riding: Bool, stopTapped: Bool, watching: Bool) -> Outcome {
        if riding { return .ride }
        if stopTapped { return .stopped }
        if !watching { return .ended }
        if now - since >= limit { return .timedOut }
        return .keep
    }

    /// The button shows while it watches with no ride, and it isn't looking in the background already.
    static func offers(watching: Bool, riding: Bool, looking: Bool) -> Bool { watching && !riding && !looking }

    static let buttonTitle = "Keep looking with the screen off"
    static let lookingTitle = "Looking in the background"
    static let timeoutTitle = "Stopped looking: nothing found"
}
