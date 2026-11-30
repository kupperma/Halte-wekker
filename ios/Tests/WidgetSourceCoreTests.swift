import XCTest

/// (0.42.19) The "Next departures" widget's sources: one stop, two stops or near me, the nearest stops, which to show,
/// two boards merged, and the search with places and addresses. Against docs/widget-source-vectors.json (the vectors
/// Android checks too).
final class WidgetSourceCoreTests: XCTestCase {
    private var v: [String: Any] = [:]
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "widget-source-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/widget-source-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func num(_ x: Any?) -> Double? { (x as? NSNumber)?.doubleValue }
    private func at(_ m: Double) -> Date { now.addingTimeInterval(m * 60) }
    private func list(_ k: String) -> [[String: Any]] { (v[k] as? [[String: Any]]) ?? [] }

    private func stop(_ x: Any?) -> StopBoardCore.Stop? {
        guard let m = x as? [String: Any], let id = m["id"] as? String else { return nil }
        return StopBoardCore.Stop(id: id, name: m["name"] as? String ?? "", lat: num(m["lat"]) ?? 0, lon: num(m["lon"]) ?? 0)
    }

    private func dep(_ m: Double, cancelled: Bool = false) -> StopBoardCore.Departure {
        StopBoardCore.Departure(line: "1", headsign: "", time: at(m), scheduled: at(m), live: false, cancelled: cancelled, train: false)
    }

    func test_slots_vectors() {
        let cases = list("slots")
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let name = c["name"] as? String ?? "?"
            let src = WidgetSourceCore.Source(rawValue: c["source"] as? String ?? "") ?? .one
            let got: [String] = WidgetSourceCore.slots(src, first: stop(c["first"]), second: stop(c["second"])).map(\.key)
            XCTAssertEqual(got, c["expect"] as? [String] ?? [], name)
        }
    }

    func test_nearest_vectors() throws {
        let n = try XCTUnwrap(v["nearest"] as? [String: Any])
        let here = try XCTUnwrap(n["here"] as? [String: Any])
        let stops = try XCTUnwrap(n["stops"] as? [[String: Any]])
        let got = WidgetSourceCore.nearest(json: stops, lat: num(here["lat"]) ?? 0, lon: num(here["lon"]) ?? 0,
                                           maxMetres: num(n["maxMetres"]) ?? 1500, count: Int(num(n["count"]) ?? 6))
        let expect = try XCTUnwrap(n["expect"] as? [[String: Any]])
        XCTAssertEqual(got.map(\.stop.id), expect.map { $0["id"] as? String ?? "" })
        for (g, e) in zip(got, expect) {
            XCTAssertEqual(g.metres, num(e["metres"]) ?? 0, accuracy: 3, g.stop.id)
        }
        // the same from the raw answer
        let data = try JSONSerialization.data(withJSONObject: stops)
        XCTAssertEqual(WidgetSourceCore.nearest(data, lat: num(here["lat"]) ?? 0, lon: num(here["lon"]) ?? 0).map(\.stop.id), got.map(\.stop.id))
    }

    func test_pick_vectors() {
        for c in list("pick") {
            let name = c["name"] as? String ?? "?"
            let ids: [String] = c["candidates"] as? [String] ?? []
            let cands: [StopBoardCore.Stop] = ids.map { StopBoardCore.Stop(id: $0, name: $0, lat: 0, lon: 0) }
            var boards: [String: [StopBoardCore.Departure]] = [:]
            for (k, list) in (c["boards"] as? [String: [[String: Any]]]) ?? [:] {
                boards[k] = list.map { dep(num($0["at"]) ?? 0, cancelled: $0["cancelled"] as? Bool ?? false) }
            }
            let got = WidgetSourceCore.pick(cands, boards: boards, want: Int(num(c["want"]) ?? 1), now: now)
            XCTAssertEqual(got.map(\.id), c["expect"] as? [String] ?? [], name)
        }
    }

    func test_merge_vectors() {
        for c in list("merge") {
            let name = c["name"] as? String ?? "?"
            let a: [StopBoardCore.Departure] = ((c["a"] as? [NSNumber]) ?? []).map { dep($0.doubleValue) }
            let b: [StopBoardCore.Departure] = ((c["b"] as? [NSNumber]) ?? []).map { dep($0.doubleValue) }
            let rows = WidgetSourceCore.merge(a, b, count: Int(num(c["count"]) ?? 2), now: now)
            let got: [String] = rows.map { r in
                let m = Int((r.departure.time.timeIntervalSince(now) / 60).rounded())
                return (r.board == 0 ? "a:" : "b:") + String(m)
            }
            XCTAssertEqual(got, c["expect"] as? [String] ?? [], name)
        }
    }

    func test_split_vectors() {
        for c in list("split") {
            let got = WidgetSourceCore.split(total: Int(num(c["total"]) ?? 0), a: Int(num(c["a"]) ?? 0), b: Int(num(c["b"]) ?? 0))
            let e: [Int] = ((c["expect"] as? [NSNumber]) ?? []).map(\.intValue)
            XCTAssertEqual([got.0, got.1], e, "\(c)")
        }
    }

    private func hit(_ m: [String: Any]) -> WidgetSourceCore.Hit {
        let kind = WidgetSourceCore.Kind(rawValue: m["kind"] as? String ?? "") ?? .place
        return WidgetSourceCore.Hit(id: m["id"] as? String ?? "", name: m["name"] as? String ?? "", lat: num(m["lat"]) ?? 0,
                                    lon: num(m["lon"]) ?? 0, kind: kind)
    }

    func test_hits_vectors() {
        for c in list("hits") {
            let name = c["name"] as? String ?? "?"
            let s: [WidgetSourceCore.Hit] = ((c["stops"] as? [[String: Any]]) ?? []).map(hit)
            let p: [WidgetSourceCore.Hit] = ((c["places"] as? [[String: Any]]) ?? []).map(hit)
            let got = WidgetSourceCore.mergeHits(stops: s, places: p, maxStops: Int(num(c["maxStops"]) ?? 8),
                                                 maxPlaces: Int(num(c["maxPlaces"]) ?? 5))
            XCTAssertEqual(got.map(\.id), c["expect"] as? [String] ?? [], name)
        }
    }

    func test_planPlace_vectors() {
        for c in list("planPlace") {
            let id = c["id"] as? String ?? ""
            XCTAssertEqual(WidgetSourceCore.planPlace(id), c["expect"] as? String, id)
            XCTAssertEqual(WidgetSourceCore.isPlace(id), c["place"] as? Bool ?? false, id)
        }
    }

    func test_geocodeAny_keepsPlacesAndAddresses() throws {
        let body: [[String: Any]] = [
            ["type": "STOP", "id": "s1", "name": "Veghel, Busstation", "lat": 51.618, "lon": 5.544, "country": "NL"],
            ["type": "ADDRESS", "id": "x", "name": "Hoofdstraat 1", "lat": 51.63, "lon": 5.55, "country": "NL",
             "areas": [["name": "Veghel", "default": true]]],
            ["type": "PLACE", "name": "BUas", "lat": 51.58, "lon": 4.79, "country": "NL"],
            ["type": "PLACE", "name": "Far away", "lat": 40.0, "lon": -3.0, "country": "ES"]
        ]
        let got = WidgetSourceCore.parseGeocodeAny(try JSONSerialization.data(withJSONObject: body))
        XCTAssertEqual(got.map(\.id), ["s1", "geo:a:51.630000,5.550000", "geo:p:51.580000,4.790000"])
        XCTAssertEqual(got[1].town, "Veghel")
        XCTAssertEqual(got.map(\.kind), [.stop, .address, .place])
    }

    func test_askLocationLink() throws {
        XCTAssertTrue(WidgetSourceCore.isAskLocation(try XCTUnwrap(URL(string: WidgetSourceCore.askLocationLink))))
        XCTAssertFalse(WidgetSourceCore.isAskLocation(try XCTUnwrap(URL(string: "haltewekker://stop?id=1"))))
    }
}
