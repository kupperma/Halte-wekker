import XCTest

/// (0.43.5) The bus standing at the stop with you, and Keep looking with the screen off, against
/// docs/standing-with-vectors.json (the vectors Android checks too). The replay is the field log of 1 December.
final class StandingWithTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "standing-with-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/standing-with-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func num(_ o: Any?) -> Double? { (o as? NSNumber)?.doubleValue }
    private func point(_ o: Any?) -> GeoPoint? {
        guard let a = o as? [NSNumber], a.count == 2 else { return nil }
        return GeoPoint(lat: a[0].doubleValue, lon: a[1].doubleValue)
    }
    private func ride(_ o: Any?) -> StandingWith.Ride {
        let r: [String: Any] = o as? [String: Any] ?? [:]
        return StandingWith.Ride(id: r["id"] as? String ?? "", line: r["line"] as? String ?? "", departure: num(r["departure"]) ?? 0, stop: point(r["stop"]))
    }
    private func call(_ c: StandingWith.Call) -> String {
        switch c {
        case .none: return "none"
        case .probably: return "probably"
        case .start: return "start"
        }
    }

    private func play(_ c: [String: Any], name: String) {
        let r: StandingWith.Ride = ride(c["ride"])
        var s = StandingWith.State()
        s.declined = Set(c["declined"] as? [String] ?? [])
        for (i, l) in (c["looks"] as? [[String: Any]] ?? []).enumerated() {
            let look = StandingWith.Look(now: num(l["now"]) ?? 0, you: point(l["you"]) ?? GeoPoint(lat: 0, lon: 0), bus: point(l["bus"]),
                                         busAt: num(l["busAt"]), moving: l["moving"] as? Bool ?? false)
            let out = StandingWith.step(s, ride: r, look: look)
            s = out.state
            XCTAssertEqual(call(out.call), l["want"] as? String, "\(name) look \(i)")
        }
    }

    func test_vectors_replayOfTheFieldLog() throws {
        let r: [String: Any] = try XCTUnwrap(v["replay"] as? [String: Any])
        XCTAssertGreaterThan((r["looks"] as? [Any])?.count ?? 0, 20)
        play(r, name: r["name"] as? String ?? "replay")
    }

    func test_vectors_cases() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["cases"] as? [[String: Any]])
        for c in cases { play(c, name: c["name"] as? String ?? "") }
    }

    func test_vectors_fetchDue() throws {
        for c in try XCTUnwrap(v["fetchDue"] as? [[String: Any]]) {
            let deps: [Double] = (c["departures"] as? [NSNumber] ?? []).map(\.doubleValue)
            XCTAssertEqual(StandingWith.fetchDue(departures: deps, now: num(c["now"]) ?? 0, lastFetch: num(c["last"])), c["want"] as? Bool,
                           c["name"] as? String ?? "")
        }
    }

    func test_vectors_question() throws {
        for c in try XCTUnwrap(v["question"] as? [[String: Any]]) {
            XCTAssertEqual(StandingWith.question(line: c["line"] as? String ?? "", leaves: c["leaves"] as? String ?? ""), c["want"] as? String)
        }
    }

    func test_vectors_backgroundLook() throws {
        for c in try XCTUnwrap(v["backgroundLook"] as? [[String: Any]]) {
            let o = BackgroundLook.outcome(since: num(c["since"]) ?? 0, now: num(c["now"]) ?? 0, riding: c["riding"] as? Bool ?? false,
                                           stopTapped: c["stop"] as? Bool ?? false, watching: c["watching"] as? Bool ?? false)
            XCTAssertEqual(o.rawValue, c["want"] as? String, c["name"] as? String ?? "")
        }
        for c in try XCTUnwrap(v["offers"] as? [[String: Any]]) {
            XCTAssertEqual(BackgroundLook.offers(watching: c["watching"] as? Bool ?? false, riding: c["riding"] as? Bool ?? false,
                                                 looking: c["looking"] as? Bool ?? false), c["want"] as? Bool)
        }
    }
}
