import XCTest

/// S6b (SPEC 4.7, 4.12, 5 INV-27, 6 S6b): one leave clock. `TC.Reach.leaveAt` / `leaveWords` (tc-reach-vectors.json
/// `leaveAt`), the dock's Time to go and notices through `TC.step` (tc-dock-vectors.json `timeToGo`, `notices`), the
/// whole-frame projections (`planWait`, `resume`, `widget`; tc-project-vectors.json `widget`) and INV-27
/// (tc-inv-vectors.json `INV-27`), shared with Android's TravelCoreTest. The scenarios (tc-scenarios-s6b.json, F17) run in
/// TravelScenarioTests once s6b ships.
final class TravelS6bTests: XCTestCase {
    private static func file(_ name: String) throws -> [String: Any] {
        try TravelFiles.object(name)
    }

    private static func cases(_ v: [String: Any], _ section: String) throws -> [[String: Any]] {
        try XCTUnwrap(v[section] as? [[String: Any]], "section " + section)
    }

    private static func canon(_ o: Any?) -> String {
        guard let x = o, !(x is NSNull) else { return "null" }
        return TravelJSON.canonical(x)
    }

    /// An effect as the shared files write it: a log line without its field-log kind.
    private static func shared(_ e: [String: Any]) -> [String: Any] {
        var x = e
        if x["kind"] as? String == "log" { x["logKind"] = nil }
        return x
    }

    // MARK: sections

    func test_sections() throws {
        let dock = try Self.file("tc-dock-vectors.json")
        XCTAssertEqual(Set(dock.filter { $0.value is [Any] }.keys),
                       ["state", "ask", "logs", "timeToGo", "notices", "planWait", "resume", "widget"])
        let reach = try Self.file("tc-reach-vectors.json")
        XCTAssertEqual(Set(reach.filter { $0.value is [Any] }.keys), ["verdict", "best", "atStop", "leaveAt"])
        XCTAssertNotNil(try Self.file("tc-inv-vectors.json")["INV-27"] as? [Any], "tc-inv-vectors.json section INV-27")
        XCTAssertNotNil(try Self.file("tc-project-vectors.json")["widget"] as? [Any], "tc-project-vectors.json section widget")
    }

    // MARK: the leave clock (SPEC 4.7)

    func test_leaveAt() throws {
        let cs = try Self.cases(try Self.file("tc-reach-vectors.json"), "leaveAt")
        XCTAssertGreaterThanOrEqual(cs.count, 10)
        for c in cs {
            let name: String = "leaveAt/" + (c["name"] as? String ?? "")
            let i = try XCTUnwrap(c["in"] as? [String: Any], name + ": in")
            let w = try XCTUnwrap(c["want"] as? [String: Any], name + ": want")
            var walk: TC.WalkIn?
            if let o = i["walk"] as? [String: Any] {
                walk = TC.WalkIn(speedMps: TravelJSON.num(o["speedMps"]), walks: TravelJSON.int(o["walks"]) ?? 0,
                                 plannerSpeedMps: TravelJSON.num(o["plannerSpeedMps"]) ?? 0)
            }
            let dep: Int = try XCTUnwrap(TravelJSON.int(i["depAt"]), name + ": depAt")
            let wb: Int = try XCTUnwrap(TravelJSON.int(i["walkBefore"]), name + ": walkBefore")
            let metres: Int? = TravelJSON.int(i["metres"])
            let now: Double = try XCTUnwrap(TravelJSON.num(i["now"]), name + ": now")
            let tz: Int = TravelJSON.int(i["tz"]) ?? 3600
            let la: Int = TC.Reach.leaveAt(depAt: dep, walkBefore: wb, metres: metres, walk: walk)
            XCTAssertEqual(la, TravelJSON.int(w["leaveAt"]), name + ": leaveAt")
            XCTAssertEqual(TC.Reach.leaveWords(la, t: now, tz: tz), w["leaveWords"] as? String, name + ": leaveWords")
            let sh: WalkPlan.Shown = TC.Reach.shown(walkBefore: wb, metres: metres, walk: walk)
            XCTAssertEqual(sh.walk, TravelJSON.int(w["walk"]), name + ": walk")
            XCTAssertEqual(sh.spare, TravelJSON.int(w["spare"]), name + ": spare")
            XCTAssertEqual(sh.learned, w["learned"] as? Bool, name + ": learned")
        }
    }

    // MARK: Time to go and the dock notices (SPEC 4.12 S6b)

    /// The event cases: per step the whole dock frame, the effects in order and the violations.
    private func events(_ section: String, min: Int) throws {
        let cs = try Self.cases(try Self.file("tc-dock-vectors.json"), section)
        XCTAssertGreaterThanOrEqual(cs.count, min, section)
        for c in cs {
            let name: String = section + "/" + (c["name"] as? String ?? "")
            let input = try XCTUnwrap(c["in"] as? [String: Any], name + ": in")
            let ev = TravelScenarioRunner.events(input, name)
            XCTAssertEqual(ev.failures, [], name + ": events")
            let r = TravelScenarioRunner.run(ev.list, name)
            XCTAssertEqual(r.failures, [], name + ": run")
            let w = try XCTUnwrap(c["want"] as? [String: Any], name + ": want")
            let steps = try XCTUnwrap(w["steps"] as? [[String: Any]], name + ": steps")
            XCTAssertEqual(r.results.count, steps.count, name + ": steps")
            for (i, (got, want)) in zip(r.results, steps).enumerated() {
                let at: String = name + " step \(i)"
                XCTAssertEqual(TC.Num.whole(got.t), TravelJSON.int(want["t"]), at + ": t")
                XCTAssertEqual(Self.canon(got.frame["dock"]), Self.canon(want["dock"]), at + ": dock")
                XCTAssertEqual(Self.canon(got.effects.map(Self.shared)), Self.canon(want["effects"] ?? []), at + ": effects")
                XCTAssertEqual(got.violations, TravelFiles.strings(want["violations"]), at + ": violations")
            }
        }
    }

    func test_timeToGo() throws { try events("timeToGo", min: 10) }
    func test_notices() throws { try events("notices", min: 6) }

    // MARK: the whole-frame projections

    /// A projection case: in {frame}, want the projection's JSON or null.
    private func projections(_ file: String, _ section: String, min: Int) throws {
        let cs = try Self.cases(try Self.file(file), section)
        XCTAssertGreaterThanOrEqual(cs.count, min, section)
        var some = false
        var none = false
        for c in cs {
            let name: String = section + "/" + (c["name"] as? String ?? "")
            let i = try XCTUnwrap(c["in"] as? [String: Any], name + ": in")
            let f: TC.Frame = try TravelJSON.frameIn(try XCTUnwrap(i["frame"] as? [String: Any], name + ": frame"), name)
            let got: [String: Any]? = TravelScenarioRunner.projectionS6b(section, f)
            XCTAssertEqual(Self.canon(got), Self.canon(c["want"]), name)
            if got == nil { none = true } else { some = true }
        }
        XCTAssertTrue(some, section + " has a case with a value")
        XCTAssertTrue(none, section + " has a case without one")
    }

    func test_planWait() throws { try projections("tc-dock-vectors.json", "planWait", min: 3) }
    func test_resume() throws { try projections("tc-dock-vectors.json", "resume", min: 7) }
    func test_widget() throws { try projections("tc-dock-vectors.json", "widget", min: 4) }
    func test_projectWidget() throws { try projections("tc-project-vectors.json", "widget", min: 4) }

    // MARK: INV-27 (SPEC 5)

    /// A case: the dock frame after a step, its time zone, the step's notices and told before it; the violations in order
    /// with key and detail, and the repaired frame and notices.
    func test_inv27() throws {
        let cs = try Self.cases(try Self.file("tc-inv-vectors.json"), "INV-27")
        XCTAssertGreaterThanOrEqual(cs.count, 4)
        var fired = false
        var clean = false
        for c in cs {
            let name: String = "INV-27/" + (c["name"] as? String ?? "")
            let fo = try XCTUnwrap(c["frame"] as? [String: Any], name + ": frame")
            let t: Int = try XCTUnwrap(TravelJSON.int(fo["t"]), name + ": t")
            let d: TC.DockFrame = try TravelJSON.dockFrameIn(try XCTUnwrap(fo["dock"] as? [String: Any], name + ": dock"), name)
            let tz: Int = TravelJSON.int(c["tz"]) ?? 3600
            var ns: [TC.Effect] = try TravelJSON.effectsIn(c["notices"] as? [[String: Any]] ?? [], name)
            let toldBefore: Set<String> = Set(TravelFiles.strings(c["toldBefore"]))
            let found: [TC.Violation] = TC.DockRules.check27(d, t: t, tz: tz, notices: ns, toldBefore: toldBefore)
            let w = try XCTUnwrap(c["want"] as? [String: Any], name + ": want")
            let want: [[String: Any]] = w["violations"] as? [[String: Any]] ?? []
            XCTAssertEqual(found.map(\.inv), want.map { $0["inv"] as? String ?? "" }, name + ": violations")
            XCTAssertEqual(found.map(\.key), want.map { $0["key"] as? String ?? "" }, name + ": keys")
            XCTAssertEqual(found.map(\.detail), want.map { $0["detail"] as? String ?? "" }, name + ": details")
            var fixed: TC.DockFrame = d
            if !found.isEmpty { TC.DockRules.repair27(&fixed, notices: &ns, found: found, t: t, tz: tz) }
            let rep = try XCTUnwrap(w["repaired"] as? [String: Any], name + ": repaired")
            let rf = try XCTUnwrap(rep["frame"] as? [String: Any], name + ": repaired frame")
            XCTAssertEqual(Self.canon(["t": t, "dock": TravelJSON.dock(fixed)] as [String: Any]), Self.canon(rf),
                           name + ": repaired frame")
            XCTAssertEqual(Self.canon(ns.map(TravelJSON.effect)), Self.canon(rep["notices"] ?? []), name + ": repaired notices")
            if found.isEmpty { clean = true } else { fired = true }
        }
        XCTAssertTrue(fired, "INV-27 has a violating case")
        XCTAssertTrue(clean, "INV-27 has a clean case")
    }

    /// INV-27's guard word (SPEC 2.5: a repair only degrades: the words recomputed, a broken notice dropped).
    func test_guardWord() {
        XCTAssertEqual(TC.Inv.repairWords("INV-27"), "recomputed")
    }

    // MARK: the S6b scenarios before the claims reach s6b

    /// tc-scenarios-s6b.json (with s6b-sparse-clock-time-to-go and s6b-relaunch) and F17, in each of their modes, through
    /// `TC.step` with every invariant after every event, as TravelScenarioTests.test_all runs a shipped step's. Until
    /// tc-claims.json's `current` reaches s6b the coverage test does not run them, so this does; from then on both do.
    func test_scenarios() throws {
        let file = try TravelFiles.object("tc-scenarios-s6b.json")
        let field = try XCTUnwrap(try TravelFiles.object("tc-field-rides.json")["scenarios"] as? [[String: Any]],
                                  "tc-field-rides.json scenarios")
        let list: [[String: Any]] = (file["scenarios"] as? [[String: Any]] ?? []) + field.filter { $0["step"] as? String == "s6b" }
        let ids: Set<String> = Set(list.compactMap { $0["id"] as? String })
        for id in ["s6b-sparse-clock-time-to-go", "s6b-relaunch", "F17"] {
            XCTAssertTrue(ids.contains(id), "the S6b case " + id)
        }
        let r = TravelScenarioTests.runScenarios(step: "s6b", list)
        XCTAssertGreaterThan(r.ran, 0)
        XCTAssertEqual(r.bad, [], "s6b scenarios:\n" + r.bad.joined(separator: "\n"))
    }

    // MARK: the rules on their own

    private func trip(_ id: String = "T6b", dep: Double = 1_797_003_600) -> TC.DoorTripIn {
        TC.DoorTripIn(rides: [TC.DoorTripIn.Ride(trip: id, line: "5", from: "S1", dep: dep)], start: dep - 360, end: dep + 1200)
    }

    private func taken(at t: Double) -> TC.State {
        var s = TC.State()
        _ = TC.step(&s, .user(TC.UserIn(t: t, take: trip(), tz: 3600)))
        return s
    }

    private func look(walkBefore: Int? = 6, metres: Double = 400) -> TC.DockLookIn {
        var l = TC.DockLookIn(fixes: [TC.DockLookIn.Fix(metres: metres, acc: 15, age: 5)],
                              walk: TC.WalkIn(walks: 0, plannerSpeedMps: 1.25))
        l.walkBefore = walkBefore
        l.stop = "Stop S1"
        l.what = "bus 5"
        return l
    }

    private func notices(_ r: TC.Step) -> [String] {
        r.effects.compactMap { if case .notice(let id, _, _, _) = $0 { return id } else { return nil } }
    }

    /// Time to go fires once, at the first event from leaveAt - 60, and the told set keeps it from a second one.
    func test_timeToGoOnce() {
        var s = taken(at: 1_797_002_000)
        let early = TC.step(&s, .dock(TC.DockIn(t: 1_797_003_100, tz: 3600, answer: false, look: look())))
        XCTAssertEqual(early.frame.dock?.leaveAt, 1_797_003_240)
        XCTAssertEqual(notices(early), [])
        let go = TC.step(&s, .dock(TC.DockIn(t: 1_797_003_190, tz: 3600, answer: false, look: look())))
        XCTAssertEqual(notices(go), ["dock.timeToGo|T6b|1797003600|S1"])
        XCTAssertEqual(go.frame.dock?.told, ["dock.timeToGo|T6b|1797003600|S1"])
        let again = TC.step(&s, .dock(TC.DockIn(t: 1_797_003_250, tz: 3600, answer: false, look: look())))
        XCTAssertEqual(notices(again), [])
        XCTAssertEqual(again.violations, [])
    }

    /// A look without walkBefore is an S6a look: no leave clock, no notices (every S6a frame holds unchanged).
    func test_s6aLookHasNoClock() {
        var s = taken(at: 1_797_002_000)
        let r = TC.step(&s, .dock(TC.DockIn(t: 1_797_003_190, tz: 3600, answer: false, look: look(walkBefore: nil))))
        XCTAssertNil(r.frame.dock?.leaveAt)
        XCTAssertNil(r.frame.dock?.leaveWords)
        XCTAssertEqual(notices(r), [])
    }

    /// Only good news comes without a sound (GoStore posts the quiet kinds silently).
    func test_quietKinds() {
        XCTAssertEqual(TC.DockRules.quietKinds, ["onTimeAgain"])
    }
}
