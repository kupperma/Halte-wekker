import XCTest

/// S7 (SPEC 4.13, 5 INV-29..32, 6 S7): the itinerary. Edits through `TC.step` (tc-itinerary-vectors.json `apply`,
/// `meant`, `reset`: per step the itinerary frame, the edit and offer effects, the log lines, the violations and whether a
/// change frame is there), the RebuildGate (`rebuildGate`), the host rules (`wrongBusFix`, `onwardPlan`) and INV-29..32
/// (tc-inv-vectors.json `aboutS7`), shared with Android's TravelCoreTest. The scenarios (tc-scenarios-s7.json with
/// s7-relaunch, and the field cases of step s7) run here and in TravelScenarioTests once s7 ships.
final class TravelS7Tests: XCTestCase {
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

    /// want.violations: a list of {inv, key, detail}.
    private static func violations(_ o: Any?) -> [[String]] {
        (o as? [[String: Any]] ?? []).map { v in
            [v["inv"] as? String ?? "", v["key"] as? String ?? "", v["detail"] as? String ?? ""]
        }
    }

    /// A case's inputs (`in`).
    private static func input(_ c: [String: Any], _ name: String) throws -> [String: Any] {
        try XCTUnwrap(c["in"] as? [String: Any], name + ": in")
    }

    /// The S7 log lines (the vectors pin those, as Android's ItineraryTest).
    private static func s7Lines(_ ls: [String]) -> [String] {
        ls.filter { $0.hasPrefix("ride edit") || $0.hasPrefix("ride guard") }
    }

    private static func triples(_ vs: [TC.Violation]) -> [[String]] {
        vs.map { [$0.inv, $0.key, $0.detail] }
    }

    // MARK: sections

    func test_sections() throws {
        let it = try Self.file("tc-itinerary-vectors.json")
        XCTAssertEqual(Set(it.filter { $0.value is [Any] }.keys),
                       ["apply", "meant", "reset", "rebuildGate", "wrongBusFix", "onwardPlan"])
        let inv = try Self.file("tc-inv-vectors.json")
        for s in ["INV-29", "INV-30", "INV-31", "INV-32"] {
            XCTAssertNotNil(inv[s] as? [Any], "tc-inv-vectors.json section " + s)
        }
    }

    // MARK: edits through the engine

    /// A sequence: the events through a fresh state; per step the itinerary (absent: none), the edit and offer effects,
    /// all log lines, the violations and whether a change frame is there.
    private func sequences(_ section: String, min: Int) throws {
        let cs = try Self.cases(try Self.file("tc-itinerary-vectors.json"), section)
        XCTAssertGreaterThanOrEqual(cs.count, min, section)
        for c in cs {
            let name: String = section + "/" + (c["name"] as? String ?? "")
            let ev = TravelScenarioRunner.events(try Self.input(c, name), name)
            XCTAssertEqual(ev.failures, [], name + ": events")
            let r = TravelScenarioRunner.run(ev.list, name)
            XCTAssertEqual(r.failures, [], name + ": run")
            let want = try XCTUnwrap(c["want"] as? [[String: Any]], name + ": want")
            XCTAssertEqual(r.results.count, want.count, name + ": steps")
            for (i, (got, w)) in zip(r.results, want).enumerated() {
                let at: String = name + " step \(i)"
                XCTAssertEqual(Self.canon(got.frame["itinerary"]), Self.canon(w["itinerary"]), at + ": itinerary")
                let made: [[String: Any]] = got.effects.filter { ["edit", "offer"].contains($0["kind"] as? String ?? "") }
                XCTAssertEqual(Self.canon(made), Self.canon(w["effects"] ?? []), at + ": effects")
                XCTAssertEqual(Self.s7Lines(got.logs), TravelFiles.strings(w["logs"]), at + ": logs")
                XCTAssertEqual(got.violations, TravelFiles.strings(w["viol"]), at + ": violations")
                XCTAssertEqual(got.frame["change"] != nil, w["change"] as? Bool ?? false, at + ": change frame")
            }
        }
    }

    func test_apply() throws { try sequences("apply", min: 8) }
    func test_meant() throws { try sequences("meant", min: 3) }
    func test_reset() throws { try sequences("reset", min: 3) }

    // MARK: the RebuildGate

    func test_rebuildGate() throws {
        let cs = try Self.cases(try Self.file("tc-itinerary-vectors.json"), "rebuildGate")
        XCTAssertGreaterThanOrEqual(cs.count, 20)
        var passed = false
        var refused = false
        for c0 in cs {
            let name: String = "rebuildGate/" + (c0["name"] as? String ?? "")
            let c: [String: Any] = try Self.input(c0, name)
            let g: TC.GateIn = TravelJSON.gateIn(try XCTUnwrap(c["gate"] as? [String: Any], name + ": gate"))
            let got: String? = TC.Itinerary.gate(g, how: c["how"] as? String, liveEnd: TravelJSON.num(c["liveEnd"]),
                                                 changesNew: TravelJSON.int(c["changesNew"]) ?? 0,
                                                 changesNow: TravelJSON.int(c["changesNow"]) ?? 0)
            XCTAssertEqual(got, c0["want"] as? String, name)
            if got == nil { passed = true } else { refused = true }
        }
        XCTAssertTrue(passed && refused, "rebuildGate has cases that pass and cases refused")
    }

    // MARK: the host rules

    private static func way(_ o: [String: Any]) -> TC.Itinerary.Way {
        let rides: [TC.Itinerary.Way.Ride] = (o["rides"] as? [[String: Any]] ?? []).map {
            TC.Itinerary.Way.Ride(trip: $0["trip"] as? String ?? "", to: $0["to"] as? String ?? "")
        }
        return TC.Itinerary.Way(rides: rides, last: point(o["last"]))
    }

    private static func point(_ o: Any?) -> TC.Itinerary.Point? {
        guard let p = o as? [String: Any], let la = TravelJSON.num(p["lat"]), let lo = TravelJSON.num(p["lon"]) else { return nil }
        return TC.Itinerary.Point(lat: la, lon: lo)
    }

    func test_wrongBusFix() throws {
        let cs = try Self.cases(try Self.file("tc-itinerary-vectors.json"), "wrongBusFix")
        XCTAssertGreaterThanOrEqual(cs.count, 6)
        for c0 in cs {
            let name: String = "wrongBusFix/" + (c0["name"] as? String ?? "")
            let c: [String: Any] = try Self.input(c0, name)
            let ways: [TC.Itinerary.Way] = (c["ways"] as? [[String: Any]] ?? []).map(Self.way)
            let got: Int? = TC.Itinerary.wrongBusFix(vehicle: c["vehicle"] as? String ?? "", ways: ways,
                                                     callsAhead: TravelFiles.strings(c["callsAhead"]))
            XCTAssertEqual(got, TravelJSON.int(c0["want"]), name)
        }
    }

    func test_onwardPlan() throws {
        let cs = try Self.cases(try Self.file("tc-itinerary-vectors.json"), "onwardPlan")
        XCTAssertGreaterThanOrEqual(cs.count, 7)
        for c0 in cs {
            let name: String = "onwardPlan/" + (c0["name"] as? String ?? "")
            let c: [String: Any] = try Self.input(c0, name)
            let ways: [TC.Itinerary.Way] = (c["ways"] as? [[String: Any]] ?? []).map(Self.way)
            XCTAssertEqual(TC.Itinerary.onward(ways: ways, dest: Self.point(c["dest"])), TravelJSON.int(c0["want"]), name)
        }
    }

    // MARK: INV-29..32 (SPEC 5)

    private static func itin(_ o: Any?) -> TC.ItinFrame? {
        guard let d = o as? [String: Any] else { return nil }
        return TravelJSON.itineraryIn(d)
    }

    private static func editOf(_ o: Any?, _ name: String) throws -> TC.EditIn {
        let ev = try XCTUnwrap(o as? [String: Any], name + ": event")
        let e = try XCTUnwrap(ev["edit"] as? [String: Any], name + ": edit")
        return try TravelJSON.editIn(e, name, t: TravelJSON.num(ev["t"]) ?? 0)
    }

    private func inv(_ k: String, min: Int) throws {
        let cs = try Self.cases(try Self.file("tc-inv-vectors.json"), k)
        XCTAssertGreaterThanOrEqual(cs.count, min, k)
        var fired = false
        var clean = false
        for c0 in cs {
            let name: String = k + "/" + (c0["name"] as? String ?? "")
            let c: [String: Any] = try Self.input(c0, name)
            let w = try XCTUnwrap(c0["want"] as? [String: Any], name + ": want")
            let it: TC.ItinFrame? = Self.itin(c["itinerary"])
            var found: [TC.Violation] = []
            switch k {
            case "INV-29":
                found = TC.Itinerary.check29(it)
                let fixed = TC.Itinerary.repair(prev: nil, it: it, effects: [], found: found)
                XCTAssertEqual(Self.canon(fixed.it.map(TravelJSON.itinerary)), Self.canon(w["itinerary"]), name + ": itinerary")
            case "INV-30":
                found = TC.Itinerary.check30(it)
                let user: [TC.ItinLeg] = (c["userLegs"] as? [[String: Any]] ?? []).map(TravelJSON.itinLegIn)
                let fixed = TC.Itinerary.repair(prev: nil, it: it, effects: [], found: found, userLegs: user)
                XCTAssertEqual(Self.canon(fixed.it.map(TravelJSON.itinerary)), Self.canon(w["itinerary"]), name + ": itinerary")
            case "INV-31":
                let prev: TC.ItinFrame? = Self.itin(c["prev"])
                let e: TC.EditIn = try Self.editOf(c["event"], name)
                found = TC.Itinerary.check31(prev: prev, it: it, edit: e)
                let fixed = TC.Itinerary.repair(prev: prev, it: it, effects: [], found: found, edit: e)
                XCTAssertEqual(Self.canon(fixed.it.map(TravelJSON.itinerary)), Self.canon(w["itinerary"]), name + ": itinerary")
            default:
                let e: TC.EditIn = try Self.editOf(c["event"], name)
                let effects: [TC.Effect] = try TravelJSON.effectsIn(c["effects"] as? [[String: Any]] ?? [], name)
                found = TC.Itinerary.check32(edit: e, effects: effects, how: c["how"] as? String,
                                             liveEnd: TravelJSON.num(c["liveEnd"]),
                                             changesNow: TravelJSON.int(c["changesNow"]) ?? 0)
                let fixed = TC.Itinerary.repair(prev: nil, it: nil, effects: effects, found: found, edit: e)
                XCTAssertEqual(Self.canon(fixed.effects.map(TravelJSON.effect)), Self.canon(w["effects"] ?? []),
                               name + ": effects")
            }
            XCTAssertEqual(Self.triples(found), Self.violations(w["violations"]), name + ": violations")
            if found.isEmpty { clean = true } else { fired = true }
        }
        XCTAssertTrue(fired, k + " has a violating case")
        XCTAssertTrue(clean, k + " has a clean case")
    }

    func test_inv29() throws { try inv("INV-29", min: 3) }
    func test_inv30() throws { try inv("INV-30", min: 3) }
    func test_inv31() throws { try inv("INV-31", min: 4) }
    func test_inv32() throws { try inv("INV-32", min: 4) }

    func test_guardWords() {
        XCTAssertEqual(TC.Inv.repairWords("INV-29"), "dropped")
        XCTAssertEqual(TC.Inv.repairWords("INV-30"), "recomputed")
        XCTAssertEqual(TC.Inv.repairWords("INV-31"), "restored")
        XCTAssertEqual(TC.Inv.repairWords("INV-32"), "edit refused")
    }

    // MARK: the S7 scenarios before the claims reach s7

    /// tc-scenarios-s7.json (with s7-relaunch) and the field cases of step s7, in each of their modes, through `TC.step`
    /// with every invariant after every event, as TravelScenarioTests.test_all runs a shipped step's.
    func test_scenarios() throws {
        let file = try TravelFiles.object("tc-scenarios-s7.json")
        let field = try XCTUnwrap(try TravelFiles.object("tc-field-rides.json")["scenarios"] as? [[String: Any]],
                                  "tc-field-rides.json scenarios")
        let list: [[String: Any]] = (file["scenarios"] as? [[String: Any]] ?? []) + field.filter { $0["step"] as? String == "s7" }
        let ids: Set<String> = Set(list.compactMap { $0["id"] as? String })
        XCTAssertTrue(ids.contains("s7-relaunch"), "the S7 case s7-relaunch")
        let r = TravelScenarioTests.runScenarios(step: "s7", list)
        XCTAssertGreaterThan(r.ran, 0)
        XCTAssertEqual(r.bad, [], "s7 scenarios:\n" + r.bad.joined(separator: "\n"))
    }

    // MARK: the rules on their own

    private static let t0: Double = 1_797_000_000

    private static func legs(_ xs: [(String, String)]) -> [TC.EditLeg] {
        xs.map { TC.EditLeg(ride: $0.0, line: "", to: $0.1) }
    }

    private static func took(_ s: inout TC.State) -> TC.Step {
        TC.step(&s, .edit(TC.EditIn(t: t0, kind: "take", by: "user", legs: legs([("T1", "stop:b"), ("T2", "stop:z")]),
                                    dest: "place:z")))
    }

    private static func lines(_ r: TC.Step) -> [String] {
        r.effects.compactMap { if case .log(_, let l) = $0 { return l } else { return nil } }
    }

    /// An engine stay-on without a confirmed vehicle: one refused line, the itinerary as it was, no edit to write; the
    /// same refusal again writes no second line.
    func test_stayOnUnconfirmedRefused() {
        var s = TC.State()
        let first = Self.took(&s)
        let g = TC.GateIn(how: "times", confirmedS: nil, legAgeS: 600, toStopM: 3000, toStopS: 600, newEnd: Self.t0 + 1200,
                          liveEnd: Self.t0 + 1500)
        let e = TC.EditIn(t: Self.t0 + 60, kind: "stayOn", by: "engine", at: 1,
                          legs: Self.legs([("T1", "stop:c"), ("T3", "stop:z")]), gate: g)
        let r = TC.step(&s, .edit(e))
        XCTAssertNil(TC.Itinerary.applied(r.effects))
        XCTAssertEqual(r.frame.itinerary, first.frame.itinerary)
        XCTAssertEqual(Self.lines(r).filter { $0.hasPrefix("ride edit") },
                       ["ride edit · refused stayOn → stop:z · not confirmed · by engine"])
        var again = e
        again.t = Self.t0 + 120
        XCTAssertEqual(Self.lines(TC.step(&s, .edit(again))).filter { $0.hasPrefix("ride edit") }, [])
    }

    /// `meant(k)` reads the frame: the ride of your latest version for absolute leg k; an engine edit leaves it.
    func test_meantFromTheFrame() {
        var s = TC.State()
        _ = Self.took(&s)
        let r = TC.step(&s, .edit(TC.EditIn(t: Self.t0 + 60, kind: "vehicleSwitch", by: "engine", at: 1,
                                            legs: Self.legs([("T9", "stop:b"), ("T2", "stop:z")]))))
        XCTAssertEqual(TC.Itinerary.meant(r.frame.itinerary, no: 1), "T1")
        XCTAssertEqual(TC.Itinerary.meant(r.frame.itinerary, no: 2), "T2")
        XCTAssertNil(TC.Itinerary.meant(r.frame.itinerary, no: 3))
        XCTAssertNil(TC.Itinerary.meant(r.frame.itinerary, no: 0))
        XCTAssertEqual(r.frame.itinerary?.legs?.first?.ride, "T9")
    }

    /// The Memo keeps the itinerary over a relaunch (the same frame after `restore`), and the host's store round-trips
    /// it; a Memo kept before S7 still reads.
    func test_memoKeepsTheItinerary() throws {
        var s = TC.State()
        let r = Self.took(&s)
        let memo: TC.Memo = try XCTUnwrap(r.effects.compactMap { if case .memo(let m) = $0 { return m } else { return nil } }.last)
        XCTAssertEqual(memo.userVersion, 1)
        XCTAssertEqual(memo.dest, "place:z")
        XCTAssertEqual(memo.legs.map(\.ride), ["T1", "T2"])
        var fresh = TC.State()
        let back = TC.step(&fresh, .restore(TC.RestoreIn(t: Self.t0 + 900, memo: memo, tz: 3600)))
        XCTAssertEqual(back.violations, [])
        XCTAssertEqual(back.frame.itinerary, r.frame.itinerary)
        let name = "TravelS7Tests.memo"
        let d = try XCTUnwrap(UserDefaults(suiteName: name))
        d.removePersistentDomain(forName: name)
        defer { d.removePersistentDomain(forName: name) }
        TravelMemoStore.save(memo, to: d)
        XCTAssertEqual(TravelMemoStore.load(from: d), memo)
        let old = Data(#"{"planned":false,"version":3,"plannedBy":["user"],"told":[],"once":[]}"#.utf8)
        d.set(old, forKey: TravelMemoStore.key)
        XCTAssertEqual(TravelMemoStore.load(from: d), TC.Memo(version: 3, plannedBy: ["user"]))
        // the JSON leaves the S7 members out while no legs are held (the S5 shape)
        XCTAssertNil(TravelJSON.memo(TC.Memo(version: 3))["legs"])
        XCTAssertNil(TravelJSON.itinerary(TC.ItinFrame(version: 1, plannedBy: []))["legs"])
    }

    /// The host's version guard (INV-29, refreshEta).
    func test_sameVersion() {
        XCTAssertTrue(TC.Itinerary.sameVersion(asked: 4, now: 4))
        XCTAssertFalse(TC.Itinerary.sameVersion(asked: 4, now: 5))
    }
}
