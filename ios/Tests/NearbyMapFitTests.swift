import XCTest

/// (0.42.20) "Fastest trip, zoomed out": every row of the list has its marker, and the map shows you and all of them
/// (fitted when the rows change, unless moved by hand; fitted again when it settled without them). Against
/// docs/nearby-mapfit-vectors.json (the vectors Android checks too).
final class NearbyMapFitTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "nearby-mapfit-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/nearby-mapfit-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func num(_ a: Any?) -> Double? { (a as? NSNumber)?.doubleValue }

    private func row(_ r: [String: Any]) -> NearbyMapFit.Row {
        let id: String = r["id"] as? String ?? ""
        let name: String = r["name"] as? String ?? ""
        return NearbyMapFit.Row(id: id, name: name, lat: num(r["lat"]), lon: num(r["lon"]))
    }

    private var you: GeoPoint {
        let y: [Double] = (v["you"] as? [NSNumber] ?? []).map(\.doubleValue)
        return GeoPoint(lat: y[0], lon: y[1])
    }

    func test_vectors_rowsToMarkers() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["markers"] as? [[String: Any]])
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let name: String = c["name"] as? String ?? ""
            let rows: [NearbyMapFit.Row] = (c["rows"] as? [[String: Any]] ?? []).map(row)
            var table: [String: GeoPoint] = [:]
            for l in c["lookup"] as? [[String: Any]] ?? [] {
                guard let k = l["key"] as? String, let a = num(l["lat"]), let o = num(l["lon"]) else { continue }
                table[k] = GeoPoint(lat: a, lon: o)
            }
            let got: [NearbyMapFit.Marker] = NearbyMapFit.markers(rows) { id, n in table[id] ?? table[n] }
            let want: [[String: Any]] = c["want"] as? [[String: Any]] ?? []
            XCTAssertEqual(got.map(\.id), want.map { $0["id"] as? String ?? "" }, name)
            for (g, w) in zip(got, want) {
                XCTAssertEqual(g.lat, num(w["lat"]) ?? .nan, accuracy: 1e-9, name)
                XCTAssertEqual(g.lon, num(w["lon"]) ?? .nan, accuracy: 1e-9, name)
            }
        }
    }

    func test_vectors_shouldFit() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["shouldFit"] as? [[String: Any]])
        for c in cases {
            let name: String = c["name"] as? String ?? ""
            let last: String? = c["last"] as? String
            let key: String = c["key"] as? String ?? ""
            let byHand: Bool = c["byHand"] as? Bool ?? false
            XCTAssertEqual(NearbyMapFit.shouldFit(last: last, key: key, byHand: byHand), c["want"] as? Bool, name)
        }
    }

    func test_vectors_heal_whenTheMapMissesAStop() throws {
        let first: [String: Any] = try XCTUnwrap((v["markers"] as? [[String: Any]])?.first)
        let rows: [NearbyMapFit.Row] = (first["rows"] as? [[String: Any]] ?? []).map(row)
        let pts: [GeoPoint] = NearbyMapFit.markers(rows) { _, _ in nil }.map(\.point) + [you]
        XCTAssertEqual(pts.count, 3)
        let cases: [[String: Any]] = try XCTUnwrap(v["heal"] as? [[String: Any]])
        for c in cases {
            let name: String = c["name"] as? String ?? ""
            let f: [Double] = (c["view"] as? [NSNumber] ?? []).map(\.doubleValue)
            let view = Nearby.Frame(lat: f[0], lon: f[1], latDelta: f[2], lonDelta: f[3])
            let byHand: Bool = c["byHand"] as? Bool ?? false
            let heals: Int = c["heals"] as? Int ?? 0
            XCTAssertEqual(NearbyMapFit.needsHeal(view: view, points: pts, byHand: byHand, heals: heals), c["want"] as? Bool, name)
        }
    }

    func test_frame_showsYouAndEveryMarker() throws {
        let first: [String: Any] = try XCTUnwrap((v["markers"] as? [[String: Any]])?.first)
        let rows: [NearbyMapFit.Row] = (first["rows"] as? [[String: Any]] ?? []).map(row)
        let ms: [NearbyMapFit.Marker] = NearbyMapFit.markers(rows) { _, _ in nil }
        let f: Nearby.Frame = try XCTUnwrap(NearbyMapFit.frame(you: you, markers: ms, radius: 1600))
        XCTAssertTrue(NearbyMapFit.covers(f, ms.map(\.point) + [you]))
        // an unranked ("later") row counts as much as a ranked one: both are in the list
        XCTAssertFalse(NearbyMapFit.needsHeal(view: f, points: ms.map(\.point) + [you], byHand: false, heals: 0))
    }

    func test_frame_withoutRows_isTheStopsAround_orTheRadius() throws {
        let around = GeoPoint(lat: 51.62, lon: 5.55)
        let a: Nearby.Frame = try XCTUnwrap(NearbyMapFit.frame(you: you, markers: [], others: [around], radius: 1600))
        XCTAssertTrue(NearbyMapFit.covers(a, [around, you]))
        let b: Nearby.Frame = try XCTUnwrap(NearbyMapFit.frame(you: you, markers: [], radius: 1600))
        XCTAssertEqual(b.latDelta, 3200 / 111_320, accuracy: 1e-9)
        XCTAssertNil(NearbyMapFit.frame(you: nil, markers: [], radius: 1600))
    }

    func test_key_ignoresOrder_butNotPlaces() {
        let a = NearbyMapFit.Marker(id: "a", lat: 51.61, lon: 5.54)
        let b = NearbyMapFit.Marker(id: "b", lat: 51.62, lon: 5.55)
        let moved = NearbyMapFit.Marker(id: "b", lat: 51.63, lon: 5.55)
        XCTAssertEqual(NearbyMapFit.key([a, b]), NearbyMapFit.key([b, a]))
        XCTAssertNotEqual(NearbyMapFit.key([a, b]), NearbyMapFit.key([a, moved]))
    }

    func test_valid_rejectsNoPlace() {
        XCTAssertNil(NearbyMapFit.valid(nil, 5))
        XCTAssertNil(NearbyMapFit.valid(0, 0))
        XCTAssertNil(NearbyMapFit.valid(.nan, 5))
        XCTAssertNil(NearbyMapFit.valid(95, 5))
        XCTAssertNotNil(NearbyMapFit.valid(51.6, 5.5))
    }

    func test_wideBudget_waitsLonger_neverAsksTwice() {
        XCTAssertGreaterThan(Budget.wide.total, Budget.urgent.total)
        XCTAssertGreaterThan(Budget.wide.idle, Budget.urgent.idle)
        XCTAssertEqual(Budget.wide.retries, 0)
    }
}
