import XCTest

/// (0.53.2) The results' variety against docs/trip-variety-vectors.json (the vectors Android checks too): one row per
/// first line first, the rest by arrival, and which last stops to ask the planner to go via.
final class TripVarietyTests: XCTestCase {
    private var v: [String: Any] = [:]
    private var trips: [ResultsChart.Trip] = []

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "trip-variety-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/trip-variety-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
        trips = (v["trips"] as? [[String: Any]] ?? []).map(Self.trip)
    }

    private static func num(_ o: Any?) -> Double { (o as? NSNumber)?.doubleValue ?? 0 }

    private static func trip(_ o: [String: Any]) -> ResultsChart.Trip {
        let legs: [ResultsChart.Leg] = (o["legs"] as? [[String: Any]] ?? []).map { l in
            ResultsChart.Leg(kind: l["kind"] as? String ?? "", label: l["label"] as? String ?? "", depart: num(l["depart"]), arrive: num(l["arrive"]))
        }
        var t = ResultsChart.Trip(id: o["id"] as? String ?? "", start: num(o["start"]), depart: num(o["depart"]), arrive: num(o["arrive"]), legs: legs)
        t.tight = o["tight"] as? Bool ?? false
        return t
    }

    private func cases(_ k: String) throws -> [[String: Any]] { try XCTUnwrap(v[k] as? [[String: Any]], k) }

    func test_keys() throws {
        for c in try cases("keys") {
            let id: String = c["id"] as? String ?? ""
            let t: ResultsChart.Trip = trips.first { $0.id == id } ?? ResultsChart.Trip(id: id, start: 0, depart: 0, arrive: 0, legs: [])
            XCTAssertEqual(TripVariety.key(t), c["want"] as? String, id)
        }
    }

    func test_rows_and_pick() throws {
        for c in try cases("rows") {
            let got: [String] = ResultsChart.rows(trips, start: Self.num(c["start"]), now: Self.num(c["now"]), best: c["best"] as? String,
                                                  max: (c["max"] as? NSNumber)?.intValue ?? 5).map(\.id)
            XCTAssertEqual(got, c["want"] as? [String], c["name"] as? String ?? "")
        }
        for c in try cases("pick") {
            let ids: [String] = c["ids"] as? [String] ?? []
            let pool: [ResultsChart.Trip] = trips.filter { ids.contains($0.id) }
            let got: [String] = TripVariety.pick(pool, now: Self.num(c["now"]), best: c["best"] as? String, max: (c["max"] as? NSNumber)?.intValue ?? 5).map(\.id)
            XCTAssertEqual(got, c["want"] as? [String], c["name"] as? String ?? "")
        }
    }

    func test_vias_distance() throws {
        for c in try cases("vias") {
            let deps: [TripVariety.Departure] = (c["departures"] as? [[String: Any]] ?? []).map { d in
                TripVariety.Departure(line: d["line"] as? String ?? "", toId: d["toId"] as? String ?? "", toLat: Self.num(d["toLat"]), toLon: Self.num(d["toLon"]))
            }
            let f: [Double] = (c["from"] as? [NSNumber] ?? []).map(\.doubleValue)
            let t: [Double] = (c["to"] as? [NSNumber] ?? []).map(\.doubleValue)
            let cov: [(lat: Double, lon: Double)] = (c["covered"] as? [[NSNumber]] ?? []).map { ($0[0].doubleValue, $0[1].doubleValue) }
            let got: [String] = TripVariety.vias(deps, fromLat: f[0], fromLon: f[1], toLat: t[0], toLon: t[1], covered: cov, max: (c["max"] as? NSNumber)?.intValue ?? 2)
            XCTAssertEqual(got, c["want"] as? [String], c["name"] as? String ?? "")
        }
        for c in try cases("distance") {
            let a: [Double] = (c["a"] as? [NSNumber] ?? []).map(\.doubleValue)
            let b: [Double] = (c["b"] as? [NSNumber] ?? []).map(\.doubleValue)
            XCTAssertEqual(TripVariety.distance(a[0], a[1], b[0], b[1]), Self.num(c["want"]), accuracy: 1)
        }
    }
}
