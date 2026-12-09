import XCTest

/// My stop (2026-12-09 field report: "Ignatiusstraat is my stop"), against docs/my-stop-vectors.json (Android's
/// `MyStopTest` reads the same): the stops offered near School, getting off at yours when it's at most 2 min later,
/// the destination card's words and the field log's line.
final class MyStopTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "my-stop-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/my-stop-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private static func num(_ o: Any?) -> Double? { (o as? NSNumber)?.doubleValue }
    private static func int(_ o: Any?) -> Int? { (o as? NSNumber)?.intValue }
    private static func point(_ o: Any?) -> GeoPoint {
        let m = o as? [String: Any] ?? [:]
        return GeoPoint(lat: num(m["lat"]) ?? 0, lon: num(m["lon"]) ?? 0)
    }
    private static func stop(_ o: Any?) -> MyStop.Stop {
        let m = o as? [String: Any] ?? [:]
        return MyStop.Stop(name: m["name"] as? String ?? "", ids: m["ids"] as? [String] ?? [], lat: num(m["lat"]) ?? 0, lon: num(m["lon"]) ?? 0)
    }
    private static func calls(_ o: Any?) -> [HomeAlight.Call] {
        (o as? [[String: Any]] ?? []).map { c in
            HomeAlight.Call(id: c["id"] as? String ?? "", name: c["name"] as? String ?? "", point: point(c),
                            arrival: num(c["arrival"]).map { Date(timeIntervalSince1970: $0) })
        }
    }

    func test_constants() {
        XCTAssertEqual(MyStop.near, Self.num(v["near"]))
        XCTAssertEqual(MyStop.slack, Self.num(v["slack"]))
        XCTAssertEqual(MyStop.keepWithin, Self.num(v["keepWithin"]))
        XCTAssertEqual(MyStop.sameStop, Self.num(v["sameStop"]))
        XCTAssertEqual(HomeAlight.streets, Self.num(v["streets"]))
        XCTAssertEqual(MyStop.most, Self.int(v["most"]))
    }

    /// Near BUas: St.Ignatiusstraat first (both its platforms), then Nassausingel, within about 600 m.
    func test_offers() throws {
        let o = try XCTUnwrap(v["offers"] as? [String: Any])
        let stops: [MyStop.Near] = (o["stops"] as? [[String: Any]] ?? []).map { s in
            MyStop.Near(id: s["id"] as? String ?? "", name: s["name"] as? String ?? "", lat: Self.num(s["lat"]) ?? 0, lon: Self.num(s["lon"]) ?? 0)
        }
        let got: [MyStop.Offer] = MyStop.offers(stops, place: Self.point(o["place"]), speed: Self.num(o["speed"]) ?? 1.2)
        let want: [MyStop.Offer] = (o["want"] as? [[String: Any]] ?? []).map { w in
            MyStop.Offer(stop: Self.stop(w["stop"]), metres: Self.int(w["metres"]) ?? -1, walk: Self.int(w["walk"]) ?? -1)
        }
        XCTAssertEqual(got, want)
        XCTAssertEqual(got.first?.stop.name, "Breda, St.Ignatiusstraat")
    }

    func test_pick() throws {
        let shared: [HomeAlight.Call] = Self.calls(v["calls"])
        for c in try XCTUnwrap(v["pick"] as? [[String: Any]]) {
            let name: String = c["name"] as? String ?? ""
            let calls: [HomeAlight.Call] = c["calls"] != nil ? Self.calls(c["calls"]) : shared
            let got = MyStop.pick(calls: calls, from: Self.int(c["from"]) ?? -1, plannerTo: Self.int(c["plannerTo"]) ?? -1,
                                  stop: Self.stop(c["stop"]), place: Self.point(c["place"]), speed: Self.num(c["speed"]) ?? 1.2,
                                  plannerEnd: Date(timeIntervalSince1970: Self.num(c["plannerEnd"]) ?? 0),
                                  latest: Self.num(c["latest"]).map { Date(timeIntervalSince1970: $0) })
            if let w = c["want"] as? [String: Any] {
                XCTAssertEqual(got?.index, Self.int(w["index"]), name)
                XCTAssertEqual(got?.end.timeIntervalSince1970, Self.num(w["end"]), name)
            } else {
                XCTAssertNil(got, name)
            }
        }
    }

    func test_isMine() throws {
        let m = try XCTUnwrap(v["isMine"] as? [String: Any])
        let s: MyStop.Stop = Self.stop(m["stop"])
        for c in m["cases"] as? [[String: Any]] ?? [] {
            let call = c["call"] as? [String: Any] ?? [:]
            XCTAssertEqual(MyStop.isMine(id: call["id"] as? String ?? "", name: call["name"] as? String ?? "", point: Self.point(call), s),
                           c["want"] as? Bool, "\(call)")
        }
    }

    func test_card() {
        for c in v["card"] as? [[String: Any]] ?? [] {
            let w = MyStop.card(place: c["place"] as? String, stop: c["stop"] as? String ?? "", walk: Self.int(c["walk"]) ?? 0)
            XCTAssertEqual(w.title, c["title"] as? String)
            XCTAssertEqual(w.sub, c["sub"] as? String)
            XCTAssertEqual(w.line, c["line"] as? String)
        }
        XCTAssertEqual(MyStop.card(place: "BUas", stop: "Breda, St.Ignatiusstraat", walk: 3).line, "BUas · get off at St.Ignatiusstraat · 3 min walk")
    }

    func test_short() {
        for c in v["short"] as? [[String: Any]] ?? [] {
            XCTAssertEqual(MyStop.short(c["in"] as? String ?? ""), c["out"] as? String)
        }
    }

    private func places(_ o: Any?) -> [(name: String, point: GeoPoint)] {
        (o as? [[String: Any]] ?? []).map { (name: $0["name"] as? String ?? "", point: Self.point($0)) }
    }

    func test_placeAtAndLog() throws {
        let pa = try XCTUnwrap(v["placeAt"] as? [String: Any])
        let ps = places(pa["places"])
        for c in pa["cases"] as? [[String: Any]] ?? [] {
            XCTAssertEqual(MyStop.placeAt(Self.point(c["stop"]), places: ps)?.name, c["want"] as? String)
        }
        let lg = try XCTUnwrap(v["log"] as? [String: Any])
        let lp = places(lg["places"])
        for c in lg["cases"] as? [[String: Any]] ?? [] {
            let line: String = MyStop.logLine(stop: c["stop"] as? String ?? "", at: Self.point(c["at"]), places: lp)
            XCTAssertEqual(line, c["want"] as? String)
            XCTAssertFalse(line.contains("51."), "no coordinates in the log")
        }
        for c in v["switch"] as? [[String: Any]] ?? [] {
            XCTAssertEqual(MyStop.switchLine(stop: c["stop"] as? String ?? "", walk: Self.int(c["walk"]) ?? 0, was: c["was"] as? String ?? ""),
                           c["want"] as? String)
        }
    }

    func test_usable() {
        for c in v["usable"] as? [[String: Any]] ?? [] {
            let s = Self.stop(c["stop"])
            XCTAssertEqual(MyStop.usable(s, place: Self.point(c["place"])) != nil, c["want"] as? Bool)
        }
        XCTAssertNil(MyStop.usable(nil, place: GeoPoint(lat: 51.59, lon: 4.79)))
    }

    /// A saved School with its stop reads back; one saved before (no stop) still reads.
    func test_savedPlaceKeepsItsStop() throws {
        var s = SavedPlace(id: "school", name: "BUas", kind: .school, lat: 51.59019, lon: 4.79427)
        s.myStop = MyStop.Stop(name: "Breda, St.Ignatiusstraat", ids: ["nl-OpenOV_4268125", "nl-OpenOV_4268175"], lat: 51.591038, lon: 4.795387)
        let back = try JSONDecoder().decode(SavedPlace.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
        let old = try JSONDecoder().decode(SavedPlace.self, from: Data(#"{"id":"school","name":"BUas","kind":"school","lat":51.5907,"lon":4.7932}"#.utf8))
        XCTAssertNil(old.myStop)
        // nothing new in a place without one (older versions read it as before)
        let plain = String(decoding: try JSONEncoder().encode(old), as: UTF8.self)
        XCTAssertFalse(plain.contains("myStop"))
    }
}
