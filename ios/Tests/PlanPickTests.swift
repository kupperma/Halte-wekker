import XCTest

/// (0.43.5) Plan's pick and its map, against docs/plan-pick-vectors.json (the vectors Android checks too).
final class PlanPickTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "plan-pick-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/plan-pick-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func way(_ o: Any?) -> PlanPick.Way? {
        guard let w = o as? [String: Any] else { return nil }
        let id: String = w["id"] as? String ?? ""
        let first: String = w["firstTrip"] as? String ?? ""
        let lines: [String] = w["lines"] as? [String] ?? []
        let dep: Double = (w["depart"] as? NSNumber)?.doubleValue ?? 0
        let time: String = w["time"] as? String ?? ""
        return PlanPick.Way(id: id, firstTrip: first, lines: lines, depart: dep, time: time)
    }

    private func ways(_ o: Any?) -> [PlanPick.Way] { (o as? [Any] ?? []).compactMap(way) }

    func test_vectors_goId() throws {
        let all: [PlanPick.Way] = ways(v["ways"])
        let cases: [[String: Any]] = try XCTUnwrap(v["goId"] as? [[String: Any]])
        for c in cases {
            let got: String? = PlanPick.goId(pick: c["pick"] as? String, ways: all, fastest: c["fastest"] as? String)
            XCTAssertEqual(got, c["want"] as? String, c["name"] as? String ?? "")
        }
    }

    func test_vectors_afterReplan() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["afterReplan"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(cases.count, 4)
        for c in cases {
            let name: String = c["name"] as? String ?? ""
            let got: PlanPick.Kept = PlanPick.afterReplan(previous: way(c["previous"]), ways: ways(c["ways"]), fastest: c["fastest"] as? String)
            let want: [String: Any] = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(got.id, want["id"] as? String, name)
            XCTAssertEqual(got.note, want["note"] as? String, name)
        }
    }

    func test_vectors_otherTimes() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["otherTimes"] as? [[String: Any]])
        for c in cases {
            let picked: PlanPick.Way = try XCTUnwrap(way(c["picked"]))
            let n: Int = (c["max"] as? NSNumber)?.intValue ?? 3
            let got: [String] = PlanPick.otherTimes(picked: picked, candidates: ways(c["candidates"]), shown: ways(c["shown"]), max: n).map(\.id)
            XCTAssertEqual(got, c["want"] as? [String] ?? [], c["name"] as? String ?? "")
        }
    }

    func test_vectors_goTitle() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["goTitle"] as? [[String: Any]])
        for c in cases {
            XCTAssertEqual(PlanPick.goTitle(time: c["time"] as? String, stop: c["stop"] as? String ?? ""), c["want"] as? String)
        }
    }

    func test_vectors_goHint() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["goHint"] as? [[String: Any]])
        for c in cases {
            XCTAssertEqual(PlanPick.goHint(stop: c["stop"] as? String ?? ""), c["want"] as? String)
        }
    }

    /// Every point of the way lands in the window between the panels (with the side room), and the map is no bigger
    /// than the vector allows.
    func test_vectors_mapFit() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["mapFit"] as? [[String: Any]])
        for c in cases {
            let name: String = c["name"] as? String ?? ""
            let pts: [GeoPoint] = (c["points"] as? [[NSNumber]] ?? []).map { GeoPoint(lat: $0[0].doubleValue, lon: $0[1].doubleValue) }
            let w: Double = (c["width"] as? NSNumber)?.doubleValue ?? 0
            let h: Double = (c["height"] as? NSNumber)?.doubleValue ?? 0
            let top: Double = (c["top"] as? NSNumber)?.doubleValue ?? 0
            let given: Double = (c["bottom"] as? NSNumber)?.doubleValue ?? 0
            let bottom: Double = min(given, h - top - h * PlanMapFit.minWindow)
            let side: Double = (c["side"] as? NSNumber)?.doubleValue ?? 0
            let r: MapFrame.Region = try XCTUnwrap(PlanMapFit.fit(pts, width: w, height: h, top: top, bottom: given, side: side), name)
            XCTAssertLessThanOrEqual(r.latDelta, (c["maxLatDelta"] as? NSNumber)?.doubleValue ?? 0, name)
            for p in pts {
                let y: Double = (0.5 - (p.lat - r.lat) / r.latDelta) * h
                let x: Double = (0.5 + (p.lon - r.lon) / r.lonDelta) * w
                XCTAssertGreaterThanOrEqual(y, top - 0.5, name)
                XCTAssertLessThanOrEqual(y, h - bottom + 0.5, name)
                XCTAssertGreaterThanOrEqual(x, side - 0.5, name)
                XCTAssertLessThanOrEqual(x, w - side + 0.5, name)
            }
        }
    }

    func test_swipeIsNotAPick() {
        // the card in view isn't an input: only the tapped pick (or the fastest) is what Go starts
        let a = PlanPick.Way(id: "a", firstTrip: "1", lines: ["306"], depart: 0, time: "07:23")
        let b = PlanPick.Way(id: "b", firstTrip: "2", lines: ["305"], depart: 600, time: "07:33")
        XCTAssertEqual(PlanPick.goId(pick: nil, ways: [a, b], fastest: "a"), "a")
    }
}
