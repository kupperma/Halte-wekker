import XCTest

/// (travel S8b, live-2) OVapi's trip updates carry a delay forward: a stop without a StopTimeUpdate of its own takes the
/// delay of the nearest earlier update on the trip (GTFS-Realtime), as `TripUpdates.predicted` reads them for the dock
/// (`TC.Feed.propagate`; the asked stop's sequence is not known, so "earlier" is by each update's own timetable time,
/// strictly before). `TripUpdates.departure` (docs/due-left-vectors.json) and `TripUpdates.arrival` (the alarm's, rule
/// A0) still read only the stop's own update. Synthetic trip: stops 2 minutes apart from t0, updates only at s3.
final class TripUpdatesTests: XCTestCase {
    private let t0: Double = 1_800_000_000

    private func trip(_ stops: [TripUpdates.Stop], cancelled: Bool = false) -> TripUpdates.Trip {
        TripUpdates.Trip(stops: stops, cancelled: cancelled)
    }

    /// Stop `n` (s1 at t0, then every 2 minutes) with an update of `delay` s (time = its timetable time + delay).
    private func stop(_ n: Int, delay: Int, skipped: Bool = false) -> TripUpdates.Stop {
        let e = TripUpdates.Event(delay: delay, time: sched(n) + Double(delay))
        return TripUpdates.Stop(seq: n, stopId: "s\(n)", arrival: e, departure: e, skipped: skipped)
    }

    private func sched(_ n: Int) -> Double { t0 + Double(n - 1) * 120 }

    /// Updates at s3 (+4 min) and none later: s5 is +4 min ("earlier"); a stop before s3 gets nothing (a delay never
    /// carries back); the stop's own update still wins; the dock's own-only reading (main's) and the alarm's give nothing
    /// at s5.
    func test_propagatesDelay() {
        let t = trip([stop(3, delay: 240)])
        let p5 = TripUpdates.predicted(t, stopKey: "s5", scheduled: sched(5))
        XCTAssertEqual(p5?.at, sched(5) + 240)
        XCTAssertEqual(p5?.how, "earlier")
        XCTAssertNil(TripUpdates.predicted(t, stopKey: "s2", scheduled: sched(2))?.at)
        XCTAssertEqual(TripUpdates.predicted(t, stopKey: "s2", scheduled: sched(2))?.how, "none")
        let own = TripUpdates.predicted(t, stopKey: "s3", scheduled: sched(3))
        XCTAssertEqual(own?.at, sched(3) + 240)
        XCTAssertEqual(own?.how, "own")
        XCTAssertNil(TripUpdates.departure(t, stopKey: "s5", scheduled: sched(5)), "main's own-only rule")
        XCTAssertEqual(TripUpdates.departure(t, stopKey: "s3", scheduled: sched(3)), sched(3) + 240)
        XCTAssertNil(TripUpdates.arrival(t, stopKey: "s5", scheduled: sched(5)), "the alarm's reading (A0)")
        XCTAssertNil(TripUpdates.predicted(nil, stopKey: "s5", scheduled: sched(5)))
    }

    /// (S8b review) Lateness only from an earlier stop: a bus 1 min early there waits at the later stops, so the
    /// dock's departure stays the stop's timetable time (never shown a minute early); its own stop's early time stands.
    func test_earlyDelayNotLent() {
        let t = trip([stop(3, delay: -60)])
        let p5 = TripUpdates.predicted(t, stopKey: "s5", scheduled: sched(5))
        XCTAssertEqual(p5?.at, sched(5))
        XCTAssertEqual(p5?.how, "earlier")
        XCTAssertEqual(TripUpdates.predicted(t, stopKey: "s3", scheduled: sched(3))?.at, sched(3) - 60, "its own stop: own time")
    }

    /// The nearest earlier update counts (s4's, not s1's), a skipped stop is passed over, a skipped asked stop and a
    /// cancelled trip give nothing, and an update at the same timetable time is another stop, not an earlier one.
    func test_nearestEarlierUpdate() {
        let t = trip([stop(1, delay: 60), stop(2, delay: 120), stop(4, delay: 300, skipped: true)])
        XCTAssertEqual(TripUpdates.predicted(t, stopKey: "s6", scheduled: sched(6))?.at, sched(6) + 120)
        let u = trip([stop(1, delay: 60), stop(4, delay: 300)])
        XCTAssertEqual(TripUpdates.predicted(u, stopKey: "s6", scheduled: sched(6))?.at, sched(6) + 300)
        XCTAssertEqual(TripUpdates.predicted(u, stopKey: "s3", scheduled: sched(3))?.at, sched(3) + 60)
        let skipped = trip([stop(1, delay: 60), stop(5, delay: 0, skipped: true)])
        XCTAssertNil(TripUpdates.predicted(skipped, stopKey: "s5", scheduled: sched(5))?.at)
        XCTAssertNil(TripUpdates.predicted(trip([stop(1, delay: 60)], cancelled: true), stopKey: "s3", scheduled: sched(3))?.at)
        XCTAssertNil(TripUpdates.predicted(trip([stop(3, delay: 60)]), stopKey: "x", scheduled: sched(3))?.at,
                     "the same timetable time: another stop")
    }

    /// The departure's delay carries forward before the arrival's, and an update without both a time and a delay has
    /// no timetable time of its own, so it lends nothing.
    func test_carriesTheDepartureDelay() {
        let s = TripUpdates.Stop(seq: 2, stopId: "s2", arrival: TripUpdates.Event(delay: 60, time: sched(2) + 60),
                                 departure: TripUpdates.Event(delay: 180, time: sched(2) + 180))
        XCTAssertEqual(TripUpdates.predicted(trip([s]), stopKey: "s4", scheduled: sched(4))?.at, sched(4) + 180)
        let delayOnly = TripUpdates.Stop(seq: 2, stopId: "s2", departure: TripUpdates.Event(delay: 120, time: nil))
        XCTAssertNil(TripUpdates.predicted(trip([delayOnly]), stopKey: "s4", scheduled: sched(4))?.at)
    }
}
