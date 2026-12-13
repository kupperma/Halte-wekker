import XCTest

/// S6a (SPEC 4.12, 4.7, 5, 6 S6a): the dock machine (`TC.DockRules`, docs/travel/tc-dock-vectors.json: state, ask,
/// logs), Reach's best fix and at-stop bit (tc-reach-vectors.json `aboutS6a`: best, atStop) and INV-25, 26, 28
/// (tc-inv-vectors.json `aboutS6a`), shared with Android's TravelCoreTest. The event cases run through a fresh state with
/// `TC.step`, as the scenario runner does; per step the whole dock frame and the effects.
final class TravelS6aTests: XCTestCase {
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
        // (S6b adds timeToGo, notices, planWait, resume, widget and leaveAt: TravelS6bTests.test_sections)
        XCTAssertTrue(Set(dock.filter { $0.value is [Any] }.keys).isSuperset(of: ["state", "ask", "logs"]))
        let reach = try Self.file("tc-reach-vectors.json")
        XCTAssertTrue(Set(reach.filter { $0.value is [Any] }.keys).isSuperset(of: ["verdict", "best", "atStop"]))
        let inv = try Self.file("tc-inv-vectors.json")
        for s in ["INV-25", "INV-26", "INV-28"] {
            XCTAssertNotNil(inv[s] as? [Any], "tc-inv-vectors.json section " + s)
        }
    }

    // MARK: the dock machine (SPEC 4.12)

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

    func test_state() throws { try events("state", min: 9) }
    func test_ask() throws { try events("ask", min: 5) }
    func test_logs() throws { try events("logs", min: 6) }

    // MARK: Reach.best and the at-stop bit (SPEC 4.7 S6a)

    func test_best() throws {
        let cs = try Self.cases(try Self.file("tc-reach-vectors.json"), "best")
        XCTAssertGreaterThanOrEqual(cs.count, 8)
        for c in cs {
            let name: String = c["name"] as? String ?? ""
            let i = try XCTUnwrap(c["in"] as? [String: Any], name)
            var fixes: [TC.DockLookIn.Fix] = []
            for f in i["fixes"] as? [[String: Any]] ?? [] {
                fixes.append(TC.DockLookIn.Fix(metres: try XCTUnwrap(TravelJSON.num(f["metres"]), name),
                                               acc: try XCTUnwrap(TravelJSON.num(f["acc"]), name),
                                               age: try XCTUnwrap(TravelJSON.num(f["age"]), name)))
            }
            let got = TC.DockReach.best(fixes)
            if let w = c["want"] as? [String: Any] {
                XCTAssertEqual(got?.index, TravelJSON.int(w["index"]), name + ": index")
                XCTAssertEqual(got?.rough, w["rough"] as? Bool, name + ": rough")
            } else {
                XCTAssertNil(got?.index, name + ": no best fix")
            }
        }
    }

    func test_atStop() throws {
        let cs = try Self.cases(try Self.file("tc-reach-vectors.json"), "atStop")
        XCTAssertGreaterThanOrEqual(cs.count, 6)
        for c in cs {
            let name: String = c["name"] as? String ?? ""
            let i = try XCTUnwrap(c["in"] as? [String: Any], name)
            XCTAssertEqual(TC.DockReach.atStop(i["bit"] as? Bool ?? false, metres: TravelJSON.int(i["metres"])),
                           try XCTUnwrap(c["want"] as? Bool, name), name)
        }
    }

    // MARK: INV-25, 26, 28 (SPEC 5)

    /// A case: the dock frame after a step, the bit before it and the look's canWalk (INV-26's primary); the violations in order with key and detail, and the
    /// repaired frame.
    private func dockInv(_ id: String, min: Int) throws {
        let cs = try Self.cases(try Self.file("tc-inv-vectors.json"), id)
        XCTAssertGreaterThanOrEqual(cs.count, min, id)
        var fired = false
        var clean = false
        for c in cs {
            let name: String = id + "/" + (c["name"] as? String ?? "")
            let fo = try XCTUnwrap(c["frame"] as? [String: Any], name + ": frame")
            let t: Int = try XCTUnwrap(TravelJSON.int(fo["t"]), name + ": t")
            let d: TC.DockFrame = try TravelJSON.dockFrameIn(try XCTUnwrap(fo["dock"] as? [String: Any], name + ": dock"), name)
            let bit: Bool = c["bitBefore"] as? Bool ?? false
            let canWalk: Bool = c["canWalk"] as? Bool ?? false
            let found: [TC.Violation] = TC.DockRules.check(d, t: t, bitBefore: bit, canWalk: canWalk)
            let w = try XCTUnwrap(c["want"] as? [String: Any], name + ": want")
            let want: [[String: Any]] = w["violations"] as? [[String: Any]] ?? []
            XCTAssertEqual(found.map(\.inv), want.map { $0["inv"] as? String ?? "" }, name + ": violations")
            XCTAssertEqual(found.map(\.key), want.map { $0["key"] as? String ?? "" }, name + ": keys")
            XCTAssertEqual(found.map(\.detail), want.map { $0["detail"] as? String ?? "" }, name + ": details")
            var fixed: TC.DockFrame = d
            if !found.isEmpty { TC.DockRules.repair(&fixed, found: found, bitBefore: bit, canWalk: canWalk) }
            let rep = try XCTUnwrap(w["repaired"] as? [String: Any], name + ": repaired")
            let rf = try XCTUnwrap(rep["frame"] as? [String: Any], name + ": repaired frame")
            XCTAssertEqual(Self.canon(["t": t, "dock": TravelJSON.dock(fixed)] as [String: Any]), Self.canon(rf),
                           name + ": repaired frame")
            if found.isEmpty { clean = true } else { fired = true }
        }
        XCTAssertTrue(fired, id + " has a violating case")
        XCTAssertTrue(clean, id + " has a clean case")
    }

    func test_inv25() throws { try dockInv("INV-25", min: 6) }
    func test_inv26() throws { try dockInv("INV-26", min: 6) }
    func test_inv28() throws { try dockInv("INV-28", min: 2) }

    /// Each S6a invariant's guard word (SPEC 2.5: a repair only degrades).
    func test_guardWords() {
        XCTAssertEqual(TC.Inv.repairWords("INV-25"), "may be late")
        XCTAssertEqual(TC.Inv.repairWords("INV-26"), "at-stop recomputed")
        XCTAssertEqual(TC.Inv.repairWords("INV-28"), "needs location")
    }

    // MARK: own checks

    private let dep: Double = 1_797_001_200

    private func trip(_ id: String = "T6a", dep: Double? = nil) -> TC.DoorTripIn {
        let d: Double = dep ?? self.dep
        return TC.DoorTripIn(rides: [TC.DoorTripIn.Ride(trip: id, line: "6", from: "stop:s", dep: d)], start: d - 300,
                             end: d + 1200)
    }

    private func taken(at t: Double) -> TC.State {
        var s = TC.State()
        _ = TC.step(&s, .user(TC.UserIn(t: t, take: trip(), tz: 3600)))
        return s
    }

    private func look(metres: Double, acc: Double = 15, age: Double = 5) -> TC.DockLookIn {
        TC.DockLookIn(fixes: [TC.DockLookIn.Fix(metres: metres, acc: acc, age: age)])
    }

    private func dockLines(_ r: TC.Step) -> [String] {
        r.effects.compactMap { e in
            if case .log(_, let l) = e, l.hasPrefix("ride dock ·") { return l }
            return nil
        }
    }

    /// A look with no trips is not an answer: the best stays as the last answer left it, and no `want` is asked.
    func test_lookIsNotAnAnswer() {
        var s = taken(at: dep - 600)
        let other: TC.DoorTripIn = trip("T6b", dep: dep + 900)
        _ = TC.step(&s, .dock(TC.DockIn(t: dep - 590, tz: 3600, trips: [trip(), other], best: 1)))
        XCTAssertEqual(s.dock.best, TC.Keys.tripKey(other))
        let r: TC.Step = TC.step(&s, .dock(TC.DockIn(t: dep - 580, tz: 3600, answer: false, look: look(metres: 400))))
        XCTAssertEqual(s.dock.best, TC.Keys.tripKey(other), "the best stays")
        XCTAssertFalse(r.effects.contains { if case .want = $0 { return true } else { return false } }, "no want")
        XCTAssertEqual(r.frame.dock?.metres, 400)
        XCTAssertEqual(r.frame.dock?.state, "watching")
    }

    /// The bit holds between enter (120 m) and leave (200 m), with no repair and one line per change; a later clock ages
    /// the fix until it is no best fix and the bit goes off.
    func test_bitAndAging() {
        var s = taken(at: dep - 600)
        var r: TC.Step = TC.step(&s, .dock(TC.DockIn(t: dep - 500, tz: 3600, answer: false, look: look(metres: 100))))
        XCTAssertEqual(r.frame.dock?.atStop, true)
        XCTAssertEqual(r.frame.dock?.state, "atStop")
        XCTAssertEqual(dockLines(r).count, 1, "\(dockLines(r))")
        r = TC.step(&s, .dock(TC.DockIn(t: dep - 490, tz: 3600, answer: false, look: look(metres: 180))))
        XCTAssertEqual(r.frame.dock?.atStop, true, "kept inside 200 m")
        XCTAssertEqual(r.violations, [])
        XCTAssertEqual(dockLines(r), [], "unchanged: no line")
        r = TC.step(&s, .clock(t: dep - 420, tz: 3600))
        XCTAssertEqual(r.frame.dock?.fixAge, 75, "the fix aged with the clock")
        XCTAssertEqual(r.frame.dock?.rough, true, "older than 60 s: rough")
        r = TC.step(&s, .clock(t: dep - 360, tz: 3600))
        XCTAssertNil(r.frame.dock?.metres, "older than 120 s: no best fix")
        XCTAssertEqual(r.frame.dock?.atStop, false)
        XCTAssertEqual(r.violations, [])
    }

    /// No location is "Allow location", never ended (dock-10).
    func test_deniedNeedsLocation() {
        var s = taken(at: dep - 600)
        let r: TC.Step = TC.step(&s, .dock(TC.DockIn(t: dep - 500, tz: 3600, answer: false,
                                                     look: TC.DockLookIn(permission: "denied", watching: false))))
        XCTAssertEqual(r.frame.dock?.state, "needsLocation")
        XCTAssertEqual(r.frame.dock?.primary, "allowLocation")
        XCTAssertEqual(r.violations, [])
    }

    /// The look goes with the docked key: a new take shows no S6a part until the next look.
    func test_lookDroppedOnKeyChange() {
        var s = taken(at: dep - 600)
        _ = TC.step(&s, .dock(TC.DockIn(t: dep - 500, tz: 3600, answer: false, look: look(metres: 100))))
        let r: TC.Step = TC.step(&s, .user(TC.UserIn(t: dep - 490, take: trip("T6c", dep: dep + 600), tz: 3600)))
        XCTAssertNil(r.frame.dock?.verdict)
        XCTAssertNil(s.dock.look)
        XCTAssertFalse(s.dock.atStop)
    }
}
