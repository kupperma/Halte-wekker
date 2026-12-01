import XCTest

/// (0.43.2) Starting the ride by itself sooner, on the one you're on (`BoardStart`): a stop near with more legs after
/// it, the way it watched, the planned bus by its route; against docs/board-start-vectors.json (Android checks the same).
final class BoardStartTests: XCTestCase {
    private var v: [String: Any] = [:]
    private let t0 = Date(timeIntervalSince1970: 8_000_000)

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "board-start-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/board-start-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func point(_ a: Any?) throws -> GeoPoint {
        let n: [Double] = try XCTUnwrap(a as? [Double])
        return GeoPoint(lat: n[0], lon: n[1])
    }

    private func fixes(_ c: [String: Any]) throws -> [Fix] {
        let list: [[Double]] = try XCTUnwrap(c["fixes"] as? [[Double]])
        return list.map { n in
            Fix(t: t0.addingTimeInterval(n[0]), p: GeoPoint(lat: n[1], lon: n[2]), accuracy: n[3], speed: n[4], course: -1)
        }
    }

    private func num(_ c: [String: Any], _ k: String) -> Double { c[k] as? Double ?? 0 }
    private func name(_ c: [String: Any]) -> String { c["name"] as? String ?? "" }

    func test_refuses() throws {
        let list = try XCTUnwrap(v["refuses"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(list.count, 5)
        for c in list {
            let d: Double? = c["stopMetres"] as? Double
            let legs: Int = c["legsLeft"] as? Int ?? 1
            let moving: Bool = c["movingNow"] as? Bool ?? false
            let got: Bool = BoardStart.refuses(stopMetres: d, accuracy: num(c, "accuracy"), legsLeft: legs, movingNow: moving)
            XCTAssertEqual(got, c["expect"] as? Bool, name(c))
        }
    }

    func test_movingNow() throws {
        let list = try XCTUnwrap(v["movingNow"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let got: Bool = BoardStart.movingNow(try fixes(c), now: t0.addingTimeInterval(num(c, "now")))
            XCTAssertEqual(got, c["expect"] as? Bool, name(c))
        }
    }

    func test_way() throws {
        let list = try XCTUnwrap(v["way"] as? [[String: Any]])
        for c in list {
            let id: String = try XCTUnwrap(c["tripId"] as? String)
            let screen: [String] = c["onScreen"] as? [String] ?? []
            let got: String? = BoardStart.way(id, onScreen: screen, watched: c["watched"] as? String) { $0 }
            XCTAssertEqual(got, c["expect"] as? String, name(c))
        }
    }

    func test_onRoute() throws {
        let list = try XCTUnwrap(v["onRoute"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(list.count, 10)
        for c in list {
            let stops: [GeoPoint] = try XCTUnwrap(c["stops"] as? [Any]).map { try point($0) }
            let started: GeoPoint? = c["started"] is NSNull ? nil : try point(c["started"])
            let r: BoardStart.Route = BoardStart.onRoute(stops: stops, from: try point(c["from"]),
                                                         departure: t0.addingTimeInterval(num(c, "departure")), started: started,
                                                         fixes: try fixes(c), now: t0.addingTimeInterval(num(c, "now")))
            XCTAssertEqual(r.fits, c["expect"] as? Bool, name(c))
            XCTAssertEqual(r.why, c["why"] as? String, name(c))
        }
    }

    func test_gpsSure() {
        XCTAssertEqual(num(v, "gpsSure"), WaitStart.gpsSure)
    }

    func test_needed() throws {
        let list = try XCTUnwrap(v["needed"] as? [[String: Any]])
        let rules = WaitStart.Rules(oneLook: 100, close: 30)
        for c in list {
            var k = WaitStart.Candidate(id: "a", label: "305·0001", line: "305", cost: num(c, "cost"))
            k.planned = c["planned"] as? Bool ?? false
            k.plannedLine = c["plannedLine"] as? Bool ?? false
            k.byRoute = c["byRoute"] as? Bool ?? false
            k.gpsAge = num(c, "gpsAge")
            XCTAssertEqual(WaitStart.needed(k, rules: rules), c["expect"] as? Int, name(c))
        }
    }

    /// A late bus without its own GPS, replayed look by look (6 s apart) through `WaitStart.step` as the planned one by
    /// its route: it starts on the third look, never while you stand.
    func test_routeCandidateStartsOnTheThirdLook() {
        let rules = WaitStart.Rules(oneLook: 100, close: 30)
        var k = WaitStart.Candidate(id: "p", label: "305·0001", line: "305", cost: 130)
        k.planned = true; k.plannedLine = true; k.reaches = true; k.byRoute = true
        var s = WaitStart.State()
        let fast = WaitStart.Moving(seconds: 34, speed: 11)
        var calls: [WaitStart.Call] = []
        for _ in 0..<3 {
            let o = WaitStart.step(s, moving: fast, motion: .none, candidates: [k], rules: rules)
            s = o.state
            calls.append(o.call)
        }
        XCTAssertEqual(calls.last, .start("p"))
        XCTAssertEqual(calls.first, .hold("seen 1 of 3 looks"))
        let still = WaitStart.step(s, moving: WaitStart.Moving(seconds: 0, speed: 0), motion: .none, candidates: [k], rules: rules)
        XCTAssertEqual(still.call, .hold("standing"))
    }
}
