import XCTest

/// (night fix) The trip in the dock that you wait for or get on stays (`DockHold`), against docs/dock-hold-vectors.json.
final class DockHoldTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "dock-hold-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/dock-hold-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func num(_ o: Any?) -> Double? { (o as? NSNumber)?.doubleValue }

    private func input(_ i: [String: Any]) -> DockHold.Input {
        var x = DockHold.Input(scheduled: num(i["scheduled"]) ?? 0, now: num(i["now"]) ?? 0)
        x.live = num(i["live"])
        x.metres = num(i["metres"])
        x.speed = num(i["speed"]) ?? 0
        x.cancelled = i["cancelled"] as? Bool ?? false
        return x
    }

    func test_constants() throws {
        let c: [String: Any] = try XCTUnwrap(v["constants"] as? [String: Any])
        XCTAssertEqual(num(c["waitWindow"]), DockHold.waitWindow)
        XCTAssertEqual(num(c["vehicleSpeed"]), DockHold.vehicleSpeed)
        XCTAssertEqual(num(c["boardMetres"]), DockHold.boardMetres)
        XCTAssertEqual(num(c["boardBefore"]), DockHold.boardBefore)
        XCTAssertEqual(num(c["brisk"]), DockHold.brisk)
        XCTAssertEqual(num(c["streets"]), DockHold.streets)
    }

    func test_vectors_hold() throws {
        let list: [[String: Any]] = try XCTUnwrap(v["hold"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(list.count, 12)
        for c in list {
            let name: String = c["name"] as? String ?? ""
            let i: DockHold.Input = input(c["in"] as? [String: Any] ?? [:])
            XCTAssertEqual(DockHold.hold(i).rawValue, c["want"] as? String, name)
            if let want = c["verdict"] as? String { XCTAssertEqual(DockHold.verdict(i).rawValue, want, name) }
        }
    }

    func test_vectors_follows() throws {
        let list: [[String: Any]] = try XCTUnwrap(v["follows"] as? [[String: Any]])
        for c in list {
            let i: DockHold.Input = input(c["old"] as? [String: Any] ?? [:])
            XCTAssertEqual(DockHold.follows(old: i), c["want"] as? Bool, c["name"] as? String ?? "")
        }
    }

    /// K10: the old rule (within 200 m and standing still) said "left" 250 m away on the way there.
    func test_onTheWayIsNotGone() {
        let s: Double = 1_796_749_680
        var i = DockHold.Input(scheduled: s, now: s + 70)
        i.metres = 250
        i.speed = 1.3
        var old = DueLeft.Input(scheduled: s, now: s + 70)
        old.metres = 250
        XCTAssertEqual(DueLeft.verdict(old), .left, "the old rule")
        XCTAssertEqual(DockHold.verdict(i), .mayBeLate)
    }
}
