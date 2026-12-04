import XCTest

/// (0.54.3, Android 0.21.3 `FarStartTest`) "I'm on it" far from the stop with no vehicle asks "Start anyway" first.
final class FarStartTests: XCTestCase {
    func test_asks() {
        XCTAssertTrue(FarStart.asks(stopMetres: 19480, vehicleKnown: false, sure: false))
        XCTAssertTrue(FarStart.asks(stopMetres: 1001, vehicleKnown: false, sure: false))
        XCTAssertFalse(FarStart.asks(stopMetres: 1000, vehicleKnown: false, sure: false))
        XCTAssertFalse(FarStart.asks(stopMetres: 19480, vehicleKnown: true, sure: false))
        XCTAssertFalse(FarStart.asks(stopMetres: 19480, vehicleKnown: false, sure: true))
        XCTAssertFalse(FarStart.asks(stopMetres: nil, vehicleKnown: false, sure: false))
        XCTAssertFalse(FarStart.asks(stopMetres: .nan, vehicleKnown: false, sure: false))
    }

    func test_words() {
        XCTAssertEqual(FarStart.km(19480), "19 km")
        XCTAssertEqual(FarStart.km(9480), "9.5 km")
        XCTAssertEqual(FarStart.km(1240), "1.2 km")
        XCTAssertEqual(FarStart.title(12400), "You’re 12 km from the stop")
        XCTAssertEqual(FarStart.yes, "Start anyway")
    }
}
