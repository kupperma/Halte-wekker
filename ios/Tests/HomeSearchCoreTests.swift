import XCTest

/// (0.53.0) The home's chips, the last way home, the minutes' colour and search's order, against
/// docs/home-search-vectors.json (the vectors Android checks too).
final class HomeSearchCoreTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "home-search-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/home-search-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func cases(_ part: String) throws -> [[String: Any]] {
        let p: [String: Any] = try XCTUnwrap(v[part] as? [String: Any])
        return try XCTUnwrap(p["cases"] as? [[String: Any]])
    }

    private func int(_ x: Any?) -> Int? { (x as? NSNumber)?.intValue }
    private func dbl(_ x: Any?) -> Double? { (x as? NSNumber)?.doubleValue }

    func test_chips() throws {
        let p: [String: Any] = try XCTUnwrap(v["chips"] as? [String: Any])
        XCTAssertEqual(int(p["calendarWindow"]), HomeSearchCore.calendarWindow)
        let all = try cases("chips")
        XCTAssertGreaterThan(all.count, 15)
        for c in all {
            let name: String = c["name"] as? String ?? ""
            let raw: [[String: String]] = try XCTUnwrap(c["places"] as? [[String: String]], name)
            let places: [HomeSearchCore.ChipPlace] = raw.map { HomeSearchCore.ChipPlace(id: $0["id"] ?? "", kind: $0["kind"] ?? "") }
            let calRaw: [String: Any] = c["calendar"] as? [String: Any] ?? [:]
            var cal: [String: Int] = [:]
            for (k, x) in calRaw { cal[k] = int(x) }
            let got: [String] = HomeSearchCore.rank(places, at: c["at"] as? String, calendar: cal, recents: c["recents"] as? [String] ?? [],
                                                    minuteOfDay: int(c["minuteOfDay"]) ?? 0, weekend: c["weekend"] as? Bool ?? false,
                                                    previous: c["previous"] as? [String])
            XCTAssertEqual(got, c["want"] as? [String], name)
        }
    }

    func test_eta() throws {
        let all: [[String: Any]] = try XCTUnwrap(v["eta"] as? [[String: Any]])
        XCTAssertGreaterThan(all.count, 5)
        for c in all {
            let n: String = c["name"] as? String ?? ""
            let m: Int? = int(c["minutes"])
            XCTAssertEqual(HomeSearchCore.chipLabel(n, minutes: m), c["label"] as? String)
            XCTAssertEqual(HomeSearchCore.chipSpoken(n, minutes: m, selected: false), c["spokenSuggested"] as? String)
            XCTAssertEqual(HomeSearchCore.chipSpoken(n, minutes: m, selected: true), c["spokenSelected"] as? String)
        }
    }

    func test_lastHome() throws {
        let p: [String: Any] = try XCTUnwrap(v["lastHome"] as? [String: Any])
        XCTAssertEqual(dbl(p["showFrom"]), HomeSearchCore.lastHomeShowFrom)
        XCTAssertEqual(dbl(p["urgentFrom"]), HomeSearchCore.lastHomeUrgentFrom)
        for c in try cases("lastHome") {
            let got = HomeSearchCore.lastHome(now: dbl(c["now"]) ?? 0, leave: dbl(c["leave"]))
            XCTAssertEqual(got.rawValue, c["want"] as? String, c["name"] as? String ?? "")
        }
    }

    func test_minutes() throws {
        let p: [String: Any] = try XCTUnwrap(v["minutes"] as? [String: Any])
        XCTAssertEqual(int(p["liveMax"]), HomeSearchCore.liveMax)
        for c in try cases("minutes") {
            XCTAssertEqual(HomeSearchCore.minutesTone(int(c["minutes"])).rawValue, c["want"] as? String, "\(String(describing: c["minutes"]))")
        }
    }

    func test_search() throws {
        let p: [String: Any] = try XCTUnwrap(v["search"] as? [String: Any])
        XCTAssertEqual(int(p["minQuery"]), HomeSearchCore.minQuery)
        for c in try cases("search") {
            let name: String = c["name"] as? String ?? ""
            let saved: [HomeSearchCore.Saved] = (c["saved"] as? [[String: String]] ?? []).map { HomeSearchCore.Saved(id: $0["id"] ?? "", name: $0["name"] ?? "") }
            let hits: [HomeSearchCore.Hit] = (c["hits"] as? [[String: String]] ?? []).map {
                HomeSearchCore.Hit(id: $0["id"] ?? "", name: $0["name"] ?? "", kind: $0["kind"] ?? "")
            }
            XCTAssertEqual(HomeSearchCore.order(query: c["query"] as? String ?? "", saved: saved, hits: hits), c["want"] as? [String], name)
        }
    }
}
