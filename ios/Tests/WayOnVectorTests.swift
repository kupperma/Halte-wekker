import XCTest

/// (0.54.3, Android 0.21.3 `WayOnTest`) the bus you're on is a way on: a planned leg's line going its way, a planned stop
/// it calls at, where you're going; against docs/way-on-vectors.json (2 December's 170, 4 December's 157).
final class WayOnVectorTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "way-on-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/way-on-vectors.json")
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: try Data(contentsOf: url)) as? [String: Any])
    }

    private func num(_ c: [String: Any], _ k: String) -> Double? { (c[k] as? NSNumber)?.doubleValue }
    private func point(_ c: Any?) -> GeoPoint? {
        guard let d = c as? [String: Any], let a = num(d, "lat"), let o = num(d, "lon") else { return nil }
        return GeoPoint(lat: a, lon: o)
    }

    func test_constants() {
        XCTAssertEqual(num(v, "nearStop"), WayOn.nearStop)
        XCTAssertEqual(num(v, "closerBy"), WayOn.closerBy)
    }

    func test_pick() throws {
        for c in try XCTUnwrap(v["pick"] as? [[String: Any]]) {
            let name: String = c["name"] as? String ?? ""
            let ways: [[WayOn.Leg]] = (c["ways"] as? [[[String: Any]]] ?? []).map { w in
                w.map { WayOn.Leg(line: $0["line"] as? String ?? "", isTrain: $0["isTrain"] as? Bool ?? false, to: point($0["to"])) }
            }
            let calls: [RideStops.Call] = (c["calls"] as? [[String: Any]] ?? []).map {
                RideStops.Call(name: $0["name"] as? String ?? "", point: point($0["point"]) ?? GeoPoint(lat: 0, lon: 0), arrival: num($0, "arrival"))
            }
            let here: GeoPoint = try XCTUnwrap(point(c["here"]))
            let dest: GeoPoint = try XCTUnwrap(point(c["dest"]))
            let got = WayOn.pick(ways: ways, line: c["line"] as? String ?? "", isTrain: c["isTrain"] as? Bool ?? false,
                                 calls: calls, here: here, dest: dest, speed: num(c, "speed") ?? 1.3)
            guard let want = c["want"] as? [String: Any] else {
                XCTAssertNil(got, name)
                continue
            }
            let p = try XCTUnwrap(got, name)
            XCTAssertEqual(p.kind.rawValue, want["kind"] as? String, name)
            XCTAssertEqual(p.way, num(want, "way").map(Int.init), name)
            XCTAssertEqual(p.leg, num(want, "leg").map(Int.init), name)
            XCTAssertEqual(p.from, num(want, "from").map(Int.init), name)
            XCTAssertEqual(p.exit, num(want, "exit").map(Int.init), name)
            XCTAssertEqual(p.keepsRest, want["keepsRest"] as? Bool, name)
        }
    }

    func test_logWords() {
        let p = WayOn.Pick(kind: .sameLine, way: 0, leg: 0, from: 0, exit: 2, keepsRest: true)
        XCTAssertEqual(WayOn.logWords(p, plannedLine: "170", exitName: "Planned stop"), "same line as the planned 170, off at Planned stop")
    }
}
