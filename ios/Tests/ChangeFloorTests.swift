import XCTest

/// (0.43.4) From a bus to a train at least 5 minutes (`ChangeRoom.floor`), against docs/change-floor-vectors.json
/// (Android checks the same vectors): the 305 into Eindhoven at 08:12 and the IC out at 08:14 is a tight change.
final class ChangeFloorTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "change-floor-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/change-floor-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func b(_ c: [String: Any], _ k: String) -> Bool { c[k] as? Bool ?? false }
    private func i(_ c: [String: Any], _ k: String) -> Int { c[k] as? Int ?? 0 }

    func test_floor() throws {
        XCTAssertEqual((v["busToTrain"] as? NSNumber)?.doubleValue, ChangeRoom.busToTrain)
        XCTAssertEqual(v["ownDays"] as? Int, ChangeRoom.ownDays)
        let cases: [[String: Any]] = try XCTUnwrap(v["floor"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(cases.count, 30)
        for c in cases {
            let f = ChangeRoom.floor(fromTrain: b(c, "fromTrain"), toTrain: b(c, "toTrain"), made: i(c, "made"), days: i(c, "days"))
            XCTAssertEqual(f, (c["floor"] as? NSNumber)?.doubleValue, "\(c)")
        }
    }

    func test_underFloor() throws {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let cases: [[String: Any]] = try XCTUnwrap(v["underFloor"] as? [[String: Any]])
        for c in cases {
            let gap: Double = try XCTUnwrap((c["gap"] as? NSNumber)?.doubleValue)
            let u = ChangeRoom.underFloor(arrival: t0, departure: t0.addingTimeInterval(gap), fromTrain: b(c, "fromTrain"), toTrain: b(c, "toTrain"),
                                          made: i(c, "made"), days: i(c, "days"))
            XCTAssertEqual(u, b(c, "expect"), c["name"] as? String ?? "")
        }
    }
}
