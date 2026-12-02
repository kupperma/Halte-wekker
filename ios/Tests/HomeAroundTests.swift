import XCTest

/// (0.52.2) Trips home's follow-me at start, the stops' cards, and the departures card's height, against
/// docs/home-around-vectors.json (Android checks the follow and pick parts too).
final class HomeAroundTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "home-around-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/home-around-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func num(_ a: Any?) -> Double? { (a as? NSNumber)?.doubleValue }

    func test_follow() throws {
        let f = try XCTUnwrap(v["follow"] as? [String: Any])
        XCTAssertEqual(num(f["longGap"]), HomeFollow.longGap)
        XCTAssertEqual(num(f["settle"]), HomeFollow.settle)
        XCTAssertEqual(num(f["reachCap"]), HomeFollow.reachCap)
        let start = try XCTUnwrap(f["start"] as? [[String: Any]])
        XCTAssertGreaterThan(start.count, 8)
        for c in start {
            let n = c["name"] as? String ?? ""
            let got = HomeFollow.atStart(allowed: c["allowed"] as? Bool ?? false, cold: c["cold"] as? Bool ?? false,
                                         awayFor: num(c["awayFor"]), wasFollowing: c["wasFollowing"] as? Bool ?? false,
                                         riding: c["riding"] as? Bool ?? false)
            XCTAssertEqual(got, c["want"] as? Bool, n)
        }
        for c in try XCTUnwrap(f["settling"] as? [[String: Any]]) {
            let got = HomeFollow.settling(since: num(c["since"]) ?? 0, reached: c["reached"] as? Bool ?? false)
            XCTAssertEqual(got, c["want"] as? Bool, c["name"] as? String ?? "")
        }
    }

    func test_pick() throws {
        let p = try XCTUnwrap(v["pick"] as? [String: Any])
        XCTAssertEqual(num(p["soonWindow"]), NearCardPick.soonWindow)
        XCTAssertEqual(num(p["staleMetres"]), NearCardPick.staleMetres)
        let cases = try XCTUnwrap(p["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 5)
        for c in cases {
            let stops: [NearCardPick.Stop] = (c["stops"] as? [[String: Any]] ?? []).map {
                NearCardPick.Stop(id: $0["id"] as? String ?? "", first: num($0["first"]))
            }
            XCTAssertEqual(NearCardPick.order(stops, max: c["max"] as? Int ?? 3), c["want"] as? [String], c["name"] as? String ?? "")
        }
        for c in try XCTUnwrap(p["stale"] as? [[String: Any]]) {
            XCTAssertEqual(NearCardPick.stale(nearestMetres: num(c["nearest"])), c["want"] as? Bool, c["name"] as? String ?? "")
        }
    }

    private func state(_ o: Any?) throws -> AroundSheet.State {
        let d = try XCTUnwrap(o as? [String: String])
        return AroundSheet.State(detent: try XCTUnwrap(AroundSheet.Detent(rawValue: d["detent"] ?? "")),
                               restore: try XCTUnwrap(AroundSheet.Detent(rawValue: d["restore"] ?? "")))
    }

    func test_sheet() throws {
        let s = try XCTUnwrap(v["sheet"] as? [String: Any])
        XCTAssertEqual(num(s["threshold"]), AroundSheet.threshold)
        XCTAssertEqual(num(s["far"]), AroundSheet.far)
        let rows = try XCTUnwrap(s["rows"] as? [String: Int])
        let controls = try XCTUnwrap(s["controls"] as? [String: Bool])
        for d in AroundSheet.Detent.allCases {
            XCTAssertEqual(rows[d.rawValue], AroundSheet.rows(d), d.rawValue)
            XCTAssertEqual(controls[d.rawValue], AroundSheet.showsControls(d), d.rawValue)
        }
        let cases = try XCTUnwrap(s["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 10)
        for c in cases {
            let n = c["name"] as? String ?? ""
            var st = try state(c["start"])
            for a in c["do"] as? [[String: Any]] ?? [] {
                if a["tap"] != nil { st = AroundSheet.tap(st) }
                else if let t = num(a["drag"]) { st = AroundSheet.drag(st, translation: t, predicted: num(a["predicted"]) ?? t) }
                else { XCTFail("unknown action in \(n)") }
            }
            XCTAssertEqual(st, try state(c["want"]), n)
        }
    }

    func test_rubber() {
        XCTAssertEqual(AroundSheet.rubber(100, detent: .medium), 100)
        XCTAssertLessThan(AroundSheet.rubber(100, detent: .collapsed), 100)
        XCTAssertGreaterThan(AroundSheet.rubber(-100, detent: .large), -100)
        XCTAssertLessThan(AroundSheet.rubber(-100, detent: .medium), 0)
    }
}

extension HomeAroundTests {
    private func seen(_ o: Any?) -> DockSong.Seen? {
        guard let d = o as? [String: Any] else { return nil }
        return DockSong.Seen(title: d["title"] as? String ?? "", artist: d["artist"] as? String ?? "", playing: d["playing"] as? Bool ?? false,
                             age: (d["age"] as? NSNumber)?.doubleValue)
    }

    func test_dockSong() throws {
        let url = Bundle(for: Self.self).url(forResource: "home-around-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/home-around-vectors.json")
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let s = try XCTUnwrap(all["dockSong"] as? [String: Any])
        XCTAssertEqual((s["maxAge"] as? NSNumber)?.doubleValue, DockSong.maxAge)
        let cases = try XCTUnwrap(s["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 6)
        for c in cases {
            let n = c["name"] as? String ?? ""
            let got = DockSong.pick(player: seen(c["player"]), shared: seen(c["shared"]))
            if let w = c["want"] as? [String: String] {
                XCTAssertEqual(got?.title, w["title"], n)
                XCTAssertEqual(got?.artist, w["artist"], n)
                XCTAssertEqual(got?.from, w["from"], n)
                XCTAssertEqual(got?.line, w["line"], n)
            } else {
                XCTAssertNil(got, n)
            }
        }
    }
}
