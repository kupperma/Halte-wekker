import XCTest
@testable import replay

/// (0.43.2) `replay --boarding` on the made-up fixture (fixtures/boarding.txt: invented times, phone and buses, no
/// places): the time from the first moment you were clearly on a bus to `ride start`, as logged and with the rules as
/// they are now (`BoardStart`).
final class BoardingTests: XCTestCase {
    private func report() throws -> BoardReport {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../fixtures/boarding.txt")
        return Boarding.analyse(Boarding.lines(text: try String(contentsOf: url, encoding: .utf8)))
    }

    func test_readsTheLooks() {
        XCTAssertEqual(Boarding.moving("wait · moving 13 m/s 30 s · no candidates")?.seconds, 30)
        XCTAssertEqual(Boarding.changeMetres("wait · at a change: not going yet (360 m in 30 s, 320 m from the stop)"), 360)
        XCTAssertNil(Boarding.changeMetres("wait · at a change: not going yet (too few fixes, 40 m from the stop)"))
        let r = Boarding.refused("refused · Go board onto bus 1·0003: its stop 470 m from you (±10) · leg 1/2, moving")
        XCTAssertEqual(r?.metres, 470)
        XCTAssertEqual(r?.accuracy, 10)
        let s = Boarding.start("start · by speed · 40 km/h for 96 s · bus 305·0002 · its stop 18000 m from you · leg 1/1")
        XCTAssertEqual(s?.how, "by speed · 40 km/h for 96 s")
        XCTAssertEqual(s?.vehicle, "bus 305·0002")
        XCTAssertEqual(s?.leg, "1/1")
    }

    func test_aLateBusOfThePlannedLine_byItsRoute() throws {
        let s = try report().starts[0]
        XCTAssertFalse(s.byHand)
        XCTAssertEqual(s.seconds, 104)
        XCTAssertEqual(s.nowWhy, "≈ by its route")
        XCTAssertEqual(s.now, 42, "the third look in a row at bus speed with nothing fitting")
    }

    func test_aStopNearWithMoreLegs_startsAtTheFirstCall() throws {
        let s = try report().starts[1]
        XCTAssertEqual(s.onboardFrom, "10 m/s for 30 s")
        XCTAssertEqual(s.seconds, 120)
        XCTAssertEqual(s.now, 30)
        XCTAssertEqual(s.nowWhy, "stop near, more legs")
    }

    func test_byHandAfterMinutesAtSpeed_neverStartedByItself() throws {
        let r = try report()
        XCTAssertTrue(r.starts[2].byHand)
        XCTAssertNil(r.starts[2].now)
        XCTAssertEqual(r.missed.count, 1)
        XCTAssertEqual(r.missed[0].how, "by hand")
        let sum = Boarding.summary(r)
        XCTAssertEqual(sum.count, 2)
        XCTAssertEqual(sum.medianBefore, 112)
        XCTAssertEqual(sum.medianNow, 36)
        XCTAssertEqual(sum.byHand, 1)
    }
}
