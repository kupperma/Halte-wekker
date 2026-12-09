import XCTest

/// (0.52.5) Where to get off a bus you didn't plan, and every stop on the ride's bar, against
/// docs/ride-stops-vectors.json (Android checks the same), with 2 December's 158 to Veghel.
final class RideStopsVectorTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "ride-stops-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/ride-stops-vectors.json")
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: try Data(contentsOf: url)) as? [String: Any])
    }

    private func num(_ c: [String: Any], _ k: String) -> Double? { (c[k] as? NSNumber)?.doubleValue }
    private func point(_ c: Any?) -> GeoPoint {
        let d = c as? [String: Any] ?? [:]
        return GeoPoint(lat: num(d, "lat") ?? 0, lon: num(d, "lon") ?? 0)
    }
    private func calls(_ c: [String: Any]) -> [RideStops.Call] {
        (c["calls"] as? [[String: Any]] ?? []).map { RideStops.Call(name: $0["name"] as? String ?? "", point: point($0["point"]), arrival: num($0, "arrival")) }
    }

    func test_constants() {
        XCTAssertEqual(num(v, "streets"), RideStops.streets)
        XCTAssertEqual(num(v, "minGain").map(Int.init), RideStops.minGain)
        XCTAssertEqual(num(v, "sameStop"), RideStops.sameStop)
        XCTAssertEqual(num(v, "gapLabel"), RideStops.gapLabel)
        XCTAssertEqual(num(v, "shown").map(Int.init), RideStops.shown)
    }

    func test_nearest() throws {
        for c in try XCTUnwrap(v["nearest"] as? [[String: Any]]) {
            let got = RideStops.nearest(calls: calls(c), from: Int(num(c, "from") ?? 0), current: Int(num(c, "current") ?? -1),
                                        place: point(c["place"]), speed: num(c, "speed") ?? 1.3)
            XCTAssertEqual(got, num(c, "want").map(Int.init), c["name"] as? String ?? "")
        }
    }

    func test_notOn() throws {
        for c in try XCTUnwrap(v["notOn"] as? [[String: Any]]) {
            let own = (c["own"] as? [[String: Any]] ?? []).map { (name: $0["name"] as? String ?? "", point: point($0["point"])) }
            let got = RideStops.notOn(own: own, calls: calls(c), from: Int(num(c, "from") ?? 0), line: c["line"] as? String ?? "",
                                      isTrain: c["isTrain"] as? Bool ?? false, nearest: c["nearest"] as? String)
            XCTAssertEqual(got, c["want"] as? String, c["name"] as? String ?? "")
        }
    }

    /// (0.54.26) The long run under the bar, with its ends: 9 December's IC to Breda, past and before Tilburg.
    func test_run() throws {
        let cases = try XCTUnwrap(v["run"] as? [[String: Any]])
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let name = c["name"] as? String ?? ""
            let stops: [(name: String, at: Double?)] = (c["stops"] as? [[String: Any]] ?? []).map { (name: $0["name"] as? String ?? "", at: num($0, "at")) }
            let r = RideStops.run(stops: stops, endName: c["endName"] as? String ?? "", start: num(c, "start") ?? 0, end: num(c, "end") ?? 0,
                                  now: num(c, "now") ?? 0)
            guard let w = c["want"] as? [String: Any] else { XCTAssertNil(r, name); continue }
            let g = try XCTUnwrap(r, name)
            XCTAssertEqual(g.from, w["from"] as? String, name)
            XCTAssertEqual(g.to, w["to"] as? String, name)
            XCTAssertEqual(g.minutes, num(w, "minutes").map(Int.init), name)
            XCTAssertEqual(RideStops.runWords(g), c["words"] as? String, name)
        }
    }

    func test_bar() throws {
        for c in try XCTUnwrap(v["bar"] as? [[String: Any]]) {
            let name = c["name"] as? String ?? ""
            let stops: [Double?] = (c["stops"] as? [Any] ?? []).map { ($0 as? NSNumber)?.doubleValue }
            let b = RideStops.bar(stops: stops, start: num(c, "start") ?? 0, end: num(c, "end") ?? 0, now: num(c, "now") ?? 0)
            let dots = (c["dots"] as? [NSNumber] ?? []).map(\.doubleValue)
            XCTAssertEqual(b.dots.count, dots.count, name)
            for (g, w) in zip(b.dots, dots) { XCTAssertEqual(g, w, accuracy: 1e-9, name) }
            let gaps = c["gaps"] as? [[String: Any]] ?? []
            XCTAssertEqual(b.gaps.count, gaps.count, name)
            for (g, w) in zip(b.gaps, gaps) {
                XCTAssertEqual(g.from, num(w, "from") ?? -1, accuracy: 1e-9, name)
                XCTAssertEqual(g.to, num(w, "to") ?? -1, accuracy: 1e-9, name)
                XCTAssertEqual(g.minutes, num(w, "minutes").map(Int.init), name)
            }
        }
    }

    func test_list_and_words() throws {
        for c in try XCTUnwrap(v["list"] as? [[String: Any]]) {
            let l = RideStops.list(count: Int(num(c, "count") ?? 0), open: c["open"] as? Bool ?? false)
            XCTAssertEqual(l.rows, num(c, "rows").map(Int.init))
            XCTAssertEqual(l.more, num(c, "more").map(Int.init))
        }
        let w = try XCTUnwrap(v["words"] as? [String: Any])
        for c in w["more"] as? [[String: Any]] ?? [] { XCTAssertEqual(RideStops.moreWords(Int(num(c, "n") ?? 0)), c["want"] as? String) }
        for c in w["gap"] as? [[String: Any]] ?? [] { XCTAssertEqual(RideStops.gapWords(Int(num(c, "minutes") ?? 0)), c["want"] as? String) }
        for c in w["set"] as? [[String: Any]] ?? [] { XCTAssertEqual(RideStops.setWords(c["name"] as? String ?? ""), c["want"] as? String) }
    }
}
