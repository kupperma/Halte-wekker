import XCTest

/// (0.54.16) Why there's no live position, against docs/live-reason-vectors.json (Android checks the same).
final class LiveReasonTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "live-reason-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/live-reason-vectors.json")
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    func test_limits() {
        XCTAssertEqual((v["downAfter"] as? NSNumber)?.doubleValue, LiveReason.downAfter)
        XCTAssertEqual((v["staleAfter"] as? NSNumber)?.doubleValue, LiveReason.staleAfter)
    }

    func test_vectors() throws {
        let now = Date(timeIntervalSince1970: 1_796_679_420)
        let cases = try XCTUnwrap(v["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 10)
        for c in cases {
            let name: String = c["name"] as? String ?? "?"
            let dep: Date? = (c["firstDepartureIn"] as? NSNumber).map { now.addingTimeInterval($0.doubleValue) }
            let x = LiveReason.Input(on: c["on"] as? Bool ?? false, inFeed: c["inFeed"] as? Bool ?? false,
                                     failures: (c["failures"] as? NSNumber)?.intValue ?? 0,
                                     lastOKAge: (c["lastOKAge"] as? NSNumber)?.doubleValue,
                                     feedAge: (c["feedAge"] as? NSNumber)?.doubleValue,
                                     firstDeparture: dep, now: now,
                                     startsAtYourStop: c["startsHere"] as? Bool ?? false)
            let got: LiveReason = LiveReason.pick(x)
            XCTAssertEqual(got.rawValue, c["want"] as? String, name)
            XCTAssertEqual(got.text(train: c["train"] as? Bool ?? false), c["text"] as? String, name)
        }
    }
}
