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

    // MARK: (0.42.24) the rows' dots, cards and walk lines are drawn

    /// The view MapKit shows for a frame on a map of `w` × `h` points: its centre, and the spans of the side that
    /// needs the most room (it keeps the map's own shape).
    private func shown(_ f: Nearby.Frame, w: Double, h: Double) -> Nearby.Frame {
        func merc(_ lat: Double) -> Double { log(tan(.pi / 4 + lat * .pi / 360)) }
        let lonRad: Double = f.lonDelta * .pi / 180
        let latMerc: Double = merc(f.lat + f.latDelta / 2) - merc(f.lat - f.latDelta / 2)
        let perRadian: Double = min(w / lonRad, h / latMerc)
        let lonDelta: Double = w / perRadian * 180 / .pi
        return Nearby.Frame(lat: f.lat, lon: f.lon, latDelta: f.latDelta * (w / perRadian) / lonRad, lonDelta: lonDelta)
    }

    /// Breda, 16:53, going home: St.Ignatiusstraat (Fastest, a 3 min walk, about 250 m) and Breda station (22 min).
    private let breda = GeoPoint(lat: 51.5875, lon: 4.7790)
    private let bredaRows: [NearbyMapFit.Row] = [
        NearbyMapFit.Row(id: "st.ignatiusstraat", name: "Breda, St.Ignatiusstraat", lat: 51.5897, lon: 4.7792),
        NearbyMapFit.Row(id: "rail:breda", name: "Breda", lat: 51.6005, lon: 4.7797),
    ]
    /// The map on the nearby screen (402 × 382 points on an iPhone 17) and the cards' room on it (`cardBounds`).
    private let mapW = 402.0, mapH = 382.0
    private var cardRoom: NearbyCards.Rect { NearbyCards.Rect(x: 8, y: 54, w: mapW - 16, h: mapH - 30 - 54) }

    private func drawn(_ view: Nearby.Frame) -> (items: [NearbyCards.Item], placed: [NearbyCards.Placed], you: NearbyCards.Point?) {
        let ms: [NearbyMapFit.Marker] = NearbyMapFit.markers(bredaRows) { _, _ in nil }
        let items: [NearbyCards.Item] = ms.compactMap { m in
            NearbyMapFit.screen(m.point, view: view, width: mapW, height: mapH).map { NearbyCards.Item(id: m.id, at: $0, tagged: m.id == "st.ignatiusstraat") }
        }
        let you: NearbyCards.Point? = NearbyMapFit.screen(breda, view: view, width: mapW, height: mapH)
        return (items, NearbyCards.layout(items, bounds: cardRoom, you: you, dots: []), you)
    }

    func test_breda_fitted_bothRowsHaveTheirDotAndCard() throws {
        let ms: [NearbyMapFit.Marker] = NearbyMapFit.markers(bredaRows) { _, _ in nil }
        XCTAssertEqual(ms.map(\.id), ["st.ignatiusstraat", "rail:breda"])
        let f: Nearby.Frame = try XCTUnwrap(NearbyMapFit.frame(you: breda, markers: ms, radius: 1600))
        let d = drawn(shown(f, w: mapW, h: mapH))
        XCTAssertNotNil(d.you)
        XCTAssertEqual(d.items.count, 2, "both rows are on the screen")
        for i in d.items { XCTAssertTrue(cardRoom.contains(i.at), i.id) }
        XCTAssertEqual(d.placed.filter { $0.kind != .hidden }.map(\.id), ["st.ignatiusstraat", "rail:breda"])
        let why: String = NearbyMapFit.hiddenReason(rows: 2, markers: ms.count, onScreen: d.items.count, cards: 2, mapReady: true, sheetOpen: false)
        XCTAssertEqual(NearbyMapFit.logLine(rows: 2, markers: 2, cards: 2, hidden: why),
                       "nearby map · rows 2 · markers 2 · cards 2 · hidden reason none")
    }

    /// The map as the user saw it: about 1 km around you. St.Ignatiusstraat (250 m) is on it, with its card.
    func test_breda_atYou_theNearStopIsDrawn() {
        let view = Nearby.Frame(lat: breda.lat, lon: breda.lon, latDelta: 2000 / 111_320, lonDelta: 2000 / (111_320 * cos(breda.lat * .pi / 180)))
        let d = drawn(shown(view, w: mapW, h: mapH))
        let near: NearbyCards.Item? = d.items.first { $0.id == "st.ignatiusstraat" }
        XCTAssertNotNil(near)
        if let n = near, let y = d.you {
            XCTAssertLessThan(n.at.y, y.y, "north of you is up")
            XCTAssertGreaterThan(y.y - n.at.y, 20, "250 m is well apart from you on a 2 km map")
            XCTAssertTrue(cardRoom.contains(n.at))
        }
        XCTAssertTrue(d.placed.contains { $0.id == "st.ignatiusstraat" && $0.kind != .hidden })
    }

    func test_screen_northUp_eastRight_centreInTheMiddle() throws {
        let v = Nearby.Frame(lat: 51.6, lon: 5.5, latDelta: 0.02, lonDelta: 0.03)
        let c: NearbyCards.Point = try XCTUnwrap(NearbyMapFit.screen(GeoPoint(lat: 51.6, lon: 5.5), view: v, width: 400, height: 300))
        XCTAssertEqual(c.x, 200, accuracy: 1e-6)
        XCTAssertEqual(c.y, 150, accuracy: 1e-6)
        let e: NearbyCards.Point = try XCTUnwrap(NearbyMapFit.screen(GeoPoint(lat: 51.6, lon: 5.515), view: v, width: 400, height: 300))
        XCTAssertEqual(e.x, 400, accuracy: 1e-6, "half the span east is the right edge")
        let n: NearbyCards.Point = try XCTUnwrap(NearbyMapFit.screen(GeoPoint(lat: 51.605, lon: 5.5), view: v, width: 400, height: 300))
        XCTAssertLessThan(n.y, 150)
        XCTAssertNil(NearbyMapFit.screen(GeoPoint(lat: 51.6, lon: 5.5), view: v, width: 0, height: 300))
        XCTAssertNil(NearbyMapFit.screen(GeoPoint(lat: 51.6, lon: 5.5), view: Nearby.Frame(lat: 51.6, lon: 5.5, latDelta: 0, lonDelta: 0), width: 400, height: 300))
        XCTAssertNil(NearbyMapFit.screen(GeoPoint(lat: 0, lon: 0), view: v, width: 400, height: 300))
    }

    func test_hiddenReason_saysWhatIsMissing() {
        XCTAssertEqual(NearbyMapFit.hiddenReason(rows: 0, markers: 0, onScreen: 0, cards: 0, mapReady: true, sheetOpen: false), "no rows")
        XCTAssertEqual(NearbyMapFit.hiddenReason(rows: 2, markers: 2, onScreen: 0, cards: 0, mapReady: false, sheetOpen: false), "map not ready")
        XCTAssertEqual(NearbyMapFit.hiddenReason(rows: 2, markers: 1, onScreen: 1, cards: 1, mapReady: true, sheetOpen: false), "no place for 1")
        XCTAssertEqual(NearbyMapFit.hiddenReason(rows: 2, markers: 2, onScreen: 1, cards: 1, mapReady: true, sheetOpen: false), "1 off the map")
        XCTAssertEqual(NearbyMapFit.hiddenReason(rows: 3, markers: 3, onScreen: 3, cards: 2, mapReady: true, sheetOpen: false), "no room for 1")
        XCTAssertEqual(NearbyMapFit.hiddenReason(rows: 2, markers: 2, onScreen: 2, cards: 0, mapReady: true, sheetOpen: true), "a stop is open")
    }

    // MARK: (0.42.27) room for the cards

    func test_padded_growsSoTheFrameFitsInsideTheInsets_middleInTheMiddle() {
        let f = Nearby.Frame(lat: 51.6, lon: 5.5, latDelta: 0.01, lonDelta: 0.02)
        let i = NearbyMapFit.Insets(top: 96, left: 36, bottom: 56, right: 36)
        let p: Nearby.Frame = NearbyMapFit.padded(f, width: 390, height: 365, insets: i)
        XCTAssertEqual(p.lonDelta, 0.02 * 390 / 318, accuracy: 1e-12)
        XCTAssertEqual(p.latDelta, 0.01 * 365 / 213, accuracy: 1e-12)
        XCTAssertEqual(p.lon, 5.5, accuracy: 1e-12, "left and right alike")
        XCTAssertGreaterThan(p.lat, 51.6, "more room on top: the view's middle goes north")
        XCTAssertEqual(NearbyMapFit.padded(f, width: 100, height: 100, insets: i), f, "no room: as it was")
    }
}
