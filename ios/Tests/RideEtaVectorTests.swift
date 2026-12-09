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

    // MARK: (0.54.25) the order of trust (9 December, the 158: "+11 · There at 09:44" from the floor; the bus said 09:35)

    func test_trustConstants() {
        let want: [(String, Double)] = [("busImpossible", RideEta.busImpossible), ("trainImpossible", RideEta.trainImpossible),
                                        ("lateFrom", RideEta.lateFrom), ("backSlack", RideEta.backSlack), ("crossGap", RideEta.crossGap),
                                        ("lookFresh", RideEta.lookFresh), ("ovEvery", RideEta.ovEvery), ("ovFresh", RideEta.ovFresh)]
        for (k, x) in want { XCTAssertEqual(num(v, k) ?? -1, x, accuracy: 1e-9, k) }
    }

    func test_impossible() throws {
        for c in try list("impossible") {
            let got = RideEta.impossible(eta: num(c, "eta") ?? 0, now: num(c, "now") ?? 0, remaining: num(c, "remaining"),
                                         isTrain: c["isTrain"] as? Bool ?? false)
            XCTAssertEqual(got, c["want"] as? Bool, c["name"] as? String ?? "\(c)")
        }
    }

    func test_trust() throws {
        for c in try list("trust") {
            let name = c["name"] as? String ?? ""
            var tr = RideEta.Trust()
            let steps = c["steps"] as? [[String: Any]] ?? []
            let want = c["want"] as? [Any] ?? []
            XCTAssertEqual(steps.count, want.count, name)
            for (k, s) in steps.enumerated() {
                let got = tr.update(now: num(s, "now") ?? 0, live: num(s, "live"), scheduled: num(s, "scheduled"), late: num(s, "late"),
                                    remaining: num(s, "remaining"), speed: num(s, "speed"), stopsLeft: Int(num(s, "stopsLeft") ?? 0),
                                    isTrain: s["isTrain"] as? Bool ?? false)
                guard let w = want[k] as? [String: Any] else { XCTAssertNil(got, "\(name) step \(k)"); continue }
                let p = try XCTUnwrap(got, "\(name) step \(k)")
                XCTAssertEqual(p.eta, num(w, "eta") ?? -1, accuracy: 1e-3, "\(name) step \(k)")
                XCTAssertEqual(p.source.rawValue, w["source"] as? String, "\(name) step \(k)")
                XCTAssertEqual(p.delay, (w["delay"] as? NSNumber)?.intValue, "\(name) step \(k)")
                if let most = num(c, "notAfter") { XCTAssertLessThanOrEqual(p.eta, most, name) }
                if let least = num(c, "wantAtLeast") { XCTAssertGreaterThanOrEqual(p.eta, least, name) }
                if let most = num(c, "wantAtMost") { XCTAssertLessThanOrEqual(p.eta, most, name) }
            }
        }
    }

    /// The 158 at 08:50: the 0.54.21 floor made it 09:44; the order of trust keeps the bus's 09:35 (never later than 09:36).
    func test_field158() throws {
        let c = try XCTUnwrap(v["field158"] as? [String: Any])
        let now = try XCTUnwrap(num(c, "now")), sched = try XCTUnwrap(num(c, "scheduled"))
        let floor = RideEta.soonest(remaining: num(c, "remaining") ?? 0, speed: num(c, "speed"), stopsLeft: Int(num(c, "stopsLeft") ?? 0), isTrain: false)
        XCTAssertEqual(floor, num(c, "floorSoonest") ?? -1, accuracy: 1e-3)
        XCTAssertGreaterThan(now + floor - sched, 10 * 60, "what made +11")
        XCTAssertFalse(RideEta.impossible(eta: sched, now: now, remaining: num(c, "remaining"), isTrain: false))
        var tr = RideEta.Trust()
        let p = try XCTUnwrap(tr.update(now: now, live: nil, scheduled: sched, late: nil, remaining: num(c, "remaining"), speed: num(c, "speed"),
                                        stopsLeft: Int(num(c, "stopsLeft") ?? 0), isTrain: false))
        XCTAssertEqual(p.eta, sched)
        XCTAssertNil(p.delay, "no +N without live data")
    }

    /// (0.54.26) The IC to Breda at 09:46: 0.54.21's `Steady` made it 10:17 over the train's own 10:10; the order of
    /// trust keeps 10:10 (35 km in 24 min isn't impossible for a train).
    func test_fieldIC() throws {
        let c = try XCTUnwrap(v["fieldIC"] as? [String: Any])
        let now = try XCTUnwrap(num(c, "now")), sched = try XCTUnwrap(num(c, "scheduled"))
        let r = num(c, "remaining"), sp = num(c, "speed"), n = Int(num(c, "stopsLeft") ?? 0)
        var old = RideEta.Steady()
        let shown = old.update(predicted: sched, soonest: now + RideEta.soonest(remaining: r ?? 0, speed: sp, stopsLeft: n, isTrain: true))
        XCTAssertEqual(shown ?? -1, num(c, "oldShown") ?? -2, accuracy: 1e-3, "what said 10:17")
        XCTAssertFalse(RideEta.impossible(eta: sched, now: now, remaining: r, isTrain: true))
        var tr = RideEta.Trust()
        let p = try XCTUnwrap(tr.update(now: now, live: nil, scheduled: sched, late: nil, remaining: r, speed: sp, stopsLeft: n, isTrain: true))
        XCTAssertEqual(p.eta, sched)
        XCTAssertEqual(RideEta.screen(trusted: p.eta, legArrival: sched, legTo: sched, tripArrival: num(c, "tripArrival")).leg, sched)
    }

    /// (0.54.26) One time for the leg on the hero, your stop, the bar and the change row; the trip's end only on its card.
    func test_screen() throws {
        let cases = try list("screen")
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let name = c["name"] as? String ?? ""
            let now = num(c, "now") ?? 0
            var trusted: Double? = nil
            var source: String? = nil
            if let t = c["trust"] as? [String: Any] {
                var tr = RideEta.Trust()
                let p = tr.update(now: now, live: num(t, "live"), scheduled: num(t, "scheduled"), late: num(t, "late"),
                                  remaining: num(t, "remaining"), speed: num(t, "speed"), stopsLeft: Int(num(t, "stopsLeft") ?? 0),
                                  isTrain: t["isTrain"] as? Bool ?? false)
                trusted = p?.eta
                source = p?.source.rawValue
            }
            let s = RideEta.screen(trusted: trusted, legArrival: num(c, "legArrival"), legTo: num(c, "legTo"), tripArrival: num(c, "tripArrival"))
            let w = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(s.leg, num(w, "leg"), name)
            XCTAssertEqual(s.destination, num(w, "destination"), name)
            XCTAssertEqual(source, w["source"] as? String, name)
            let cd = RideAhead.countdown(eta: s.leg.map { Date(timeIntervalSince1970: $0) }, metres: num(c, "metres"), now: Date(timeIntervalSince1970: now))
            if let m = (w["minutes"] as? NSNumber)?.intValue {
                XCTAssertEqual(cd?.value, "\(m)", name)
                XCTAssertEqual(cd?.unit, "min", name)
            }
        }
    }

    func test_late() throws {
        for c in try list("late") {
            let name = c["name"] as? String ?? ""
            let stops = (c["stops"] as? [[String: Any]] ?? []).map { RideEta.Stop(remaining: num($0, "remaining") ?? 0, scheduled: num($0, "scheduled") ?? 0) }
            var l = RideEta.Late()
            for s in c["samples"] as? [[String: Any]] ?? [] {
                l.note(RideEta.Sample(t: num(s, "t") ?? 0, remaining: num(s, "remaining") ?? 0), stops: stops)
            }
            if let w = num(c, "wantPassed") { XCTAssertEqual(l.passed ?? -9999, w, accuracy: 1e-3, name) } else { XCTAssertNil(l.passed, name) }
            let got = l.lateness(stops: stops, now: num(c, "now") ?? 0)
            if let w = num(c, "want") { XCTAssertEqual(got ?? -9999, w, accuracy: 1e-3, name) } else { XCTAssertNil(got, name) }
        }
    }

    func test_tripUpdateArrival() throws {
        for c in try list("tripUpdateArrival") {
            let name = c["name"] as? String ?? ""
            let t = try XCTUnwrap(c["trip"] as? [String: Any])
            func ev(_ o: Any?) -> TripUpdates.Event? {
                guard let o = o as? [String: Any] else { return nil }
                return TripUpdates.Event(delay: (o["delay"] as? NSNumber)?.intValue, time: num(o, "time"))
            }
            let stops: [TripUpdates.Stop] = (t["stops"] as? [[String: Any]] ?? []).map { s in
                TripUpdates.Stop(seq: nil, stopId: s["stopId"] as? String ?? "", arrival: ev(s["arrival"]), departure: ev(s["departure"]),
                                 skipped: s["skipped"] as? Bool ?? false)
            }
            let trip = TripUpdates.Trip(stops: stops, cancelled: t["cancelled"] as? Bool ?? false)
            let got = TripUpdates.arrival(trip, stopKey: c["stopKey"] as? String ?? "", scheduled: num(c, "scheduled") ?? 0)
            if let w = num(c, "want") { XCTAssertEqual(got ?? -1, w, accuracy: 1e-6, name) } else { XCTAssertNil(got, name) }
        }
    }

    func test_sourceLog() {
        let p = RideEta.Pick(eta: 0, source: .live, delay: 2)
        XCTAssertEqual(RideEta.sourceLog(p, shown: "09:35", was: .timetable, wasShown: "09:33"), "eta · 09:35 live · +2 min (was timetable 09:33)")
        XCTAssertEqual(RideEta.sourceLog(RideEta.Pick(eta: 0, source: .physics, delay: nil), shown: "10:19", was: nil, wasShown: nil),
                       "eta · 10:19 physics")
    }
}
