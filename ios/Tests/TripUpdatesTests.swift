import XCTest

/// (travel S8b, live-2) OVapi's trip updates carry a delay forward: a stop without a StopTimeUpdate of its own takes the
/// delay of the nearest update before it on the trip (GTFS-Realtime), as `TripUpdates.departure` reads them for the
/// dock and `TripUpdates.carriedArrival` for the travel core (`TC.Feed.propagate`). `TripUpdates.arrival` (the alarm's,
/// rule A0) still reads only the stop's own update. Synthetic trip: stops s1..s6, updates only at s3.
final class TripUpdatesTests: XCTestCase {
    private let order: [String] = ["s1", "s2", "s3", "s4", "s5", "s6"]
    private let t0: Double = 1_800_000_000

    private func trip(_ stops: [TripUpdates.Stop], cancelled: Bool = false) -> TripUpdates.Trip {
        TripUpdates.Trip(stops: stops, cancelled: cancelled)
    }

    private func stop(_ seq: Int, _ id: String, delay: Int?, time: Double? = nil, skipped: Bool = false) -> TripUpdates.Stop {
        let e = TripUpdates.Event(delay: delay, time: time)
        return TripUpdates.Stop(seq: seq, stopId: id, arrival: e, departure: e, skipped: skipped)
    }

    /// Updates at seq 3 (+4 min) and none later: seq 5 is +4 min; a stop before seq 3 gets nothing (a delay never
    /// carries back); the stop's own update still wins; without the trip's stop order nothing is carried (as before).
    func test_propagatesDelay() {
        let t = trip([stop(3, "s3", delay: 240, time: t0 + 540)])
        let s5: Double = t0 + 900
        XCTAssertEqual(TripUpdates.departure(t, stopKey: "s5", scheduled: s5, order: order), s5 + 240)
        XCTAssertEqual(TripUpdates.carriedArrival(t, stopKey: "s5", scheduled: s5, order: order), s5 + 240)
        XCTAssertNil(TripUpdates.departure(t, stopKey: "s2", scheduled: t0 + 120, order: order))
        XCTAssertEqual(TripUpdates.departure(t, stopKey: "s3", scheduled: t0 + 300, order: order), t0 + 540)
        XCTAssertNil(TripUpdates.departure(t, stopKey: "s5", scheduled: s5))
        XCTAssertNil(TripUpdates.departure(t, stopKey: "s5", scheduled: s5, order: ["s1", "s2"]), "the stop is not on that order")
        // the alarm's reading (A0) is the stop's own update only
        XCTAssertNil(TripUpdates.arrival(t, stopKey: "s5", scheduled: s5))
    }

    /// The nearest update before the stop counts (seq 4's, not seq 1's), a skipped stop before it is passed over, a
    /// skipped asked stop and a cancelled trip give nothing.
    func test_nearestEarlierUpdate() {
        let t = trip([stop(1, "s1", delay: 60), stop(2, "s2", delay: 120), stop(4, "s4", delay: 300, skipped: true)])
        let s6: Double = t0 + 1200
        XCTAssertEqual(TripUpdates.departure(t, stopKey: "s6", scheduled: s6, order: order), s6 + 120)
        let u = trip([stop(1, "s1", delay: 60), stop(4, "s4", delay: 300)])
        XCTAssertEqual(TripUpdates.departure(u, stopKey: "s6", scheduled: s6, order: order), s6 + 300)
        XCTAssertEqual(TripUpdates.departure(u, stopKey: "s3", scheduled: t0 + 300, order: order), t0 + 360)
        let skipped = trip([stop(1, "s1", delay: 60), stop(5, "s5", delay: 0, skipped: true)])
        XCTAssertNil(TripUpdates.departure(skipped, stopKey: "s5", scheduled: t0 + 900, order: order))
        XCTAssertNil(TripUpdates.departure(trip([stop(1, "s1", delay: 60)], cancelled: true), stopKey: "s3", scheduled: t0, order: order))
    }

    /// The departure's delay carries forward before the arrival's (GTFS-Realtime), and an update with a time but no
    /// delay carries nothing (its own timetable time is not in the feed).
    func test_carriesTheDepartureDelay() {
        let s = TripUpdates.Stop(seq: 2, stopId: "s2", arrival: TripUpdates.Event(delay: 60, time: nil),
                                 departure: TripUpdates.Event(delay: 180, time: nil))
        XCTAssertEqual(TripUpdates.departure(trip([s]), stopKey: "s4", scheduled: t0, order: order), t0 + 180)
        let timeOnly = TripUpdates.Stop(seq: 2, stopId: "s2", departure: TripUpdates.Event(delay: nil, time: t0))
        XCTAssertNil(TripUpdates.departure(trip([timeOnly]), stopKey: "s4", scheduled: t0, order: order))
    }
}
