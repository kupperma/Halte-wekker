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
        // (0.45.0) what you see, from signals the app already has (nothing here decides GPS or the alarm)
        case leaveSoon      // two minutes or less to leaving: the dock fills green, "Leave now"
        case atStop         // you're at its stop already: "At Bolkenplein · the 306 in 3 min"
        case change         // on a ride, at a change: "Change at Eindhoven" (tap: the change screen)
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
        var atStop: Bool = false        // (0.45.0) at the first stop already (`TripDock.atStop`)
        var change: Bool = false        // (0.45.0) the ride is at a change (its phase `.transfer`)
        /// (0.54.24) Past its time with no live time, and you're at its stop: it may be late (`DueLeft.mayBeLate`).
        /// Not gone meanwhile: at the stop, "Bus 5 due · may be late".
        var late: Bool = false
    }

    /// From this close to leaving the dock says it's watching (the GPS's own rules, `GPSPolicy`, are unchanged).
    static let watchWindow: Double = 15 * 60
    /// A departure this long past is gone (a late look at a bus just leaving isn't a miss).
    static let goneAfter: Double = 60
    /// (0.45.0) From this close to leaving it says "Leave now" in a filled dock (while the departure is still to come).
    static let leaveSoonWindow: Double = 2 * 60
    /// (0.45.0) This close to the first stop with no walk left, you're at it (as Fastest trip's "You're at the stop").
    static let atStopMetres: Double = 120

    static func state(_ i: Input) -> State {
        if i.change { return .change }
        if i.riding { return .riding }
        guard i.docked else { return .empty }
        if i.ended { return .ended }
        if i.seen { return .boarding }
        if i.late { return .atStop }
        if let d = i.departure, i.now > d + goneAfter { return .gone }
        if i.atStop { return .atStop }
        let leave: Double? = i.leave ?? i.departure
        guard let l = leave, l - i.now <= watchWindow else { return .picked }
        let toCome: Bool = (i.departure ?? .infinity) > i.now
        if l - i.now <= leaveSoonWindow && toCome { return .leaveSoon }
        return .watching
    }

    /// (0.45.0) At the first stop: no walk left to it and this close (`atStopMetres`); nil metres (no fix): not known.
    static func atStop(walkBefore: Int, metres: Double?) -> Bool {
        guard let m = metres else { return false }
        return walkBefore == 0 && m < atStopMetres
    }

    /// (0.45.0) When the docked one leaves, for "the 306 in 3 min": "now", "in 3 min", "at 08:15" (an hour or more).
    static func dueWords(departure: Double, now: Double, time: String) -> String {
        let s: Double = departure - now
        if s <= 30 { return "now" }
        let m: Int = Int((s / 60).rounded(.up))
        if m >= 60 { return "at \(time)" }
        return "in \(m) min"
    }

    /// (0.45.0) The dock at a change, its second line: "IC 08:19 · platform 3 · 4 min walk".
    static func changeWords(line: String, time: String, platform: String?, walk: Int) -> String {
        var parts: [String] = ["\(line) \(time)"]
        if let p = platform, !p.isEmpty { parts.append("platform \(p)") }
        if walk > 0 { parts.append("\(walk) min walk") }
        return parts.joined(separator: " · ")
    }

    /// (0.45.0) The dock's look: filled green to leave now, plain otherwise.
    static func filled(_ s: State) -> Bool { s == .leaveSoon }

    /// A planned trip can be docked now (a train's time, Be there by): it leaves within the three hours Fastest trip
    /// watches for (`GoStore.maxHours`) and hasn't left. Later ones keep their reminder and "Wake me on this trip".
    static func canDock(departure: Double, now: Double, maxHours: Double = 3) -> Bool {
        departure > now - goneAfter && departure - now <= maxHours * 3600
    }

    /// The ride screen opens by itself on this change (the dock becomes the ride). (0.45.0) Not from a change: that is
    /// the same ride going on.
    static func opensRide(from a: State, to b: State) -> Bool { b == .riding && a != .riding && a != .empty && a != .change }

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
    /// (0.45.0) `walk`: "5 min walk to Bolkenplein"; `stop`, `due`: at the stop ("Bolkenplein", "in 3 min");
    /// `there`: arrived at this place.
    static func status(_ s: State, leave: String, line: String, departed: String, next: String?,
                       walk: String? = nil, stop: String? = nil, due: String? = nil, there: String? = nil) -> String {
        switch s {
        case .empty: return ""
        case .picked: return leave
        case .watching: return "\(leave) · watching for the \(line)"
        case .leaveSoon:
            if let w = walk, !w.isEmpty { return "\(leave) · \(w)" }
            return "\(leave) · watching for the \(line)"
        case .atStop:
            let d: String = due.map { " \($0)" } ?? ""
            return "At \(stop ?? "the stop") · the \(line)\(d)"
        case .boarding: return "On the \(line)? Checking…"
        case .riding: return "On your way"
        case .change: return "Change at \(stop ?? "your stop")"
        case .ended:
            if let t = there, !t.isEmpty { return "You’re at \(t)" }
            return "Stopped watching"
        case .gone:
            if let n = next { return "Your \(departed) has left · next \(n)" }
            return "Your \(departed) has left"
        }
    }
}
