import Foundation

/// (0.43.5) The trip dock: "go into the different menu but then it comes into the bottom of the screen till you start
/// moving in the bus and you go into the sleep screen". A trip you pick (in Plan, from a train's time, a stop's times,
/// a friend's card) docks in one bar at the bottom, over the home and Friends, like a music app's mini player. It is
/// Fastest trip made small: the same watching (`WaitStart`, `BoardStart`, `MovingWith`) runs behind it, and once you're
/// on board the ride screen takes over by itself with the alarm on, as before. Plain values, Foundation only (tested;
/// the same rules on Android, docs/trip-dock-vectors.json).
enum TripDock {
    enum State: String, Equatable, Sendable {
        case empty          // nothing docked
        case picked         // docked, a while to go before you leave
        case watching       // close to leaving: it looks for you getting on
        case boarding       // it sees you on a bus or train that may be yours (checking)
        case riding         // the trip started: the ride screen has it
        case ended          // you're there, or it stopped watching
        case gone           // the docked departure left without you: the dock offers the next one
    }

    struct Input: Equatable, Sendable {
        var docked: Bool
        /// When you leave (to walk to the stop) and when the first ride leaves, seconds since 1970.
        var leave: Double?
        var departure: Double?
        var now: Double
        var seen: Bool = false          // looks like you're on one (`GoStore.seen` or `onBoard`)
        var riding: Bool = false        // a trip is running
        var ended: Bool = false         // arrived, or the watching stopped
    }

    /// From this close to leaving the dock says it's watching (the GPS's own rules, `GPSPolicy`, are unchanged).
    static let watchWindow: Double = 15 * 60
    /// A departure this long past is gone (a late look at a bus just leaving isn't a miss).
    static let goneAfter: Double = 60

    static func state(_ i: Input) -> State {
        if i.riding { return .riding }
        guard i.docked else { return .empty }
        if i.ended { return .ended }
        if i.seen { return .boarding }
        if let d = i.departure, i.now > d + goneAfter { return .gone }
        let leave: Double? = i.leave ?? i.departure
        if let l = leave, l - i.now <= watchWindow { return .watching }
        return .picked
    }

    /// A planned trip can be docked now (a train's time, Be there by): it leaves within the three hours Fastest trip
    /// watches for (`GoStore.maxHours`) and hasn't left. Later ones keep their reminder and "Wake me on this trip".
    static func canDock(departure: Double, now: Double, maxHours: Double = 3) -> Bool {
        departure > now - goneAfter && departure - now <= maxHours * 3600
    }

    /// The ride screen opens by itself on this change (the dock becomes the ride).
    static func opensRide(from a: State, to b: State) -> Bool { b == .riding && a != .riding && a != .empty }

    /// "Leave now", "Leave in 4 min", "Leave at 08:15" (an hour or more away).
    static func leaveWords(leave: Double, now: Double, time: String) -> String {
        let s: Double = leave - now
        if s <= 30 { return "Leave now" }
        let m: Int = Int((s / 60).rounded(.up))
        if m >= 60 { return "Leave at \(time)" }
        return "Leave in \(m) min"
    }

    /// The dock's second line for its state. `line`: the first ride's line ("305", "IC"); `next`: the next departure
    /// of the same way ("07:49") once the docked one is gone.
    static func status(_ s: State, leave: String, line: String, departed: String, next: String?) -> String {
        switch s {
        case .empty: return ""
        case .picked: return leave
        case .watching: return "\(leave) · watching for the \(line)"
        case .boarding: return "On the \(line)? Checking…"
        case .riding: return "On your way"
        case .ended: return "Stopped watching"
        case .gone:
            if let n = next { return "Your \(departed) has left · next \(n)" }
            return "Your \(departed) has left"
        }
    }
}
