import XCTest

/// S3a (SPEC 4.8, 4.9, 5): the next ride at the change and its window (docs/travel/tc-change-vectors.json), the one trip
/// end (tc-trip-vectors.json), their projections (tc-project-vectors.json `aboutS3a`) and INV-13, 14, 36
/// (tc-inv-vectors.json `aboutS3a`), shared with Android's TravelCoreTest; and the engine's change event.
final class TravelS3aTests: XCTestCase {
    private static func file(_ name: String) throws -> [String: Any] {
        try TravelFiles.object(name)
    }

    private static func cases(_ v: [String: Any], _ section: String) throws -> [[String: Any]] {
        try XCTUnwrap(v[section] as? [[String: Any]], "section " + section)
    }

    private static func canon(_ o: [String: Any]?) -> String {
        o.map { TravelJSON.canonical($0) } ?? "null"
    }

    private static func want(_ c: [String: Any]) -> String {
        guard let w = c["want"], !(w is NSNull) else { return "null" }
        return TravelJSON.canonical(w)
    }

    // MARK: sections

    func test_sections() throws {
        let change = try Self.file("tc-change-vectors.json")
        // (S3b adds call, instead, choices, showChange, fresh, outcome: TravelS3bTests)
        XCTAssertEqual(Set(change.filter { $0.value is [Any] }.keys),
                       ["nextRide", "window", "missedPlanned", "call", "instead", "choices", "showChange", "fresh", "outcome"])
        let trip = try Self.file("tc-trip-vectors.json")
        XCTAssertEqual(Set(trip.filter { $0.value is [Any] }.keys), ["end", "doorEnd", "legsLeft"])
    }

    // MARK: TCChange

    private func changeSection(_ section: String, min: Int) throws {
        let cs = try Self.cases(try Self.file("tc-change-vectors.json"), section)
        XCTAssertGreaterThanOrEqual(cs.count, min, section)
        for c in cs {
            let name = section + "/" + (c["name"] as? String ?? "")
            let i = try XCTUnwrap(c["in"] as? [String: Any], name + ": in")
            let t: Double = try XCTUnwrap(TravelJSON.num(i["t"]), name + ": t")
            let r = try XCTUnwrap(i["ride"] as? [String: Any], name + ": ride")
            let ci: TC.ChangeIn = try TravelJSON.changeIn(try XCTUnwrap(i["change"] as? [String: Any], name + ": change"), name, t: t)
            let got: TC.ChangeFrame? = TC.Change.frame(t, ci, legNo: TravelJSON.int(r["legNo"]),
                                                       notCalling: r["notCalling"] as? Bool ?? false)
            XCTAssertEqual(Self.canon(got.map(TravelJSON.change)), Self.want(c), name)
        }
    }

    func test_nextRide() throws { try changeSection("nextRide", min: 12) }
    func test_window() throws { try changeSection("window", min: 8) }
    func test_missedPlanned() throws { try changeSection("missedPlanned", min: 4) }

    /// The words of the next ride's line (SPEC 4.8).
    func test_changeName() {
        XCTAssertEqual(TC.Change.name(.train, "IC"), "Intercity")
        XCTAssertEqual(TC.Change.name(.train, "SPR"), "Sprinter")
        XCTAssertEqual(TC.Change.name(.train, ""), "train")
        XCTAssertEqual(TC.Change.name(.bus, "9"), "bus 9")
        XCTAssertEqual(TC.Change.name(.replacementBus, ""), "bus")
        XCTAssertEqual(TC.Change.name(.tram, "2"), "tram 2")
    }

    // MARK: TCTrip

    private func tripSection(_ section: String, min: Int) throws {
        let cs = try Self.cases(try Self.file("tc-trip-vectors.json"), section)
        XCTAssertGreaterThanOrEqual(cs.count, min, section)
        for c in cs {
            let name = section + "/" + (c["name"] as? String ?? "")
            let i = try XCTUnwrap(c["in"] as? [String: Any], name + ": in")
            let t: Double = try XCTUnwrap(TravelJSON.num(i["t"]), name + ": t")
            let r = try XCTUnwrap(i["ride"] as? [String: Any], name + ": ride")
            let ti = try XCTUnwrap(i["trip"] as? [String: Any], name + ": trip")
            let arrival: TC.TimeView? = try (r["arrival"] as? [String: Any]).map { try TravelJSON.timeViewIn($0, name) }
            let change: TC.ChangeFrame? = try (i["change"] as? [String: Any]).map { try TravelJSON.changeFrameIn($0, name) }
            let got: TC.TripFrame = TC.Trip.frame(t, legNo: try XCTUnwrap(TravelJSON.int(r["legNo"]), name + ": legNo"),
                                                  legCount: try XCTUnwrap(TravelJSON.int(r["legCount"]), name + ": legCount"),
                                                  arrival: arrival,
                                                  trip: TC.TripIn(lastArr: TravelJSON.num(ti["lastArr"]),
                                                                  walkAfterS: TravelJSON.num(ti["walkAfterS"])),
                                                  change: change)
            XCTAssertEqual(TravelJSON.canonical(TravelJSON.trip(got)), Self.want(c), name)
        }
    }

    func test_end() throws { try tripSection("end", min: 6) }
    func test_doorEnd() throws { try tripSection("doorEnd", min: 4) }
    func test_legsLeft() throws { try tripSection("legsLeft", min: 2) }

    // MARK: projections

    /// A projection case's frame, with `rideShowChange` standing in for frame.ride.showChange (a ride frame from the
    /// INV-01 cases, as Android's).
    private func s3aFrame(_ c: [String: Any], _ name: String) throws -> TC.Frame {
        let i = try XCTUnwrap(c["in"] as? [String: Any], name + ": in")
        var f: TC.Frame = try TravelJSON.frameIn(try XCTUnwrap(i["frame"] as? [String: Any], name + ": frame"), name)
        if let show = i["rideShowChange"] as? Bool {
            let inv = try Self.file("tc-inv-vectors.json")
            let first = try XCTUnwrap(try Self.cases(inv, "INV-01").first, "INV-01 case")
            let frame = try XCTUnwrap(first["frame"] as? [String: Any], "INV-01 frame")
            var r: TC.RideFrame = try TravelJSON.rideFrameIn(try XCTUnwrap(frame["ride"] as? [String: Any], "INV-01 ride"), name)
            r.showChange = show
            f.ride = r
        }
        return f
    }

    private func s3aProject(_ section: String, min: Int, _ got: (TC.Frame, [String: Any]) -> [String: Any]?) throws {
        let cs = try Self.cases(try Self.file("tc-project-vectors.json"), section)
        XCTAssertGreaterThanOrEqual(cs.count, min, section)
        for c in cs {
            let name = section + "/" + (c["name"] as? String ?? "")
            let f: TC.Frame = try s3aFrame(c, name)
            let i = c["in"] as? [String: Any] ?? [:]
            XCTAssertEqual(Self.canon(got(f, i)), Self.want(c), name)
        }
    }

    func test_next() throws {
        try s3aProject("next", min: 5) { f, _ in TravelScenarioRunner.projectionS3a("next", f, now: Double(f.t)) }
    }

    func test_activityS3a() throws {
        try s3aProject("activityS3a", min: 5) { f, i in
            TravelScenarioRunner.projectionS3a("activityS3a", f, now: TravelJSON.num(i["now"]) ?? 0,
                                               legacy: i["legacyChangeText"] as? String)
        }
    }

    func test_notificationS3a() throws {
        try s3aProject("notificationS3a", min: 4) { f, i in
            TravelScenarioRunner.projectionS3a("notificationS3a", f, now: TravelJSON.num(i["now"]) ?? 0,
                                               legacy: i["legacyChangeText"] as? String)
        }
    }

    func test_legsS3a() throws {
        try s3aProject("legsS3a", min: 4) { f, _ in TravelScenarioRunner.projectionS3a("legsS3a", f, now: Double(f.t)) }
    }

    // MARK: INV-13, 14, 36

    private func s3aInv(_ id: String, min: Int) throws {
        let cs = try Self.cases(try Self.file("tc-inv-vectors.json"), id)
        XCTAssertGreaterThanOrEqual(cs.count, min, id)
        var fired = false
        var clean = false
        for c in cs {
            let name = id + "/" + (c["name"] as? String ?? "")
            let frame: TC.Frame = try TravelJSON.frameIn(try XCTUnwrap(c["frame"] as? [String: Any], name + ": frame"), name)
            var s13: [String: TC.Project.Shown13]?
            if let o = c["shown13"] as? [String: Any] {
                var m: [String: TC.Project.Shown13] = [:]
                for (k, v) in o {
                    let x = v as? [String: Any] ?? [:]
                    m[k] = TC.Project.Shown13(key: x["key"] as? String, dep: TravelJSON.int(x["dep"]))
                }
                s13 = m
            }
            var s36: [String: Int?]?
            if let o = c["shown36"] as? [String: Any] {
                var m: [String: Int?] = [:]
                for (k, v) in o { m[k] = .some(TravelJSON.int(v)) }
                s36 = m
            }
            let got: TC.Inv.Checked = TC.Inv.checkS3a(frame: frame, shown13: s13, shown36: s36)
            let w = try XCTUnwrap(c["want"] as? [String: Any], name + ": want")
            XCTAssertEqual(got.violations.map(\.inv), TravelFiles.strings(w["violations"]), name + ": violations")
            XCTAssertEqual(got.violations.map(\.detail), TravelFiles.strings(w["details"]), name + ": details")
            let rep = try XCTUnwrap(w["repaired"] as? [String: Any], name + ": repaired")
            XCTAssertEqual(Self.canon(got.frame.change.map(TravelJSON.change)),
                           Self.canon(rep["change"] as? [String: Any]), name + ": repaired change")
            XCTAssertEqual(Self.canon(got.frame.trip.map(TravelJSON.trip)),
                           Self.canon(rep["trip"] as? [String: Any]), name + ": repaired trip")
            if got.violations.isEmpty { clean = true } else { fired = true }
        }
        XCTAssertTrue(fired, id + " has a violating case")
        XCTAssertTrue(clean, id + " has a clean case")
    }

    func test_inv13() throws { try s3aInv("INV-13", min: 5) }
    func test_inv14() throws { try s3aInv("INV-14", min: 4) }
    func test_inv36() throws { try s3aInv("INV-36", min: 5) }

    // MARK: the engine

    private static let a: Double = 1_797_000_000

    private static func ride(t: Double, legNo: Int = 0, legCount: Int = 2, phase: TC.RideIn.Phase = .riding,
                             trip: TC.TripIn? = TC.TripIn(lastArr: 1_797_004_200, walkAfterS: 300)) -> TC.RideIn {
        let leg = TC.RideIn.Leg(from: TC.StopRef(name: "Stop A", key: "stop:a"), to: TC.StopRef(name: "Stop B", key: "stop:b"),
                                kind: .bus, line: "5", plannedTripId: "T5a", plannedDep: a, plannedArr: a + 960)
        var r = TC.RideIn(t: t, tz: 3600, phase: phase, legNo: legNo, legCount: legCount, leg: leg, straightM: 2400,
                          routeVersion: 1)
        r.vehicle = TC.RideIn.Vehicle(tripId: "T5a", line: "5", kind: .bus, headsign: "B", title: "Bus 5", how: "gps")
        r.trip = trip
        return r
    }

    private static func change(t: Double, dep: Double = 1_797_001_200) -> TC.ChangeIn {
        let p = TC.ChangeIn.Ride(key: "T9a|1797001200|stop:b", line: "9", kind: .bus,
                                 from: TC.ChangeIn.Stop(name: "Stop B", key: "stop:b"), depSched: dep, arrSched: dep + 1200,
                                 callsAtLegEnd: true)
        return TC.ChangeIn(t: t, tz: 3600, nextLeg: 1, legCount: 2, arrive: TC.ChangeIn.Arrive(at: a + 960), planned: p)
    }

    /// The change event makes `frame.change` and `frame.trip`; the log line once per (ride, call); a look step keeps
    /// them; a ride step without a ride frame forgets the change.
    func test_engineChange() {
        var s = TC.State()
        _ = TC.step(&s, .ride(Self.ride(t: Self.a + 100)))
        let st: TC.Step = TC.step(&s, .change(Self.change(t: Self.a + 110)))
        XCTAssertEqual(st.violations, [])
        let c = st.frame.change
        XCTAssertEqual(c?.ride.key, "T9a|1797001200|stop:b")
        XCTAssertEqual(c?.call, TC.Change.pending)
        XCTAssertEqual(c?.fromLeg, 1)
        XCTAssertEqual(c?.toLeg, 2)
        XCTAssertEqual(st.frame.trip?.legsLeft, 1)
        XCTAssertEqual(st.frame.trip?.end?.at, Int(Self.a) + 2400, "the next ride's arrival is the end (last change)")
        XCTAssertEqual(st.frame.trip?.doorEnd, Int(Self.a) + 2700)
        let lines: [String] = st.effects.compactMap { (e: TC.Effect) -> String? in
            if case .log(_, let l) = e { return l }
            return nil
        }
        XCTAssertEqual(lines.filter { $0.hasPrefix("ride change · 1→2 bus 9 ") && $0.hasSuffix(" · pending") }.count, 1)
        // the same again: no second line
        let again: TC.Step = TC.step(&s, .clock(t: Self.a + 120, tz: 3600))
        let changeLines: Bool = again.effects.contains { (e: TC.Effect) -> Bool in
            if case .log(_, let l) = e { return l.hasPrefix("ride change") }
            return false
        }
        XCTAssertFalse(changeLines)
        XCTAssertNotNil(again.frame.change)
        // a ride that leaves no ride frame forgets the change
        let idle: TC.Step = TC.step(&s, .ride(Self.ride(t: Self.a + 130, phase: .idle, trip: nil)))
        XCTAssertNil(idle.frame.change)
        XCTAssertNil(idle.frame.trip)
        XCTAssertNil(s.change.last)
    }

    /// The window is made again at every clock event: the planned ride gone before you get there (by its timetable more
    /// than the 180 s look-out grace) is missed (never counted down), and the trip end falls away (never one from a ride
    /// you will not make).
    func test_engineMissedOnTheClock() {
        var s = TC.State()
        _ = TC.step(&s, .ride(Self.ride(t: Self.a + 100)))
        _ = TC.step(&s, .change(Self.change(t: Self.a + 110, dep: Self.a + 700)))
        let st: TC.Step = TC.step(&s, .clock(t: Self.a + 200, tz: 3600))
        XCTAssertEqual(st.frame.change?.call, TC.Change.missed)
        XCTAssertEqual(st.frame.change?.reason, TC.Change.outside)
        XCTAssertNil(TC.Project.activityS3a(st.frame, now: Self.a + 200, legacyChangeText: "x").changeLeaves)
        XCTAssertNil(st.frame.trip?.end)
        XCTAssertNil(st.frame.trip?.doorEnd)
        XCTAssertFalse(st.violations.contains { ["INV-13", "INV-14", "INV-36"].contains($0.inv) })
    }

    /// (S3a review, the F10 shape) The next bus has no live time and leaves by its timetable 120 s before you get off:
    /// it is still to come (the look-out of `MissCall.unsure`, 180 s), never missed straight away; with a fresh live
    /// departure at the same time it is missed (the 60 s edge); by its timetable 181 s before, missed too.
    func test_windowNoLiveLookOutGrace() {
        let off: Double = Self.a + 960
        func frame(_ dep: Double, live: Bool) -> TC.ChangeFrame? {
            var c: TC.ChangeIn = Self.change(t: off + 30, dep: dep)
            c.arrive = TC.ChangeIn.Arrive(at: off, off: true)
            if live, var p = c.planned {
                p.depTimes = [TC.TimeIn(owner: p.key, stopKey: "stop:b", at: dep, scheduled: dep, kind: .dep, source: .ovapi,
                                        asOf: off)]
                c.planned = p
            }
            return TC.Change.frame(off + 30, c, legNo: 1, notCalling: false)
        }
        let noLive = frame(off - 120, live: false)
        XCTAssertEqual(noLive?.call, TC.Change.pending)
        XCTAssertEqual(noLive?.inWindow, true)
        XCTAssertEqual(noLive?.instead, [])
        XCTAssertEqual(frame(off - 180, live: false)?.call, TC.Change.pending)
        XCTAssertEqual(frame(off - 181, live: false)?.call, TC.Change.missed)
        let live = frame(off - 120, live: true)
        XCTAssertEqual(live?.ride.dep?.source, .live)
        XCTAssertEqual(live?.call, TC.Change.missed)
        XCTAssertEqual(live?.reason, TC.Change.outside)
        XCTAssertEqual(frame(off - 60, live: true)?.call, TC.Change.pending)
    }

    /// (S3a review) A ride offered instead of a missed one is one you make: it leaves at or after when you are there plus
    /// the walk (at least 60 s), never one that left while you walked.
    func test_insteadYouMake() {
        let off: Double = Self.a + 960
        var c: TC.ChangeIn = Self.change(t: off + 30, dep: off - 600)
        c.arrive = TC.ChangeIn.Arrive(at: off, off: true)
        c.walkS = 120
        func option(_ key: String, _ dep: Double) -> TC.ChangeIn.Ride {
            TC.ChangeIn.Ride(key: key, line: "9", kind: .bus, from: TC.ChangeIn.Stop(name: "Stop B", key: "stop:b"),
                             depSched: dep, arrSched: dep + 1200, callsAtLegEnd: true)
        }
        c.options = [option("gone", off + 30), option("walk", off + 149), option("made", off + 150), option("later", off + 900)]
        let f = TC.Change.frame(off + 30, c, legNo: 1, notCalling: false)
        XCTAssertEqual(f?.call, TC.Change.missed)
        XCTAssertEqual(f?.instead.map(\.key), ["made", "later"])
        XCTAssertEqual(TC.Change.reachBy(off + 30, c), Int(off) + 150)
    }

    /// (S3a review, as Android) The host sends the time you need at the change as `walkS` (`ChangeGuide.needS`): the
    /// walk, or your learned change time (at most 2 min over the walk), never under a minute. A ride you'd make only by
    /// the bare walk isn't offered instead when you usually need longer.
    func test_insteadNeedsYourChangeTime() throws {
        XCTAssertEqual(ChangeGuide.needS(walk: 0, learned: nil), 60)
        XCTAssertEqual(ChangeGuide.needS(walk: 2, learned: nil), 120)
        XCTAssertEqual(ChangeGuide.needS(walk: 2, learned: 3.5), 210)
        XCTAssertEqual(ChangeGuide.needS(walk: 2, learned: 10), 240, "learned at most 2 min over the walk")
        let off: Double = Self.a + 960
        var c: TC.ChangeIn = Self.change(t: off + 30, dep: off - 600)
        c.arrive = TC.ChangeIn.Arrive(at: off, off: true)
        c.walkS = ChangeGuide.needS(walk: 2, learned: 3.5)
        func option(_ key: String, _ dep: Double) -> TC.ChangeIn.Ride {
            TC.ChangeIn.Ride(key: key, line: "9", kind: .bus, from: TC.ChangeIn.Stop(name: "Stop B", key: "stop:b"),
                             depSched: dep, arrSched: dep + 1200, callsAtLegEnd: true)
        }
        c.options = [option("byTheWalk", off + 150), option("youMake", off + 240)]
        let f = TC.Change.frame(off + 30, c, legNo: 1, notCalling: false)
        XCTAssertEqual(f?.instead.map(\.key), ["youMake"])
        XCTAssertEqual(TC.Change.reachBy(off + 30, c), Int(off) + 240)
        // the app's change snapshot sends it so (TripManager is not in the test target: read from its source)
        let text: String = try TravelFiles.source("ios/App/TripManager.swift")
        let r = try XCTUnwrap(try SourceScan.bodyRange(text, "func changeSnapshot\\("))
        XCTAssertTrue(SourceScan.slice(text, r).contains("c.walkS = ChangeGuide.needS("), "changeSnapshot sends the need")
    }
}
