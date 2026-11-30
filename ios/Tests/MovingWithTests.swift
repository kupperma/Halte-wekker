import XCTest

/// (0.42.25) What moves with you by its own GPS when your fixes are too rough for the matcher (`MovingWith`), against
/// docs/moving-with-vectors.json (the vectors Android checks too), and the replay of the 30 November wait on a train:
/// a start within a minute once NS's positions are in.
final class MovingWithTests: XCTestCase {
    private var v: [String: Any] = [:]
    private let t0 = Date(timeIntervalSince1970: 8_000_000)

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "moving-with-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/moving-with-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func fix(_ a: Any?) throws -> Fix {
        let n: [Double] = try XCTUnwrap(a as? [Double])
        XCTAssertEqual(n.count, 5)
        let p = GeoPoint(lat: n[1], lon: n[2])
        return Fix(t: t0.addingTimeInterval(n[0]), p: p, accuracy: n[3], speed: n[4], course: -1)
    }

    private func num(_ c: [String: Any], _ k: String) -> Double? { (c[k] as? NSNumber)?.doubleValue }

    private func vehicle(_ c: [String: Any]) throws -> MovingWith.Vehicle {
        let id: String = try XCTUnwrap(c["id"] as? String)
        let train: Bool = try XCTUnwrap(c["isTrain"] as? Bool)
        let lat: Double = try XCTUnwrap(num(c, "lat")), lon: Double = try XCTUnwrap(num(c, "lon"))
        let at: Double = try XCTUnwrap(num(c, "at"))
        var prev: GeoPoint?
        if let a = num(c, "prevLat"), let o = num(c, "prevLon") { prev = GeoPoint(lat: a, lon: o) }
        return MovingWith.Vehicle(id: id, isTrain: train, point: GeoPoint(lat: lat, lon: lon), at: t0.addingTimeInterval(at),
                                  bearing: num(c, "bearing"), speed: num(c, "speed"), previous: prev)
    }

    func test_judge() throws {
        let j: [String: Any] = try XCTUnwrap(v["judge"] as? [String: Any])
        let list: [Any] = try XCTUnwrap(j["you"] as? [Any])
        let you: [Fix] = try list.map { try fix($0) }
        let now: Date = t0.addingTimeInterval(try XCTUnwrap(num(j, "now")))
        let y: MovingWith.You = try XCTUnwrap(MovingWith.you(you, now: now))
        let cases: [[String: Any]] = try XCTUnwrap(j["cases"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(cases.count, 8)
        for c in cases {
            let name: String = c["name"] as? String ?? ""
            let veh: MovingWith.Vehicle = try vehicle(try XCTUnwrap(c["vehicle"] as? [String: Any]))
            let want: String = try XCTUnwrap(c["expect"] as? String)
            switch MovingWith.judge(veh, you: y, now: now) {
            case .success(let f):
                XCTAssertEqual(want, "fit", name)
                if let hi = num(c, "maxCost") { XCTAssertLessThanOrEqual(f.cost, hi, name) }
                if let lo = num(c, "minCost") { XCTAssertGreaterThanOrEqual(f.cost, lo, name) }
                if let same = c["sameWay"] as? Bool { XCTAssertEqual(f.sameWay, same, name) }
            case .failure(let m):
                XCTAssertEqual(m.rawValue, want, name)
            }
        }
    }

    func test_lines() throws {
        let list: [[String: Any]] = try XCTUnwrap(v["lines"] as? [[String: Any]])
        for c in list {
            var misses: [MovingWith.Miss: Int] = [:]
            if let m = c["misses"] as? [String: Int] {
                for (k, n) in m { if let miss = MovingWith.Miss(rawValue: k) { misses[miss] = n } }
            }
            let name: String = try XCTUnwrap(c["name"] as? String)
            let count: Int = try XCTUnwrap(c["count"] as? Int)
            XCTAssertEqual(MovingWith.part(name, count: count, misses: misses, why: c["why"] as? String), c["expect"] as? String)
        }
        XCTAssertEqual(MovingWith.emptyLine(ns: "ns 0", ovapi: "ovapi 0", transitous: "transitous 0"),
                       "no candidates · ns 0 · ovapi 0 · transitous 0")
    }

    /// The latest of a vehicle's fixes by `now`, with the one before it.
    private func latest(_ o: [String: Any], now: Date) throws -> MovingWith.Vehicle? {
        let id: String = try XCTUnwrap(o["id"] as? String)
        let train: Bool = try XCTUnwrap(o["isTrain"] as? Bool)
        let all: [[String: Any]] = try XCTUnwrap(o["fixes"] as? [[String: Any]])
        let seen: [[String: Any]] = all.filter { t0.addingTimeInterval(num($0, "t") ?? 0) <= now }
        guard let f = seen.last, let lat = num(f, "lat"), let lon = num(f, "lon") else { return nil }
        var prev: GeoPoint?
        if seen.count >= 2, let a = num(seen[seen.count - 2], "lat"), let b = num(seen[seen.count - 2], "lon") { prev = GeoPoint(lat: a, lon: b) }
        let at: Date = t0.addingTimeInterval(num(f, "t") ?? 0)
        return MovingWith.Vehicle(id: id, isTrain: train, point: GeoPoint(lat: lat, lon: lon), at: at,
                                  bearing: num(f, "bearing"), speed: num(f, "speed"), previous: prev)
    }

    func test_replay_trainWait_startsWithinAMinute() throws {
        let r: [String: Any] = try XCTUnwrap(v["replay"] as? [String: Any])
        let raw: [Any] = try XCTUnwrap(r["fixes"] as? [Any])
        let fixes: [Fix] = try raw.map { try fix($0) }
        let from: Double = try XCTUnwrap(num(r, "candidatesFrom"))
        let every: Double = try XCTUnwrap(num(r, "every"))
        let within: Double = try XCTUnwrap(num(r, "within"))
        let want: String = try XCTUnwrap(r["expect"] as? String)
        // the root cause: no fix under 150 m, so the matcher never had enough to judge by
        XCTAssertFalse(fixes.contains { $0.accuracy < VehicleMatch.maxAccuracy })
        XCTAssertFalse(VehicleMatch.enough(fixes))
        // as in the log: moving like a train by every fix, rough ones too, by the first look
        let by: Date = t0.addingTimeInterval(try XCTUnwrap(num(r, "movingBy")))
        XCTAssertNil(WaitStart.movingRule(WaitStart.moving(fixes.filter { $0.t <= by }, now: by), motion: .none))
        let vehicles: [[String: Any]] = try XCTUnwrap(r["vehicles"] as? [[String: Any]])
        let end: Double = fixes.last.map { $0.t.timeIntervalSince(t0) } ?? 0
        let rules = WaitStart.Rules(oneLook: 20, close: 60)
        var s = WaitStart.State()
        var started: (at: Double, id: String)?
        var t: Double = 30
        while t <= end && started == nil {
            let now: Date = t0.addingTimeInterval(t)
            let seen: [Fix] = fixes.filter { $0.t <= now }
            let m: WaitStart.Moving = WaitStart.moving(seen, now: now)
            var vs: [MovingWith.Vehicle] = []
            for o in vehicles { if let x = try latest(o, now: now) { vs.append(x) } }
            let fits: [MovingWith.Fit] = MovingWith.pick(vs, you: seen, now: now).fits
            let cands: [WaitStart.Candidate] = fits.map { f in
                WaitStart.Candidate(id: f.id, label: f.id, line: "IC", cost: f.cost, gpsAge: f.gpsAge, reaches: true)
            }
            let out: WaitStart.Outcome = WaitStart.step(s, moving: m, motion: .none, candidates: cands, rules: rules)
            s = out.state
            if case .start(let id) = out.call { started = (t, id) }
            t += every
        }
        let got = try XCTUnwrap(started, "never started")
        XCTAssertEqual(got.id, want)
        XCTAssertLessThanOrEqual(got.at - from, within, "started at \(got.at)")
    }
}
