import XCTest

/// (0.42.18) The busy-bus warning: your own "Was it full?" answers per line, stop, weekday and time of day, the
/// prediction (two recent answers at least), and the less busy ride to offer. Against docs/leave-busy-vectors.json.
final class BusyBusTests: XCTestCase {
    private var v: [String: Any] = [:]
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "leave-busy-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/leave-busy-vectors.json")
        let d = try Data(contentsOf: url)
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
        v = try XCTUnwrap(all["busy"] as? [String: Any])
    }

    private func at(_ m: Double) -> Date { now.addingTimeInterval(m * 60) }
    private func num(_ x: Any?) -> Double? { (x as? NSNumber)?.doubleValue }
    private func list(_ k: String) -> [[String: Any]] { (v[k] as? [[String: Any]]) ?? [] }
    private func level(_ x: Any?) -> BusyBus.Level? {
        switch x as? String {
        case "full": return .full
        case "busy": return .busy
        case "fine": return .fine
        default: return nil
        }
    }

    private func report(_ r: [String: Any]) -> BusyBus.Report {
        BusyBus.Report(line: r["line"] as? String ?? "", stop: r["stop"] as? String ?? "", weekday: Int(num(r["weekday"]) ?? 0),
                       minute: Int(num(r["minute"]) ?? 0), level: BusyBus.Level(rawValue: Int(num(r["level"]) ?? 0)) ?? .fine,
                       at: now.addingTimeInterval(-(num(r["ageDays"]) ?? 0) * 86400))
    }

    func test_stopKey_vectors() {
        for c in list("stopKey") {
            XCTAssertEqual(BusyBus.stopKey(c["in"] as? String ?? ""), c["out"] as? String)
        }
    }

    func test_predict_vectors() {
        let cases = list("predict")
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let reports: [BusyBus.Report] = ((c["reports"] as? [[String: Any]]) ?? []).map(report)
            let got = BusyBus.predict(reports, line: c["line"] as? String ?? "", stop: c["stop"] as? String ?? "",
                                      weekday: Int(num(c["weekday"]) ?? 0), minute: Int(num(c["minute"]) ?? 0), now: now)
            XCTAssertEqual(got, level(c["expect"]), c["name"] as? String ?? "?")
        }
    }

    func test_lessBusy_vectors() {
        for c in list("lessBusy") {
            let f = (c["full"] as? [String: Any]) ?? [:]
            let full = BusyBus.Choice(id: f["id"] as? String ?? "", departure: at(num(f["dep"]) ?? 0), arrival: at(num(f["arr"]) ?? 0), level: .full)
            let among: [BusyBus.Choice] = ((c["among"] as? [[String: Any]]) ?? []).map { a in
                BusyBus.Choice(id: a["id"] as? String ?? "", departure: at(num(a["dep"]) ?? 0), arrival: at(num(a["arr"]) ?? 0), level: level(a["level"]))
            }
            let got = BusyBus.lessBusy(full, among: among, deadline: at(num(c["deadline"]) ?? 0), now: now)
            XCTAssertEqual(got?.id, c["expect"] as? String, c["name"] as? String ?? "?")
        }
    }

    func test_deadline_vectors() {
        for c in list("deadline") {
            let got = BusyBus.deadline(beThere: num(c["beThere"]).map(at), fullArrival: at(num(c["fullArrival"]) ?? 0))
            XCTAssertEqual(got, at(num(c["expect"]) ?? 0))
        }
    }

    func test_add_replacesTheSameRide_dropsOld_keepsAtMost() {
        let a = BusyBus.Report(line: "305", stop: "veghel", weekday: 5, minute: 460, level: .full, at: now)
        let b = BusyBus.Report(line: "305", stop: "veghel", weekday: 5, minute: 460, level: .fine, at: now.addingTimeInterval(60))
        let old = BusyBus.Report(line: "306", stop: "veghel", weekday: 5, minute: 460, level: .full, at: now.addingTimeInterval(-200 * 86400))
        let out = BusyBus.add([old, a], b, now: now)
        XCTAssertEqual(out, [b])
        var many: [BusyBus.Report] = []
        for k in 0..<(BusyBus.keep + 5) {
            let r = BusyBus.Report(line: "305", stop: "s", weekday: 1, minute: 0, level: .busy, at: now.addingTimeInterval(Double(k) * 7 * 3600))
            many = BusyBus.add(many, r, now: now)
        }
        XCTAssertEqual(many.count, BusyBus.keep)
    }

    func test_crowdForecast_asLevels() {
        XCTAssertEqual(BusyBus.fromCrowd(3), .full)
        XCTAssertEqual(BusyBus.fromCrowd(2), .busy)
        XCTAssertEqual(BusyBus.fromCrowd(1), .fine)
        XCTAssertNil(BusyBus.fromCrowd(0))
    }

    func test_weekday_mondayIsOne() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertEqual(BusyBus.weekday(now, calendar: cal), 5)                                  // a Friday
        XCTAssertEqual(BusyBus.weekday(now.addingTimeInterval(2 * 86400), calendar: cal), 7)    // Sunday
        XCTAssertEqual(BusyBus.weekday(now.addingTimeInterval(3 * 86400), calendar: cal), 1)    // Monday
    }

    func test_words() {
        XCTAssertEqual(BusyBus.tag, "Often full")
        XCTAssertEqual(BusyBus.lessBusyWords("07:41"), "Less busy: 07:41")
        XCTAssertEqual(BusyBus.ask(line: "305").title, "Was the 305 full?")
    }
}
