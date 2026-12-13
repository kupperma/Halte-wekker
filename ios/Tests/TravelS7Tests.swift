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

    // MARK: the trip's start (S7 review: match-5, INV-30)

    private static let planned305: [TC.EditLeg] = [TC.EditLeg(ride: "T305a", line: "305", to: "stop:b"),
                                                   TC.EditLeg(ride: "T9a", line: "9", to: "stop:z")]
    private static let guess157: [TC.EditLeg] = [TC.EditLeg(ride: "T157a", line: "157", to: "stop:b"),
                                                 TC.EditLeg(ride: "T9a", line: "9", to: "stop:z")]

    /// The start's edits (`ItinStart.edits`), as `TripManager.itinStart` sends them.
    func test_itinStartEdits() {
        let user: String = TC.Itinerary.user, engine: String = TC.Itinerary.engine
        let take = ItinStart.Edit(kind: "take", by: user, legs: .started)
        let switched = ItinStart.Edit(kind: "vehicleSwitch", by: engine, legs: .started)
        // a start of yours (by hand, "I'm on it", a pick at the gate): your take of what it started on
        XCTAssertEqual(ItinStart.edits(guessed: false, started: Self.guess157, yours: Self.planned305), [take])
        // by itself on another vehicle than the trip you planned: your plan, then the engine's switch onto the one found
        XCTAssertEqual(ItinStart.edits(guessed: true, started: Self.guess157, yours: Self.planned305),
                       [ItinStart.Edit(kind: "take", by: user, legs: .yours), switched])
        // by itself on the very trip you planned: your take
        XCTAssertEqual(ItinStart.edits(guessed: true, started: Self.planned305, yours: Self.planned305), [take])
        // by itself with nothing planned: the stops with no ride of yours, then the engine's switch
        let bare = [ItinStart.Edit(kind: "take", by: user, legs: .bare), switched]
        XCTAssertEqual(ItinStart.edits(guessed: true, started: Self.guess157, yours: nil), bare)
        XCTAssertEqual(ItinStart.edits(guessed: true, started: Self.guess157, yours: []), bare)
        // a fixed route without rides (the corridor's): its stops are all there is
        let fixed = [TC.EditLeg(ride: "", line: "", to: "stop:e")]
        XCTAssertEqual(ItinStart.edits(guessed: true, started: fixed, yours: nil), [take])
        XCTAssertEqual(ItinStart.bare(Self.guess157).map(\.ride), ["", ""])
        XCTAssertEqual(ItinStart.bare(Self.guess157).map(\.to), ["stop:b", "stop:z"])
        XCTAssertEqual(ItinStart.pickedHow, "picked")
    }

    /// The start's edits through the engine, each with the legs it names (as `TripManager.itinStart`).
    private static func startEdits(_ s: inout TC.State, guessed: Bool, started: [TC.EditLeg], yours: [TC.EditLeg]?) -> TC.Step? {
        var last: TC.Step?
        for e in ItinStart.edits(guessed: guessed, started: started, yours: yours) {
            let ls: [TC.EditLeg]
            switch e.legs {
            case .started: ls = started
            case .yours: ls = yours ?? started
            case .bare: ls = ItinStart.bare(started)
            }
            last = TC.step(&s, .edit(TC.EditIn(t: t0, kind: e.kind, by: e.by, at: 1, legs: ls,
                                               dest: e.kind == "take" ? "place:z" : nil)))
        }
        return last
    }

    /// match-5 in its field shape (F13): bus 305 docked, Go's board starts by itself on a guessed 157, and the ride then
    /// switches to the 305 you are on. What you meant stays the 305: the wrong-bus check sees the vehicle you meant (no
    /// "not your 157") and the usual line learns the 305. The start as it was before (your take of the guess) had the 157
    /// as meant: the false wrong-bus notice and "not learned". Nothing planned: no ride of yours, the check stays silent.
    func test_autoStartKeepsYourPlan() throws {
        var s = TC.State()
        let first = try XCTUnwrap(Self.startEdits(&s, guessed: true, started: Self.guess157, yours: Self.planned305))
        XCTAssertEqual(first.violations, [])
        XCTAssertEqual(first.frame.itinerary?.legs?.map(\.ride), ["T157a", "T9a"])
        XCTAssertEqual(first.frame.itinerary?.legs?.map(\.by), [TC.Itinerary.engine, TC.Itinerary.engine])
        XCTAssertEqual(TC.Itinerary.meant(first.frame.itinerary, no: 1), "T305a")
        let back = TC.step(&s, .edit(TC.EditIn(t: Self.t0 + 300, kind: "vehicleSwitch", by: TC.Itinerary.engine, at: 1,
                                               legs: Self.planned305)))
        XCTAssertEqual(back.violations, [])
        XCTAssertEqual(back.frame.itinerary?.legs?.first?.ride, "T305a")
        XCTAssertEqual(TC.Itinerary.meant(back.frame.itinerary, no: 1), "T305a")
        XCTAssertEqual(TC.Itinerary.meant(back.frame.itinerary, no: 2), "T9a")
        XCTAssertEqual(back.frame.itinerary?.dest, "place:z")
        XCTAssertTrue(UsualLine.learnsFound(line: "305", train: false, plannedLine: "305", plannedTrain: false))
        // before the fix: the start was your take of the guess
        var old = TC.State()
        _ = TC.step(&old, .edit(TC.EditIn(t: Self.t0, kind: "take", by: TC.Itinerary.user, legs: Self.guess157, dest: "place:z")))
        let oldBack = TC.step(&old, .edit(TC.EditIn(t: Self.t0 + 300, kind: "vehicleSwitch", by: TC.Itinerary.engine, at: 1,
                                                    legs: Self.planned305)))
        XCTAssertEqual(TC.Itinerary.meant(oldBack.frame.itinerary, no: 1), "T157a")
        XCTAssertFalse(UsualLine.learnsFound(line: "305", train: false, plannedLine: "157", plannedTrain: false))
        // nothing planned: no ride of yours (`meantRide` nil: no wrong-bus notice), the legs as found
        var none = TC.State()
        let bare = try XCTUnwrap(Self.startEdits(&none, guessed: true, started: Self.guess157, yours: nil))
        XCTAssertEqual(bare.violations, [])
        XCTAssertEqual(TC.Itinerary.meant(bare.frame.itinerary, no: 1), "")
        XCTAssertEqual(bare.frame.itinerary?.legs?.map(\.ride), ["T157a", "T9a"])
        // a start of yours (a pick): what it started on is what you meant
        var mine = TC.State()
        let picked = try XCTUnwrap(Self.startEdits(&mine, guessed: false, started: Self.guess157, yours: Self.planned305))
        XCTAssertEqual(picked.violations, [])
        XCTAssertEqual(TC.Itinerary.meant(picked.frame.itinerary, no: 1), "T157a")
    }

    // MARK: the host paths (iOS source checks; HostGrepTests keeps host-greps.json's entries one to one)

    /// The body of the first declaration matching `decl`, comments left out, strings kept.
    private static func hostBody(_ text: String, _ decl: String) throws -> String {
        let r = try XCTUnwrap(try SourceScan.bodyRange(text, decl), decl)
        return SourceScan.code(SourceScan.slice(text, r), keepStrings: true)
    }

    /// The S7 review's host paths, pinned: the start through `ItinStart` with the trip you planned (match-5), the
    /// wrong-bus check and the usual line on what you meant (change-9, match-5), the stay-on through the RebuildGate
    /// (change-10, change-11), the old version's offer and next rides gone on a stay-on route (INV-29) and the change
    /// snapshot carrying its version (change-13).
    func test_hostPaths() throws {
        let tm: String = try TravelFiles.source("ios/App/TripManager.swift")
        let go: String = try TravelFiles.source("ios/App/Go.swift")
        let start: String = try Self.hostBody(tm, #"func start\(_ r: RoutePlan"#)
        XCTAssertTrue(start.contains("itinStart(r, guessed: auto && !picked && how != ItinStart.pickedHow, yours: yours)"))
        XCTAssertFalse(start.contains(#"itinEdit("take""#))
        let itin: String = try Self.hostBody(tm, #"private func itinStart\("#)
        XCTAssertTrue(itin.contains("ItinStart.edits(") && itin.contains("seed: false"))
        XCTAssertTrue(try Self.hostBody(go, #"private func board\("#).contains("yours: plannedWay.flatMap(RoutePlan.from)"))
        XCTAssertTrue(try Self.hostBody(go, #"private func runPicked\("#).contains("how: ItinStart.pickedHow"))
        let wrong: String = try Self.hostBody(tm, #"private func checkWrongBus\("#)
        XCTAssertTrue(wrong.contains("meantRide(index)") && wrong.contains("meantTo(index)"))
        XCTAssertFalse(wrong.contains("plannedRide(index)"))
        let done: String = try Self.hostBody(tm, #"func legDone\("#)
        XCTAssertTrue(done.contains("let m: PlannedRide? = meantRide(index)") && done.contains("plannedLine: m?.line"))
        let stay: String = try Self.hostBody(tm, #"private func stayOnIfItGoes\("#)
        XCTAssertTrue(stay.contains(#"itinEdit("stayOn""#) && stay.contains("gate: rebuildGate("))
        XCTAssertTrue(try Self.hostBody(tm, #"private func applyStayRoute\("#).contains("dropOldVersion()"))
        let change: String = try Self.hostBody(tm, #"func changeSnapshot\("#)
        XCTAssertTrue(change.contains("let version: Int? = TravelHost.shared.frame.itinerary?.version"))
        XCTAssertEqual(change.components(separatedBy: "version: version)").count - 1, 2)
    }
}
