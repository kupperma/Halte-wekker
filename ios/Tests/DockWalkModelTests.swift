import Combine
import XCTest

/// (0.54.9) The dock's walker as a view model: a new position redraws the dock (it publishes), and the walker moves by
/// the distance covered; at the stop you board at it waits at the end of the walk.
@MainActor
final class DockWalkModelTests: XCTestCase {
    private let stop = GeoPoint(lat: 51.6167, lon: 5.5440)
    /// `metres` due south of the stop.
    private func fix(_ metres: Double, at t: Double) -> DockWalkModel.Fix {
        DockWalkModel.Fix(point: GeoPoint(lat: stop.lat - metres / 110_540.0, lon: stop.lon), time: t)
    }

    private let leave = 1_796_317_560.0
    private var dep: Double { leave + 600 }

    func test_aNewPositionRedrawsTheDock() {
        let m = DockWalkModel()
        var redraws = 0
        let c = m.objectWillChange.sink { redraws += 1 }
        defer { c.cancel() }
        m.seen(fix(800, at: leave))
        let first = m.walk(trip: "t", stop: stop, now: leave, leave: leave, departure: dep)
        XCTAssertEqual(redraws, 1)
        m.seen(fix(400, at: leave + 200))
        XCTAssertEqual(redraws, 2, "a new position redraws the dock")
        let second = m.walk(trip: "t", stop: stop, now: leave + 202, leave: leave, departure: dep)
        XCTAssertNotEqual(first, second, "and the walker has moved")
        XCTAssertEqual(second.walked, 0.5, accuracy: 0.01, "half of the 800 m walked")
        XCTAssertTrue(second.byPlace)
        XCTAssertFalse(second.waiting)
    }

    func test_theSamePlaceAgainDoesNotRedraw() {
        let m = DockWalkModel()
        m.seen(fix(400, at: leave))
        var redraws = 0
        let c = m.objectWillChange.sink { redraws += 1 }
        defer { c.cancel() }
        m.seen(fix(400.5, at: leave + 2))
        XCTAssertEqual(redraws, 0)
        m.seen(fix(400, at: leave - 30))           // an older one
        XCTAssertEqual(redraws, 0)
        m.seen(fix(400, at: leave + DockWalkModel.newer))
        XCTAssertEqual(redraws, 1, "a good while newer: it stays fresh")
    }

    /// Field, Veghel, 7 Dec: at the stop a minute before the leave time. The walker waits at the end, not the start.
    func test_atTheStopBeforeTheLeaveTime() {
        let m = DockWalkModel()
        m.seen(fix(12, at: leave - 60))
        let w = m.walk(trip: "t", stop: stop, now: leave - 58, leave: leave, departure: dep)
        XCTAssertTrue(w.waiting)
        XCTAssertEqual(w.walked, 1)
        XCTAssertFalse(w.ready)
        XCTAssertTrue(m.near(stop, now: leave - 58))
        XCTAssertFalse(m.near(stop, now: leave - 60 + DockLine.freshFix + 1), "a stale position isn't at the stop")
    }

    func test_noPositionTheClock() {
        let m = DockWalkModel()
        let w = m.walk(trip: "t", stop: stop, now: leave + 300, leave: leave, departure: dep)
        XCTAssertEqual(w.walked, 0.5, accuracy: 0.001)
        XCTAssertFalse(w.byPlace)
        // a walk of 0 (planned from the stop): waiting, even without a position
        XCTAssertTrue(m.walk(trip: "u", stop: stop, now: leave - 60, leave: leave, departure: leave).waiting)
    }
}
