import XCTest

/// (0.54.3, Android 0.21.3 `WatchKeepTest`) closing the sheet with a trip docked keeps watching; ×, clear, start, end
/// and time-out stop it.
final class WatchKeepTests: XCTestCase {
    private func run(_ es: [WatchKeep.Event]) -> (WatchKeep.State, [String]) {
        var s = WatchKeep.State()
        var off: [String] = []
        for e in es {
            let (n, why) = WatchKeep.step(s, e)
            s = n
            if let why { off.append(why) }
        }
        return (s, off)
    }

    func test_dockedSheetClosedKeepsWatching() {
        let (s, off) = run([.dock, .close, .look, .close])
        XCTAssertTrue(s.watching)
        XCTAssertTrue(s.docked)
        XCTAssertEqual(off, [])
    }

    func test_onlyLookedClosedStops() {
        let (s, off) = run([.look, .close])
        XCTAssertFalse(s.watching)
        XCTAssertEqual(off, ["closed"])
    }

    func test_theStopsOnlyThese() {
        for e in [WatchKeep.Event.cross, .clear, .start, .end, .timeOut] {
            let (s, off) = run([.dock, .close, e])
            XCTAssertFalse(s.watching, e.why)
            XCTAssertFalse(s.docked, e.why)
            XCTAssertEqual(off, [e.why])
        }
        XCTAssertEqual(WatchKeep.Event.cross.why, "dock cleared")
        XCTAssertEqual(WatchKeep.Event.start.why, "the trip started")
    }

    func test_nothingWatchedNothingSaid() {
        XCTAssertNil(WatchKeep.step(WatchKeep.State(), .close).1)
        XCTAssertNil(WatchKeep.step(WatchKeep.State(), .cross).1)
    }

    func test_closeStops() {
        XCTAssertFalse(WatchKeep.closeStops(docked: true))
        XCTAssertTrue(WatchKeep.closeStops(docked: false))
    }

    /// The open trip's close (`OpenTrip.onClose`) agrees: docked unless you're there or only looked.
    func test_openTripAgrees() {
        XCTAssertEqual(OpenTrip.onClose(arrived: false, browsing: false), .dock)
        XCTAssertEqual(OpenTrip.onClose(arrived: false, browsing: true), .close)
    }
}
