import XCTest

/// (travel S4, SPEC 3.6 "Stops, bar dots, Next:", "Relay page stop list") The ride screen's stops, bar dots and long run
/// come from the frame's rows (`TC.Project.rideRows`), never from the clock; the live link's `next` is the frame's first
/// row not passed. Host-side projections of the shared rows (the rows themselves: tc-along-vectors.json).
final class TravelRowsTests: XCTestCase {
    private func row(_ i: Int, _ name: String, _ state: TC.RideFrame.Stop.State, at: Int?, m: Int?) -> TC.RideFrame.Stop {
        TC.RideFrame.Stop(index: i, name: name, key: "c:" + name, lat: 51.5, lon: 5.0, state: state, at: at, m: m)
    }

    private func frame(_ rows: [TC.RideFrame.Stop], calls: TC.RideFrame.Calls = .yes, arrivalAt: Int? = nil) -> TC.Frame {
        let to = TC.RideFrame.To(name: "Stop E", short: "Stop E", spoken: "Stop E", key: "s:E", calls: calls,
                                 index: calls == .yes ? rows.last?.index : nil, planned: "Stop E", offPlan: false)
        let v = TC.RideFrame.Vehicle(key: "T1", line: "300", kind: .bus, headsign: "", title: "bus 300", how: "gps", source: nil)
        var arrival: TC.TimeView?
        if let a = arrivalAt {
            arrival = TC.TimeView(at: a, scheduled: a, source: .timetable, feed: nil, asOf: nil, ageS: nil, live: false,
                                  stale: false, delayMin: 0, label: "")
        }
        var f = TC.Frame()
        f.ride = TC.RideFrame(key: "0|T1|s:E", legNo: 1, legCount: 1, phase: .riding, vehicle: v, known: true, planned: true,
                              to: to, boardIndex: rows.first?.index, arrival: arrival, metres: nil, distanceText: nil,
                              progress: nil, nextStop: nil, lockTitle: "", dockTitle: "", kicker: nil, words: nil,
                              showChange: false, tz: 3600, stops: rows)
        return f
    }

    /// A late bus with no live times: the rows the vehicle hasn't passed stay, whatever the clock says (ride-2); the
    /// dots go by road metres between the first and the last row, past the bar's progress.
    func test_aheadByStateNotClock() throws {
        let t0 = 1_800_000_000
        let rows = [row(2, "Stop A", .passed, at: t0, m: 1000), row(3, "Stop B", .passed, at: t0 + 120, m: 2000),
                    row(4, "Stop C", .next, at: t0 + 240, m: 3000), row(5, "Stop D", .ahead, at: t0 + 360, m: 4000),
                    row(6, "Stop E", .yours, at: t0 + 600, m: 5000)]
        let now = Double(t0 + 900)                       // every row time is past: the bus is late
        let v = try XCTUnwrap(TC.Project.rideRows(frame(rows, arrivalAt: t0 + 600), progress: 0.4, now: now))
        XCTAssertEqual(v.ahead.map(\.name), ["Stop C", "Stop D"])
        XCTAssertEqual(v.last?.name, "Stop E")
        XCTAssertEqual(v.dots, [0.5, 0.75])
        let none = try XCTUnwrap(TC.Project.rideRows(frame(rows, arrivalAt: t0 + 600), progress: 0.6, now: now))
        XCTAssertEqual(none.dots, [0.75])
    }

    /// Without metres the dots go by row time between the first row and the arrival.
    func test_dotsByTime() throws {
        let t0 = 1_800_000_000
        let rows = [row(0, "Stop A", .passed, at: t0, m: nil), row(1, "Stop B", .next, at: t0 + 300, m: nil),
                    row(2, "Stop E", .yours, at: t0 + 1200, m: nil)]
        let v = try XCTUnwrap(TC.Project.rideRows(frame(rows, arrivalAt: t0 + 1200), progress: 0, now: Double(t0)))
        XCTAssertEqual(v.dots, [0.25])
    }

    /// The first run of 10 min or more with no stop: from the vehicle's spot, over the rows to come, to the end.
    func test_run() throws {
        let t0 = 1_800_000_000
        let rows = [row(0, "Stop A", .passed, at: t0, m: nil), row(1, "Stop B", .next, at: t0 + 300, m: nil),
                    row(2, "Stop C", .ahead, at: t0 + 1200, m: nil), row(3, "Stop E", .yours, at: t0 + 1500, m: nil)]
        let v = try XCTUnwrap(TC.Project.rideRows(frame(rows, arrivalAt: t0 + 1500), progress: nil, now: Double(t0 + 60)))
        XCTAssertEqual(v.gap, TC.Project.Run(from: "Stop B", to: "Stop C", minutes: 15))
        // from where it is: no row to come before a long run to the end
        let late = [row(0, "Stop A", .passed, at: t0, m: nil), row(1, "Stop E", .yours, at: t0 + 1500, m: nil)]
        let w = try XCTUnwrap(TC.Project.rideRows(frame(late, arrivalAt: t0 + 1500), progress: nil, now: Double(t0 + 60)))
        XCTAssertEqual(w.gap, TC.Project.Run(from: nil, to: nil, minutes: 24))
    }

    /// (S4 review) Where you got on is among the stops still to come only while it is `next`, so the list starts where
    /// "Next:" (`Along.next`) says, as Android's `TravelScreens.ahead`; once passed it is gone. The bar's dots and its
    /// long run never count it (Android's `afterBoard`): before, it made a dot at the bar's start.
    func test_boardRowOnlyWhileNext() throws {
        let t0 = 1_800_000_000
        let rows = [row(2, "Stop A", .next, at: t0 + 60, m: 1000), row(3, "Stop B", .ahead, at: t0 + 240, m: 2000),
                    row(4, "Stop E", .yours, at: t0 + 600, m: 5000)]
        let v = try XCTUnwrap(TC.Project.rideRows(frame(rows, arrivalAt: t0 + 600), progress: 0, now: Double(t0)))
        XCTAssertEqual(v.ahead.map(\.name), ["Stop A", "Stop B"])
        XCTAssertEqual(v.ahead.first?.name, TC.Along.next(of: rows)?.name)
        XCTAssertEqual(v.dots, [0.25])
        XCTAssertEqual(v.last?.name, "Stop E")
        // once passed it is gone
        var on = rows
        on[0].state = .passed
        on[1].state = .next
        let p = try XCTUnwrap(TC.Project.rideRows(frame(on, arrivalAt: t0 + 600), progress: 0, now: Double(t0)))
        XCTAssertEqual(p.ahead.map(\.name), ["Stop B"])
        XCTAssertEqual(p.dots, [0.25])
        // only where you got on and your stop: no dot, and the long run is from where you got on
        let two = [row(2, "Stop A", .next, at: t0 + 60, m: 1000), row(4, "Stop E", .yours, at: t0 + 900, m: 5000)]
        let w = try XCTUnwrap(TC.Project.rideRows(frame(two, arrivalAt: t0 + 900), progress: 0, now: Double(t0)))
        XCTAssertEqual(w.ahead.map(\.name), ["Stop A"])
        XCTAssertEqual(w.dots, [])
        XCTAssertEqual(w.gap, TC.Project.Run(from: nil, to: nil, minutes: 14))
    }

    /// (S4 review) A run's minutes by the core's one rounding (`TC.Num.round`, floor(x + 0.5); SPEC 2.3), as Android's
    /// `longRun` (`floor(x + 0.5)`): 10.5 min is 11, 10 min 29 s is 10.
    func test_runMinutesByTheOneRounding() throws {
        let t0 = 1_800_000_000
        let half = [row(0, "Stop A", .passed, at: t0, m: nil), row(1, "Stop E", .yours, at: t0 + 630, m: nil)]
        let v = try XCTUnwrap(TC.Project.rideRows(frame(half, arrivalAt: t0 + 630), progress: nil, now: Double(t0)))
        XCTAssertEqual(v.gap, TC.Project.Run(from: nil, to: nil, minutes: 11))
        let less = [row(0, "Stop A", .passed, at: t0, m: nil), row(1, "Stop E", .yours, at: t0 + 629, m: nil)]
        let w = try XCTUnwrap(TC.Project.rideRows(frame(less, arrivalAt: t0 + 629), progress: nil, now: Double(t0)))
        XCTAssertEqual(w.gap, TC.Project.Run(from: nil, to: nil, minutes: 10))
    }

    /// It doesn't call at your stop: the last row is its last call (no arrival of yours).
    func test_notCallingLastRow() throws {
        let t0 = 1_800_000_000
        let rows = [row(0, "Stop A", .passed, at: t0, m: nil), row(1, "Stop B", .next, at: t0 + 300, m: nil),
                    row(2, "Stop C", .ahead, at: t0 + 600, m: nil)]
        let v = try XCTUnwrap(TC.Project.rideRows(frame(rows, calls: .no), progress: nil, now: Double(t0)))
        XCTAssertEqual(v.ahead.map(\.name), ["Stop B"])
        XCTAssertEqual(v.last?.name, "Stop C")
        XCTAssertNil(TC.Project.rideRows(frame([row(0, "Stop A", .passed, at: t0, m: nil)]), progress: nil, now: Double(t0)))
    }

    /// The live link's `next` is the frame's first row not passed, whatever the stop times say; kept on the list as
    /// sent (the first ones and the last). Without it, by the clock as before.
    func test_liveLinkNext() {
        let now = Date(timeIntervalSince1970: 1_800_000_900)
        let stops: [LiveTripV2.StopIn] = (0..<5).map {
            LiveTripV2.StopIn(name: "Stop \($0)", lat: 51.5, lon: 5.0, t: 1_800_000_000 + Double($0) * 120)
        }
        let base = LiveState(name: "Sam", state: "riding", mode: "bus", t: now)
        var trip = LiveTripV2.Trip(legs: [LiveTripV2.LegIn(mode: "bus", from: "Stop 0", to: "Stop 4")], leg: 0, stops: stops)
        XCTAssertEqual(LiveTripV2.build(base, trip, now: now).next, 4)            // by the clock: all past
        trip.aheadFrom = 2
        XCTAssertEqual(LiveTripV2.build(base, trip, now: now).next, 2)
        let many: [LiveTripV2.StopIn] = (0..<(LiveTripV2.maxStops + 10)).map {
            LiveTripV2.StopIn(name: "Stop \($0)", lat: 51.5, lon: 5.0, t: 1_800_000_000 + Double($0) * 60)
        }
        var long = LiveTripV2.Trip(legs: trip.legs, leg: 0, stops: many)
        long.aheadFrom = LiveTripV2.maxStops + 5
        XCTAssertEqual(LiveTripV2.build(base, long, now: now).next, LiveTripV2.maxStops - 1)
    }
}
