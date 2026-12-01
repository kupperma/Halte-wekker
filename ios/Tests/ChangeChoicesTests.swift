import XCTest

/// (0.45.2) The change list from every stop letter, ranked by when you get there, and the quiet "Faster:"
/// (`ChangeChoices`), against docs/change-choices-vectors.json (Android checks the same vectors). The field case:
/// 's-Hertogenbosch, 2026-12-01 18:53, the 306 21 min late and the 158 at 19:00 listed but not faster.
final class ChangeChoicesTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "change-choices-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/change-choices-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func n(_ c: [String: Any], _ k: String) -> Double? { (c[k] as? NSNumber)?.doubleValue }

    private func options(_ c: [String: Any]) -> [ChangeChoices.Option] {
        let list: [[String: Any]] = c["options"] as? [[String: Any]] ?? []
        return list.map { o in
            let dep: Double = n(o, "departure") ?? 0
            return ChangeChoices.Option(tripId: o["tripId"] as? String ?? "", line: o["line"] as? String ?? "",
                                        letter: o["letter"] as? String ?? "", stop: o["stop"] as? String ?? "",
                                        departure: dep, scheduled: n(o, "scheduled") ?? dep, live: true, cancelled: o["cancelled"] as? Bool ?? false,
                                        arrival: n(o, "arrival") ?? 0, walk: n(o, "walk") ?? 0, origin: o["origin"] as? Bool ?? false)
        }
    }

    func test_constants() {
        XCTAssertEqual(n(v, "gain"), ChangeChoices.gain)
        XCTAssertEqual(n(v, "spare"), ChangeChoices.spare)
        XCTAssertEqual(n(v, "radius"), ChangeChoices.radius)
        XCTAssertEqual(n(v, "detour"), ChangeChoices.detour)
    }

    func test_rank() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["rank"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(cases.count, 5)
        for c in cases {
            let got: [String] = ChangeChoices.rank(options(c), now: n(c, "now") ?? 0).map(\.tripId)
            XCTAssertEqual(got, c["expect"] as? [String] ?? [], c["name"] as? String ?? "")
        }
    }

    func test_faster() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["faster"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(cases.count, 10)
        for c in cases {
            let name: String = c["name"] as? String ?? ""
            let f = ChangeChoices.faster(options(c), planned: c["planned"] as? String ?? "", plannedArrival: n(c, "plannedArrival"),
                                         now: n(c, "now") ?? 0)
            XCTAssertEqual(f?.option.tripId, c["expect"] as? String, name)
            if let s = c["sooner"] as? Int { XCTAssertEqual(f?.sooner, s, name) }
        }
    }

    func test_reach() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["reach"] as? [[String: Any]])
        for c in cases {
            let calls: [ChangeChoices.Call] = (c["calls"] as? [[String: Any]] ?? []).map { k in
                ChangeChoices.Call(stopId: k["stopId"] as? String ?? "", lat: n(k, "lat") ?? 0, lon: n(k, "lon") ?? 0, arrival: n(k, "arrival"))
            }
            let got = ChangeChoices.reach(calls, ids: c["ids"] as? [String] ?? [], at: GeoPoint(lat: n(c, "lat") ?? 0, lon: n(c, "lon") ?? 0))
            XCTAssertEqual(got, n(c, "expect"), c["name"] as? String ?? "")
        }
    }

    func test_walk() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["walk"] as? [[String: Any]])
        for c in cases {
            XCTAssertEqual(ChangeChoices.walkSeconds(metres: n(c, "metres") ?? 0, speed: n(c, "speed") ?? 0), n(c, "expect"), "\(c)")
        }
    }

    func test_text() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["text"] as? [[String: Any]])
        for c in cases {
            let s = ChangeChoices.text(line: c["line"] as? String ?? "", letter: c["letter"] as? String ?? "", stop: c["stop"] as? String ?? "",
                                       departure: c["dep"] as? String ?? "", dest: c["dest"] as? String ?? "", arrival: c["arr"] as? String ?? "")
            XCTAssertEqual(s, c["expect"] as? String)
        }
    }
}
