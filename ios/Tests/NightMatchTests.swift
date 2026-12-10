import XCTest

/// (0.54.29) The night fix of 10 December, which vehicle you are on, against docs/night-match-vectors.json (Android checks
/// the same, but `confirm`, which is iOS only): a rough fix never judges a bus (`MovingWith`), a tie is no pick
/// (`MovingWith.settle`), not again on the one you just ended a ride on and your moving counted from then
/// (`WaitStart.ended` / `since`), another kind than planned only by its own fresh GPS (`WaitStart.Candidate.otherKind`),
/// and Go's second look confirms its guess only on evidence (`WaitStart.confirms`).
final class NightMatchTests: XCTestCase {
    private var v: [String: Any] = [:]
    private let t0 = Date(timeIntervalSince1970: 9_000_000)

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "night-match-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/night-match-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func num(_ c: [String: Any], _ k: String) -> Double? { (c[k] as? NSNumber)?.doubleValue }

    private func fix(_ a: Any?) throws -> Fix {
        let n: [Double] = try XCTUnwrap(a as? [Double])
        XCTAssertEqual(n.count, 5)
        return Fix(t: t0.addingTimeInterval(n[0]), p: GeoPoint(lat: n[1], lon: n[2]), accuracy: n[3], speed: n[4], course: -1)
    }

    private func vehicle(_ c: [String: Any]) throws -> MovingWith.Vehicle {
        let id: String = try XCTUnwrap(c["id"] as? String)
        let train: Bool = try XCTUnwrap(c["isTrain"] as? Bool)
        let lat: Double = try XCTUnwrap(num(c, "lat")), lon: Double = try XCTUnwrap(num(c, "lon"))
        let at: Double = try XCTUnwrap(num(c, "at"))
        return MovingWith.Vehicle(id: id, isTrain: train, point: GeoPoint(lat: lat, lon: lon), at: t0.addingTimeInterval(at),
                                  bearing: num(c, "bearing"), speed: num(c, "speed"), previous: nil)
    }

    func test_rough() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["rough"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(cases.count, 6)
        for c in cases {
            let name: String = c["name"] as? String ?? ""
            let you: [Fix] = try XCTUnwrap(c["you"] as? [Any]).map { try fix($0) }
            let now: Date = t0.addingTimeInterval(try XCTUnwrap(num(c, "now")))
            let y: MovingWith.You = try XCTUnwrap(MovingWith.you(you, now: now), name)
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

    func test_pick_nineDecember() throws {
        let c: [String: Any] = try XCTUnwrap(v["pick"] as? [String: Any])
        let you: [Fix] = try XCTUnwrap(c["you"] as? [Any]).map { try fix($0) }
        let now: Date = t0.addingTimeInterval(try XCTUnwrap(num(c, "now")))
        let vs: [MovingWith.Vehicle] = try XCTUnwrap(c["vehicles"] as? [[String: Any]]).map { try vehicle($0) }
        let out = MovingWith.pick(vs, you: you, now: now)
        XCTAssertEqual(out.fits.count, c["fits"] as? Int)
        XCTAssertEqual(out.misses[.rough], c["rough"] as? Int)
    }

    func test_settle() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["settle"] as? [[String: Any]])
        for c in cases {
            let name: String = c["name"] as? String ?? ""
            let raw: [[Any]] = try XCTUnwrap(c["fits"] as? [[Any]])
            let fits: [MovingWith.Fit] = try raw.map { r in
                MovingWith.Fit(id: try XCTUnwrap(r[0] as? String), gap: 0, cost: try XCTUnwrap((r[1] as? NSNumber)?.doubleValue),
                               sameWay: nil, gpsAge: 10)
            }
            let out = MovingWith.settle(fits)
            XCTAssertEqual(out.fits.map(\.id), c["expect"] as? [String], name)
            XCTAssertEqual(out.tied, c["tied"] as? Int, name)
        }
    }

    func test_ended() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["ended"] as? [[String: Any]])
        for c in cases {
            let name: String = c["name"] as? String ?? ""
            let rides: [String: Double] = try XCTUnwrap(c["rides"] as? [String: Double])
            var map: [String: Date] = [:]
            for (k, t) in rides { map[k] = t0.addingTimeInterval(t) }
            let now: Date = t0.addingTimeInterval(try XCTUnwrap(num(c, "now")))
            XCTAssertEqual(WaitStart.ended(map, now: now), Set(try XCTUnwrap(c["expect"] as? [String])), name)
        }
    }

    func test_since_eightDecember() throws {
        let c: [String: Any] = try XCTUnwrap(v["since"] as? [String: Any])
        let fixes: [Fix] = try XCTUnwrap(c["fixes"] as? [Any]).map { try fix($0) }
        let now: Date = t0.addingTimeInterval(try XCTUnwrap(num(c, "now")))
        let ended: Date = t0.addingTimeInterval(try XCTUnwrap(num(c, "ended")))
        let all: WaitStart.Moving = WaitStart.moving(fixes, now: now)
        let since: WaitStart.Moving = WaitStart.moving(WaitStart.since(fixes, ended: ended), now: now)
        XCTAssertGreaterThanOrEqual(all.seconds, try XCTUnwrap(num(c, "allAtLeast")))
        XCTAssertLessThanOrEqual(since.seconds, try XCTUnwrap(num(c, "sinceAtMost")))
        XCTAssertEqual(WaitStart.since(fixes, ended: nil).count, fixes.count)
    }

    func test_step() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["step"] as? [[String: Any]])
        let rules = WaitStart.Rules(oneLook: 20, close: 60)
        let moving = WaitStart.Moving(seconds: 60, speed: 12)
        for c in cases {
            let name: String = c["name"] as? String ?? ""
            let ended: Set<String> = Set(c["ended"] as? [String] ?? [])
            let raw: [[String: Any]] = try XCTUnwrap(c["candidates"] as? [[String: Any]])
            let all: [WaitStart.Candidate] = try raw.map { o in
                let id: String = try XCTUnwrap(o["id"] as? String)
                var k = WaitStart.Candidate(id: id, label: id, line: "", cost: try XCTUnwrap(num(o, "cost")))
                k.gpsAge = num(o, "gpsAge")
                k.gpsFor = num(o, "gpsFor")
                k.reaches = o["reaches"] as? Bool
                k.toward = o["toward"] as? Bool
                k.planned = o["planned"] as? Bool ?? false
                k.plannedLine = o["plannedLine"] as? Bool ?? false
                k.otherKind = o["otherKind"] as? Bool ?? false
                return k
            }
            let cands: [WaitStart.Candidate] = all.filter { !ended.contains($0.id) }
            let looks: Int = try XCTUnwrap(c["looks"] as? Int)
            var s = WaitStart.State()
            var started: (id: String, at: Int)?
            var told: [String] = []                 // the wrong-bus alerts it gave
            for n in 1...looks where started == nil {
                let out = WaitStart.step(s, moving: moving, motion: .none, candidates: cands, rules: rules)
                s = out.state
                if case .start(let id) = out.call { started = (id, n) }
                if case .wrongBus(let id) = out.call { told.append(id) }
            }
            let want: String = try XCTUnwrap(c["expect"] as? String)
            if want == "hold" {
                XCTAssertNil(started, name)
                XCTAssertEqual(told, [], name)
            } else if want.hasPrefix("wrongBus:") {
                XCTAssertNil(started, name)
                XCTAssertEqual(told, [String(want.dropFirst("wrongBus:".count))], name)
            } else {
                XCTAssertEqual(told, [], name)
                XCTAssertEqual(started.map { "start:" + $0.id }, want, name)
                if let at = c["at"] as? Int { XCTAssertEqual(started?.at, at, name) }
            }
        }
    }

    func test_confirm() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["confirm"] as? [[String: Any]])
        for c in cases {
            let name: String = c["name"] as? String ?? ""
            let raw: [[Any]] = try XCTUnwrap(c["seen"] as? [[Any]])
            let seen: [WaitStart.Seen] = try raw.map { r in
                WaitStart.Seen(id: try XCTUnwrap(r[0] as? String), cost: try XCTUnwrap((r[1] as? NSNumber)?.doubleValue),
                               isTrain: try XCTUnwrap(r[2] as? Bool))
            }
            let got: Bool = WaitStart.confirms(guess: try XCTUnwrap(c["guess"] as? String), planned: c["planned"] as? String,
                                               plannedIsTrain: c["plannedIsTrain"] as? Bool, seen: seen, close: 60)
            XCTAssertEqual(got, c["expect"] as? Bool, name)
        }
    }

    func test_staleLive() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["staleLive"] as? [[String: Any]])
        let rejects: [String: Reject] = ["tooFarFromTimes": .tooFarFromTimes, "offItsPath": .offItsPath]
        for c in cases {
            let name: String = c["name"] as? String ?? ""
            var e = Evidence(fixes: 6, span: 30, crossTrack: 5, accuracy: 10, shaped: true, progress: 0,
                             offset: try XCTUnwrap(num(c, "offset")), drift: 0, yourSpeed: 0, itsSpeed: 30, steady: false)
            e.gps = c["gps"] as? Bool ?? false
            let result: Result<Double, Reject>
            if let r = c["reject"] as? String { result = .failure(try XCTUnwrap(rejects[r], name)) } else { result = .success(10) }
            let j = Judgement(id: "t", line: "IC", isTrain: try XCTUnwrap(c["isTrain"] as? Bool), realTime: try XCTUnwrap(c["realTime"] as? Bool),
                              evidence: e, result: result)
            XCTAssertEqual(VehicleMatch.staleLive(j), c["expect"] as? Bool, name)
        }
    }
}
