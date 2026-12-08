import XCTest

/// (0.54.21) The ride's time at your stop, reconciled with the distance left, against docs/ride-eta-vectors.json
/// (Android checks the same), with 8 December's 305 to Eindhoven: predicted 10:09 at 10:10, 4.2 km to go.
final class RideEtaVectorTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "ride-eta-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/ride-eta-vectors.json")
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: try Data(contentsOf: url)) as? [String: Any])
    }

    private func num(_ c: [String: Any], _ k: String) -> Double? { (c[k] as? NSNumber)?.doubleValue }
    private func list(_ k: String) throws -> [[String: Any]] { try XCTUnwrap(v[k] as? [[String: Any]]) }

    func test_constants() {
        let want: [(String, Double)] = [("busFloor", RideEta.busFloor), ("trainFloor", RideEta.trainFloor), ("busCap", RideEta.busCap),
                                        ("trainCap", RideEta.trainCap), ("cityMetres", RideEta.cityMetres), ("busCity", RideEta.busCity),
                                        ("trainCity", RideEta.trainCity), ("busDwell", RideEta.busDwell), ("trainDwell", RideEta.trainDwell),
                                        ("atStop", RideEta.atStop), ("arrivingMetres", RideEta.arrivingMetres), ("showFrom", RideEta.showFrom),
                                        ("showUntil", RideEta.showUntil), ("deadBand", RideEta.deadBand), ("speedWindow", RideEta.speedWindow),
                                        ("movingFrom", RideEta.movingFrom), ("speedMinMoving", RideEta.speedMinMoving)]
        for (k, x) in want { XCTAssertEqual(num(v, k) ?? -1, x, accuracy: 1e-9, k) }
    }

    func test_soonest() throws {
        for c in try list("soonest") {
            let got = RideEta.soonest(remaining: num(c, "remaining") ?? 0, speed: num(c, "speed"), stopsLeft: Int(num(c, "stopsLeft") ?? 0),
                                      isTrain: c["isTrain"] as? Bool ?? false)
            XCTAssertEqual(got, num(c, "want") ?? -1, accuracy: 1e-4, c["name"] as? String ?? "")
        }
    }

    /// 8 December: predicted 10:09, now 10:10, 4.2 km left, 23 km/h: about 10:17–10:20, not 0 minutes.
    func test_field() throws {
        let c = try XCTUnwrap(v["field"] as? [String: Any])
        let now = try XCTUnwrap(num(c, "now"))
        let s = RideEta.soonest(remaining: num(c, "remaining") ?? 0, speed: num(c, "speed"), stopsLeft: Int(num(c, "stopsLeft") ?? 0), isTrain: false)
        var st = RideEta.Steady()
        let got = try XCTUnwrap(st.update(predicted: num(c, "predicted"), soonest: now + s))
        XCTAssertEqual(got, num(c, "want") ?? -1, accuracy: 1e-3)
        XCTAssertGreaterThanOrEqual(got, try XCTUnwrap(num(c, "wantAtLeast")))
        XCTAssertLessThanOrEqual(got, try XCTUnwrap(num(c, "wantAtMost")))
        XCTAssertTrue(st.overrides)
        let cd = RideAhead.countdown(eta: Date(timeIntervalSince1970: got), metres: 4200, now: Date(timeIntervalSince1970: now))
        XCTAssertEqual(cd?.unit, "min")
        XCTAssertNotEqual(cd?.value, "0")
    }

    func test_speed() throws {
        for c in try list("speed") {
            let samples = (c["samples"] as? [[String: Any]] ?? []).map { RideEta.Sample(t: num($0, "t") ?? 0, remaining: num($0, "remaining") ?? 0) }
            let got = RideEta.speed(samples, now: num(c, "now") ?? 0)
            let name = c["name"] as? String ?? ""
            if let w = num(c, "want") { XCTAssertEqual(got ?? -1, w, accuracy: 1e-6, name) } else { XCTAssertNil(got, name) }
        }
    }

    func test_steady() throws {
        for c in try list("steady") {
            var st = RideEta.Steady()
            let steps = c["steps"] as? [[String: Any]] ?? []
            let want = c["want"] as? [Any] ?? []
            for (k, s) in steps.enumerated() {
                let got = st.update(predicted: num(s, "predicted"), soonest: num(s, "soonest"))
                let w = (want[k] as? NSNumber)?.doubleValue
                XCTAssertEqual(got, w, "\(c["name"] as? String ?? "") step \(k)")
            }
        }
    }

    func test_progress() throws {
        for c in try list("progress") {
            let got = RideEta.progress(remaining: num(c, "remaining"), total: num(c, "total"))
            if let w = num(c, "want") { XCTAssertEqual(got ?? -1, w, accuracy: 1e-9) } else { XCTAssertNil(got) }
        }
    }

    func test_countdown() throws {
        for c in try list("countdown") {
            let name = c["name"] as? String ?? ""
            let got = RideAhead.countdown(eta: num(c, "eta").map { Date(timeIntervalSince1970: $0) }, metres: num(c, "metres"),
                                          now: Date(timeIntervalSince1970: num(c, "now") ?? 0))
            if let w = c["want"] as? [String: Any] {
                XCTAssertEqual(got, RideAhead.Countdown(value: w["value"] as? String ?? "", unit: w["unit"] as? String ?? "",
                                                        spoken: w["spoken"] as? String ?? ""), name)
            } else { XCTAssertNil(got, name) }
        }
    }
}
