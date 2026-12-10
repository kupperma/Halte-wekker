import Foundation

/// (travel S1a, SPEC 4.4; dock-6, dock-7, dock-8) What Fastest trip tells the travel core's watch rule on every look:
/// the ride the watch is about, its expected departure, `DockHold`'s verdict and hold for you, how far you went and what
/// else is wanted. The ride is the one docked NOW: the dock's own trip (`GoStore.dockedTrip`, which follows a switch
/// while the docked one has not left, Take next and choose; Watch again and another destination clear it), as the
/// answer on screen has it when it is that one, else as it was last seen, else only by its departure; with nothing
/// docked, the one watched (`best`). Once the docked one has left while you are at the stop, the next one Fastest trip
/// watches (`watched`): the dock stays on the one that left ("has left · Take"), the watch goes on with the next.
/// It replaces `watchedFirst`, the departure watched first, which never moved: watching stopped 20 minutes after it
/// while the late or the next bus you were waiting for still came. Plain values, Foundation only (tested: GoWatchTests).
enum GoWatch {
    /// A first ride as Fastest trip has it, in plain values.
    struct Ride: Equatable, Sendable {
        var tripId: String
        /// Its line as the log writes it ("305", "IC").
        var line: String
        /// Its timetable departure, seconds since 1970.
        var scheduled: Double
        /// Its live departure: Transitous's, else OVapi's trip updates (`GoStore.fedTrip` puts that one in the ride).
        var live: Double?
        var cancelled: Bool = false
        /// Its first stop, to tell how far you are from it.
        var lat: Double?
        var lon: Double?
    }

    /// The dock's own trip and departure (`GoStore.dockedTrip`, `dockedDeparture`).
    struct Docked: Equatable, Sendable {
        var trip: String?
        var departure: Double?

        static let none = Docked(trip: nil, departure: nil)
    }

    /// The ride the watch is about. Docked: as `best` has it when it is that one, else as the watch last saw it
    /// (`seen`), else by the dock's departure only. Nothing docked: `best`.
    static func current(docked: Docked, best: Ride?, seen: Ride?) -> Ride? {
        guard let id = docked.trip else { return best }
        if let b = best, b.tripId == id { return b }
        if let s = seen, s.tripId == id { return s }
        guard let d = docked.departure else { return nil }
        return Ride(tripId: id, line: "?", scheduled: d, live: nil)
    }

    /// The ride the watch is about: the one docked now (`current`), until it has left (`DockHold`'s verdict for you)
    /// while you are at the stop, `DueLeft.nearMetres` from its stop or from the next one's: then the one Fastest trip
    /// watches now (`best`), as Android's watch takes the first of its ways that has not left (all left: the last).
    /// The dock keeps the one that left (night fix: "has left · Take"; S6a), so the watch judged that one and stopped
    /// 20 minutes after it while you waited at the stop for the next run, which then started nothing (dock-6). Away
    /// from both stops it stays on the docked one, so a watching left behind still stops 20 minutes after it, as on
    /// main: every look brings a new answer, so there is always a next run to come (Android's ways are a fixed few).
    /// `metres`: from you to a ride's first stop (nil: not known); `accuracy`: the fix's own error radius in metres
    /// (a rough fix by the stop still counts as at it, up to `DueLeft.nearMetres` more: one bad fix must not end the
    /// watching); `speed` in m/s.
    static func watched(docked: Docked, best: Ride?, seen: Ride?, metres: (Ride) -> Double?, accuracy: Double,
                        speed: Double, now: Double) -> Ride? {
        let cur: Ride? = current(docked: docked, best: best, seen: seen)
        guard let c = cur, let b = best, b.tripId != c.tripId else { return cur }
        let left: Bool = DockHold.verdict(hold(c, metres: metres(c), speed: speed, now: now)) == .left
        guard left else { return c }
        let slack: Double = accuracy.isFinite ? min(max(0, accuracy), DueLeft.nearMetres) : 0
        let near: [Double?] = [metres(c), metres(b)]
        let atStop: Bool = near.contains { m in (m ?? .infinity) - slack <= DueLeft.nearMetres }
        return atStop ? b : c
    }

    /// The look for the core: `ride` (from `watched`), `metres` from you to its stop, your speed now (m/s), the
    /// watching's own state. With no ride there is no anchor, so nothing can stop.
    static func input(ride: Ride?, metres: Double?, speed: Double, now: Double, tz: Int, watching: Bool, idle: Bool,
                      movedMax: Double, deadline: Double?) -> TC.WatchIn {
        guard let r = ride else {
            return TC.WatchIn(t: now, tz: tz, watching: watching, idle: idle, dockedKey: nil, line: "", anchor: nil,
                              verdict: .toCome, hold: .none, movedMax: movedMax, deadline: deadline)
        }
        let i: DockHold.Input = hold(r, metres: metres, speed: speed, now: now)
        return TC.WatchIn(t: now, tz: tz, watching: watching, idle: idle, dockedKey: key(r), line: line(r),
                          anchor: TC.Watch.anchor(scheduled: r.scheduled, live: r.live),
                          verdict: DockHold.verdict(i), hold: DockHold.hold(i), movedMax: movedMax, deadline: deadline)
    }

    /// `tripId|scheduledDeparture` (whole seconds).
    static func key(_ r: Ride) -> String {
        r.tripId + "|" + String(TC.Num.whole(r.scheduled))
    }

    /// "305·0001": the line and the trip id's last four, as the field log writes a ride.
    static func line(_ r: Ride) -> String {
        r.line + "·" + String(r.tripId.suffix(4))
    }

    /// `DockHold`'s input, as `GoStore.holdInput` builds it.
    static func hold(_ r: Ride, metres: Double?, speed: Double, now: Double) -> DockHold.Input {
        var i = DockHold.Input(scheduled: r.scheduled, now: now)
        i.live = r.live
        i.cancelled = r.cancelled
        i.metres = metres
        i.speed = max(0, speed)
        return i
    }
}
