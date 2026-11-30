import XCTest

/// (0.42.21) Moving at bus or train speed by your fixes, rough ones too, and any vehicle heading your way
/// (`VehicleSpeed`), against docs/vehicle-speed-vectors.json (the vectors Android checks too).
final class VehicleSpeedTests: XCTestCase {
    private var v: [String: Any] = [:]
    private let t0 = Date(timeIntervalSince1970: 8_000_000)

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "vehicle-speed-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/vehicle-speed-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func fix(_ a: Any?) throws -> Fix {
        let n: [Double] = try XCTUnwrap(a as? [Double])
        XCTAssertEqual(n.count, 5)
        let p = GeoPoint(lat: n[1], lon: n[2])
        return Fix(t: t0.addingTimeInterval(n[0]), p: p, accuracy: n[3], speed: n[4], course: -1)
    }

    private func fixes(_ c: [String: Any]) throws -> [Fix] {
        let list: [Any] = try XCTUnwrap(c["fixes"] as? [Any])
        return try list.map { try fix($0) }
    }

    private func at(_ c: [String: Any], _ k: String) -> Date {
        let s: Double = c[k] as? Double ?? 0
        return t0.addingTimeInterval(s)
    }

    func test_stepSpeed() throws {
        let list = try XCTUnwrap(v["step"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(list.count, 5)
        for c in list {
            let a: Fix = try fix(c["a"]), b: Fix = try fix(c["b"])
            let want: Double = try XCTUnwrap(c["expect"] as? Double)
            XCTAssertEqual(VehicleSpeed.stepSpeed(a, b), want, accuracy: 0.5, c["name"] as? String ?? "")
            XCTAssertEqual(WaitStart.stepSpeed(a, b), want, accuracy: 0.5)
        }
    }

    func test_moving() throws {
        let list = try XCTUnwrap(v["moving"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(list.count, 5)
        for c in list {
            let name: String = c["name"] as? String ?? ""
            let m: WaitStart.Moving = WaitStart.moving(try fixes(c), now: at(c, "now"))
            if let lo = c["minSeconds"] as? Double { XCTAssertGreaterThanOrEqual(m.seconds, lo, name) }
            if let hi = c["maxSeconds"] as? Double { XCTAssertLessThanOrEqual(m.seconds, hi, name) }
            let rule: String? = WaitStart.movingRule(m, motion: .none)
            if c["notRide"] as? Bool == true {
                XCTAssertNotNil(rule, name)
            } else if c.keys.contains("rule") {
                XCTAssertEqual(rule, c["rule"] as? String, name)
            }
        }
    }

    func test_suspect() throws {
        let list = try XCTUnwrap(v["suspect"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(list.count, 5)
        for c in list {
            let want: Bool = try XCTUnwrap(c["expect"] as? Bool)
            XCTAssertEqual(VehicleSpeed.suspect(try fixes(c), now: at(c, "now")), want, c["name"] as? String ?? "")
        }
    }

    func test_detect_withinAMinute() throws {
        let list = try XCTUnwrap(v["detect"] as? [[String: Any]])
        for c in list {
            let all: [Fix] = try fixes(c)
            let every: Double = try XCTUnwrap(c["every"] as? Double)
            let moved: Double = try XCTUnwrap(c["movedAt"] as? Double)
            let within: Double = try XCTUnwrap(c["within"] as? Double)
            let end: Double = all.last.map { $0.t.timeIntervalSince(t0) } ?? 0
            var found: Double?
            var t: Double = every
            while t <= end && found == nil {
                let now: Date = t0.addingTimeInterval(t)
                let seen: [Fix] = all.filter { $0.t <= now }
                if WaitStart.movingRule(WaitStart.moving(seen, now: now), motion: .none) == nil { found = t }
                t += every
            }
            let got: Double = try XCTUnwrap(found, c["name"] as? String ?? "")
            XCTAssertGreaterThan(got, moved)
            XCTAssertLessThanOrEqual(got - moved, within)
        }
    }

    func test_kind() throws {
        let list = try XCTUnwrap(v["kind"] as? [[String: Any]])
        for c in list {
            let speed: Double = c["speed"] as? Double ?? 0
            let stretch: Double = c["stretch"] as? Double ?? 0
            let want: String = c["expect"] as? String ?? ""
            XCTAssertEqual(VehicleSpeed.kind(speed: speed, stretchSpeed: stretch).rawValue, want)
        }
        XCTAssertTrue(VehicleSpeed.fits(.any, isTrain: false))
        XCTAssertFalse(VehicleSpeed.fits(.train, isTrain: false))
        XCTAssertTrue(VehicleSpeed.fits(.train, isTrain: true))
    }

    func test_heading() throws {
        let list = try XCTUnwrap(v["heading"] as? [[String: Any]])
        for c in list {
            let h: [Double] = try XCTUnwrap(c["here"] as? [Double])
            let g: [Double] = try XCTUnwrap(c["goal"] as? [Double])
            let raw: [[Any]] = try XCTUnwrap(c["stops"] as? [[Any]])
            var stops: [WaitStart.Stop] = []
            for s in raw {
                let name: String = s.first as? String ?? ""
                let lat: Double = try XCTUnwrap(s[1] as? Double)
                let lon: Double = try XCTUnwrap(s[2] as? Double)
                stops.append(WaitStart.Stop(name: name, point: GeoPoint(lat: lat, lon: lon), time: nil))
            }
            let want: Bool = try XCTUnwrap(c["expect"] as? Bool)
            let got: Bool = VehicleSpeed.heading(stops, here: GeoPoint(lat: h[0], lon: h[1]), goal: GeoPoint(lat: g[0], lon: g[1]), now: t0)
            XCTAssertEqual(got, want, c["name"] as? String ?? "")
        }
    }

    // MARK: any train heading your way, when none takes you on to your stops

    private func cand(_ id: String, line: String, cost: Double, gps: Double?, reaches: Bool?, toward: Bool?) -> WaitStart.Candidate {
        var c = WaitStart.Candidate(id: id, label: "\(line)·\(id.suffix(4))", line: line, cost: cost, gpsAge: gps, gpsFor: 90,
                                    reaches: reaches)
        c.toward = toward
        return c
    }

    func test_anyTrainHeadingYourWay_startsOnIt_notWrongBus() {
        let rules = WaitStart.Rules(oneLook: 20, close: 60)
        let m = WaitStart.Moving(seconds: 40, speed: 25)
        var s = WaitStart.State()
        var calls: [WaitStart.Call] = []
        for _ in 0..<3 {
            let out = WaitStart.step(s, moving: m, motion: .none,
                                     candidates: [cand("spr-6431", line: "SPR", cost: 8, gps: 20, reaches: false, toward: true)], rules: rules)
            s = out.state
            calls.append(out.call)
        }
        XCTAssertEqual(calls.first, .hold("seen 1 of 2 looks (your way)"))
        XCTAssertEqual(calls[1], .start("spr-6431"))
    }

    func test_byItsTimes_needsThreeLooks() {
        let rules = WaitStart.Rules(oneLook: 20, close: 60)
        let m = WaitStart.Moving(seconds: 40, speed: 25)
        var s = WaitStart.State()
        var first: Int?
        for k in 1...4 {
            let out = WaitStart.step(s, moving: m, motion: .none,
                                     candidates: [cand("spr-6431", line: "SPR", cost: 8, gps: nil, reaches: false, toward: true)], rules: rules)
            s = out.state
            if case .start = out.call, first == nil { first = k }
        }
        XCTAssertEqual(first, 3)
    }

    func test_notYourWay_stillTheWrongBusAlert() {
        let rules = WaitStart.Rules(oneLook: 20, close: 60)
        let m = WaitStart.Moving(seconds: 40, speed: 25)
        let out = WaitStart.step(WaitStart.State(), moving: m, motion: .none,
                                 candidates: [cand("ic-3541", line: "IC", cost: 8, gps: 10, reaches: false, toward: false)], rules: rules)
        XCTAssertEqual(out.call, .wrongBus("ic-3541"))
    }

    func test_standing_neverStarts() {
        let rules = WaitStart.Rules(oneLook: 20, close: 60)
        let out = WaitStart.step(WaitStart.State(), moving: WaitStart.Moving(seconds: 0, speed: 0), motion: .none,
                                 candidates: [cand("spr-6431", line: "SPR", cost: 8, gps: 20, reaches: false, toward: true)], rules: rules)
        XCTAssertEqual(out.call, .hold("standing"))
    }

    func test_how() {
        XCTAssertEqual(VehicleSpeed.how(WaitStart.Moving(seconds: 40, speed: 14.5), kind: .any), "by speed · 52 km/h for 40 s")
        XCTAssertEqual(VehicleSpeed.how(WaitStart.Moving(seconds: 35, speed: 40), kind: .train), "by speed · 144 km/h for 35 s · train only")
    }
}
