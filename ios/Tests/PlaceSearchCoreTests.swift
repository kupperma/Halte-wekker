import XCTest

/// (0.54.4) The place search against docs/place-search-vectors.json (the vectors Android checks too). The KW1C field case:
/// both the Veghel and the 's-Hertogenbosch campus show, nearest first, and "KW1C Veghel" leaves the Veghel one.
final class PlaceSearchCoreTests: XCTestCase {
    private typealias C = PlaceSearchCore.Candidate
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "place-search-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/place-search-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private static func num(_ o: Any?) -> Double { (o as? NSNumber)?.doubleValue ?? 0 }

    private static func cand(_ o: [String: Any]) -> C {
        C(id: o["id"] as? String ?? "", name: o["name"] as? String ?? "", town: o["town"] as? String ?? "",
          area: o["area"] as? String ?? "", street: o["street"] as? String ?? "", lat: num(o["lat"]), lon: num(o["lon"]),
          kind: o["kind"] as? String ?? "place", country: o["country"] as? String ?? "")
    }

    private func list(_ k: String) -> [C] { (v[k] as? [[String: Any]] ?? []).map(Self.cand) }
    private func cases(_ k: String) throws -> [[String: Any]] { try XCTUnwrap(v[k] as? [[String: Any]], k) }
    private var aliases: [[String]] { v["aliases"] as? [[String]] ?? [] }

    func test_words() throws {
        for c in try cases("words") {
            XCTAssertEqual(PlaceSearchCore.words(c["in"] as? String ?? ""), c["want"] as? [String], c["in"] as? String ?? "")
        }
    }

    func test_queries() throws {
        for c in try cases("queries") {
            let q: String = c["q"] as? String ?? ""
            XCTAssertEqual(PlaceSearchCore.queries(q, aliases: aliases), c["want"] as? [String], q)
        }
    }

    func test_towns() throws {
        for c in try cases("towns") {
            let areas: [PlaceSearchCore.Area] = (c["areas"] as? [[String: Any]] ?? []).map { a in
                PlaceSearchCore.Area(name: a["name"] as? String ?? "", level: Self.num(a["adminLevel"]), isDefault: a["default"] as? Bool ?? false)
            }
            let want: [String: String] = c["want"] as? [String: String] ?? [:]
            let got = PlaceSearchCore.town(areas)
            XCTAssertEqual(got.town, want["town"])
            XCTAssertEqual(got.area, want["area"])
        }
    }

    func test_dedupe_keeps_same_name_far_apart() throws {
        for c in try cases("dedupe") {
            let input: [C] = (c["in"] as? [[String: Any]] ?? []).map(Self.cand)
            let want: [C] = (c["want"] as? [[String: Any]] ?? []).map(Self.cand)
            XCTAssertEqual(PlaceSearchCore.dedupe(input), want)
        }
    }

    func test_rank() throws {
        let sets: [String: [C]] = ["kw1c": list("kw1c"), "kw1c+kw1cVeghel": list("kw1cVeghel") + list("kw1c"),
                                   "sintLucas": list("sintLucas")]
        for c in try cases("rank") {
            let name: String = c["name"] as? String ?? ""
            let set: [C] = sets[c["set"] as? String ?? ""] ?? []
            let n: [Double]? = c["near"] as? [Double]
            let near: (lat: Double, lon: Double)? = n.map { (lat: $0[0], lon: $0[1]) }
            let got: [C] = PlaceSearchCore.rank(c["q"] as? String ?? "", set, near: near, aliases: aliases, limit: Int(Self.num(c["limit"])))
            XCTAssertEqual(got.map(\.id), c["want"] as? [String], name)
            XCTAssertEqual(got.map(PlaceSearchCore.sub), c["subs"] as? [String], name)
        }
    }

    func test_kw1c_both_campuses() throws {
        let got: [C] = PlaceSearchCore.rank("Koning Willem I College", list("kw1c"), near: nil, aliases: aliases)
        let towns: [String] = got.map(\.town)
        XCTAssertTrue(towns.contains("Veghel"))
        XCTAssertTrue(towns.contains("'s-Hertogenbosch"))
        let home: [C] = PlaceSearchCore.rank("Koning Willem I College", list("kw1c"), near: (lat: 51.6155, lon: 5.5440), aliases: aliases)
        XCTAssertEqual(home.first?.town, "Veghel")
    }

    func test_places_first() throws {
        let stops: [C] = list("kw1cVeghel").filter { $0.kind == "stop" }
        let places: [C] = (list("kw1c") + list("kw1cVeghel")).filter { $0.kind != "stop" }
        for c in try cases("placesFirst") {
            let q: String = c["q"] as? String ?? ""
            XCTAssertEqual(PlaceSearchCore.placesFirst(q, stops: stops, places: places, aliases: aliases), c["want"] as? Bool, q)
        }
    }

    func test_subs() throws {
        for c in try cases("subs") {
            let x: C = Self.cand(c["c"] as? [String: Any] ?? [:])
            XCTAssertEqual(PlaceSearchCore.sub(x), c["want"] as? String, x.name)
        }
    }

    func test_reverse_street() throws {
        let r: [String: Any] = try XCTUnwrap(v["reverse"] as? [String: Any])
        let set: [C] = (r["set"] as? [[String: Any]] ?? []).map(Self.cand)
        for c in r["cases"] as? [[String: Any]] ?? [] {
            XCTAssertEqual(PlaceSearchCore.streetNear(set, lat: Self.num(c["lat"]), lon: Self.num(c["lon"])), c["want"] as? String)
        }
    }
}
