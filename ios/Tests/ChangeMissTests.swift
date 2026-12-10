import XCTest

/// (night fix, change-4) A missed connection with no ride instead: missed when it leaves before you're there, never
/// "Tight change · Run" (docs/change-miss-vectors.json, the vectors Android checks too).
final class ChangeMissTests: XCTestCase {
    private var v: [String: Any] = [:]
    private var t0 = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "change-miss-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/change-miss-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
        if let t = (v["t0"] as? NSNumber)?.doubleValue { t0 = Date(timeIntervalSince1970: t) }
    }

    private func num(_ o: Any?) -> Double { (o as? NSNumber)?.doubleValue ?? 0 }
    private func at(_ m: Double) -> Date { t0.addingTimeInterval(m * 60) }
    private func hhmm(_ d: Date) -> String { "+\(Int(d.timeIntervalSince(t0) / 60))" }
    private func ride(_ o: Any?) -> ChangeGuide.Ride {
        let r: [String: Any] = o as? [String: Any] ?? [:]
        return ChangeGuide.Ride(tripId: r["tripId"] as? String ?? "", line: r["line"] as? String ?? "", isTrain: r["isTrain"] as? Bool ?? false,
                                departure: at(num(r["dep"])), walk: Int(num(r["walk"])))
    }

    func test_vectors() throws {
        let list: [[String: Any]] = try XCTUnwrap(v["guide"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(list.count, 5)
        for c in list {
            let name: String = c["name"] as? String ?? ""
            let i: [String: Any] = c["in"] as? [String: Any] ?? [:]
            let w: [String: Any] = c["want"] as? [String: Any] ?? [:]
            let later: [ChangeGuide.Ride] = (i["later"] as? [Any] ?? []).map { ride($0) }
            let g = ChangeGuide.guide(arrive: at(num(i["arrive"])), arrivePlatform: nil, fromTrain: false, grade: nil, next: ride(i["next"]),
                                      later: later, learned: nil, now: at(num(i["now"])), hhmm: { self.hhmm($0) },
                                      fresh: i["fresh"] as? Bool ?? true)
            XCTAssertEqual(g.missed, w["missed"] as? Bool, name)
            XCTAssertEqual(g.tight, w["tight"] as? Bool, name)
            XCTAssertEqual(g.target.tripId, w["target"] as? String, name)
            XCTAssertEqual(g.minutes, Int(num(w["minutes"])), name)
            XCTAssertEqual(g.countdown, w["countdown"] as? String, name)
            XCTAssertEqual(g.note, w["note"] as? String, name)
            XCTAssertEqual(g.missText, w["missText"] as? String, name)
            XCTAssertNotEqual(g.note, "Run", name)
        }
    }

    func test_canRun() {
        XCTAssertTrue(ChangeGuide.canRun(departure: at(11), arrive: at(10)))
        XCTAssertTrue(ChangeGuide.canRun(departure: at(10), arrive: at(10)))
        XCTAssertFalse(ChangeGuide.canRun(departure: at(9.5), arrive: at(10)))
    }

    func test_tightWordsNeverRunForOneGoneBeforeYouArrive() {
        XCTAssertEqual(ChangeGuide.countdownWords(.tight, minutes: -1).countdown, "It leaves before you’re there")
        XCTAssertNil(ChangeGuide.countdownWords(.tight, minutes: -1).note)
        XCTAssertEqual(ChangeGuide.countdownWords(.tight, minutes: 0).note, "Run")
    }
}
