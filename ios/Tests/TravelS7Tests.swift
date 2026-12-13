import XCTest

/// S7 (SPEC 4.13, 5 INV-29..32, 6 S7): the itinerary's versioned edits through `TC.step` (`edit` event), the rebuild
/// gate, `meant` derived from your latest version, absolute leg numbers and the fixed destination, the change part of an
/// older version dropped, and the Memo keeping it over a relaunch. Android's twin is TravelCoreTest (Itinerary). The
/// shared vectors (tc-itinerary-vectors.json) and scenarios (tc-scenarios-s7.json) run here and in TravelScenarioTests
/// once Android's files are on the branch.
final class TravelS7Tests: XCTestCase {
    private static let t0: Double = 1_800_000_000

    private static func leg(_ from: String, _ to: String, _ ride: String) -> TC.ItinLeg {
        TC.ItinLeg(from: from, to: to, rideKey: ride)
    }

    /// A gate that passes: E2 for 90 s, the leg 5 min old, 4 km and 8 min from the stop, 4 min sooner, one change fewer.
    private static let good = TC.GateIn(level: 2, confirmedS: 90, legAgeS: 300, metresToStop: 4000, secondsToStop: 480,
                                        gainS: 240, changesNow: 1, changesAfter: 0)

    private static func edit(_ t: Double, _ kind: String, by: String, at: Int, legs: [TC.ItinLeg] = [], dest: String? = nil,
                             to: String = "", gainS: Double? = nil, gate: TC.GateIn? = nil) -> TC.Event {
        .edit(TC.EditIn(t: t, tz: 3600, kind: kind, by: by, at: at, legs: legs, dest: dest, to: to, gainS: gainS, gate: gate))
    }

    private static func lines(_ r: TC.Step) -> [String] {
        r.effects.compactMap { if case .log(_, let l) = $0 { return l } else { return nil } }
    }

    private static func took(_ r: TC.Step) -> TC.EditOut? { TC.Itin.applied(r.effects) }

    /// A take of a two-leg trip by you, then the state.
    private static func taken() -> TC.State {
        var s = TC.State()
        _ = TC.step(&s, edit(t0, "take", by: TC.Itin.user, at: 1,
                             legs: [leg("A", "B", "157|100|A"), leg("B", "D", "305|200|B")], dest: "D"))
        return s
    }

    // MARK: the rebuild gate (INV-32)

    func test_gate() {
        XCTAssertNil(TC.Itin.refusal(Self.good))
        var g = Self.good
        g.level = 1
        XCTAssertEqual(TC.Itin.refusal(g), "not sure of the vehicle yet")
        g = Self.good
        g.confirmedS = 59
        XCTAssertEqual(TC.Itin.refusal(g), "not sure of the vehicle yet")
        g = Self.good
        g.legAgeS = 119
        XCTAssertEqual(TC.Itin.refusal(g), "the leg just started")
        g = Self.good
        g.metresToStop = 1499
        XCTAssertEqual(TC.Itin.refusal(g), "too near the stop")
        g = Self.good
        g.secondsToStop = nil
        XCTAssertEqual(TC.Itin.refusal(g), "too near the stop")
        g = Self.good
        g.gainS = 179
        XCTAssertEqual(TC.Itin.refusal(g), "gains too little")
        g = Self.good
        g.gainS = .infinity
        XCTAssertEqual(TC.Itin.refusal(g), "gains too little")
        g = Self.good
        g.changesAfter = 2
        XCTAssertEqual(TC.Itin.refusal(g), "more changes")
        XCTAssertFalse(TC.Itin.passes(nil))
        // a stay-on that saves a change passes at the same end (or the end unknown), not a minute and more later
        g = Self.good
        g.gainS = 0
        XCTAssertEqual(TC.Itin.refusal(g), "gains too little")
        XCTAssertNil(TC.Itin.refusal(g, kind: "stayOn"))
        g.gainS = nil
        XCTAssertNil(TC.Itin.refusal(g, kind: "stayOn"))
        g.gainS = -61
        XCTAssertEqual(TC.Itin.refusal(g, kind: "stayOn"), "gains too little")
        g.gainS = 0
        g.changesAfter = 1
        XCTAssertEqual(TC.Itin.refusal(g, kind: "stayOn"), "gains too little")
        g.legAgeS = 30
        XCTAssertEqual(TC.Itin.refusal(g, kind: "stayOn"), "the leg just started")
    }

    // MARK: edits

    /// A take by you: v1, your version, the destination set, legs 1 and 2; one line.
    func test_take() throws {
        var s = TC.State()
        let r = TC.step(&s, Self.edit(Self.t0, "take", by: TC.Itin.engine, at: 1,
                                      legs: [Self.leg("A", "B", "157|100|A"), Self.leg("B", "D", "305|200|B")], dest: "D",
                                      to: "D"))
        XCTAssertEqual(r.violations, [])
        let o = try XCTUnwrap(Self.took(r))
        XCTAssertEqual(o, TC.EditOut(id: "edit|v1", kind: "take", by: "user", version: 1))
        XCTAssertEqual(Self.lines(r).filter { $0.hasPrefix("ride edit") }, ["ride edit · v1 take → D · by you"])
        let it = try XCTUnwrap(r.frame.itinerary)
        XCTAssertEqual(it.version, 1)
        XCTAssertEqual(it.userVersion, 1)
        XCTAssertEqual(it.dest, "D")
        XCTAssertEqual(it.legs?.map(\.no), [1, 2])
        XCTAssertEqual(it.plannedBy, ["user", "user"])
        XCTAssertEqual(it.meant, it.legs)
        XCTAssertTrue(r.effects.contains { if case .memo(let m) = $0 { return m.userVersion == 1 && m.legs.count == 2 }; return false })
    }

    /// The DoD of S7: an automatic stay-on on a vehicle not yet confirmed is refused with one line; the itinerary stays.
    func test_stayOnUnconfirmedRefused() throws {
        var s = Self.taken()
        var g = Self.good
        g.level = 1
        g.confirmedS = nil
        let r = TC.step(&s, Self.edit(Self.t0 + 10, "stayOn", by: TC.Itin.engine, at: 1, legs: [Self.leg("A", "D", "157|100|A")],
                                      to: "D", gainS: 240, gate: g))
        XCTAssertNil(Self.took(r))
        XCTAssertEqual(r.violations, [])
        XCTAssertEqual(Self.lines(r), ["ride edit · refused stayOn → D · not sure of the vehicle yet · by engine"])
        XCTAssertEqual(r.frame.itinerary?.version, 1)
        XCTAssertEqual(r.frame.itinerary?.legs?.count, 2)
        // without a gate at all: refused the same way
        let r2 = TC.step(&s, Self.edit(Self.t0 + 20, "betterStop", by: TC.Itin.engine, at: 1, to: "C"))
        XCTAssertNil(Self.took(r2))
        XCTAssertEqual(Self.lines(r2), ["ride edit · refused betterStop → C · not sure of the vehicle yet · by engine"])
        // tapped by you: no gate
        let r3 = TC.step(&s, Self.edit(Self.t0 + 30, "stayOn", by: TC.Itin.user, at: 1, legs: [Self.leg("A", "D", "157|100|A")],
                                       to: "D"))
        XCTAssertEqual(Self.took(r3)?.version, 2)
        XCTAssertEqual(r3.frame.itinerary?.userVersion, 2)
    }

    /// An automatic stay-on through the gate: v2 by the engine; `meant` is still your take (INV-30), the destination
    /// fixed (INV-31); then a vehicle switch reverts to your version (v3, the legs of v1).
    func test_stayOnThenRevert() throws {
        var s = Self.taken()
        let r = TC.step(&s, Self.edit(Self.t0 + 400, "stayOn", by: TC.Itin.engine, at: 1,
                                      legs: [Self.leg("A", "D", "157|100|A")], dest: "X", to: "D", gainS: 240, gate: Self.good))
        XCTAssertEqual(r.violations, [])
        XCTAssertEqual(Self.took(r), TC.EditOut(id: "edit|v2", kind: "stayOn", by: "engine", version: 2))
        XCTAssertEqual(Self.lines(r).filter { $0.hasPrefix("ride edit") }, ["ride edit · v2 stayOn → D · gain 4 min · by engine"])
        let it = try XCTUnwrap(r.frame.itinerary)
        XCTAssertEqual(it.userVersion, 1)
        XCTAssertEqual(it.dest, "D")
        XCTAssertEqual(it.plannedBy, ["engine"])
        XCTAssertEqual(it.meant?.map(\.rideKey), ["157|100|A", "305|200|B"])
        XCTAssertEqual(TC.Itin.meant(it, no: 2)?.rideKey, "305|200|B")
        let back = TC.step(&s, Self.edit(Self.t0 + 500, "revert", by: TC.Itin.engine, at: 1))
        XCTAssertEqual(back.violations, [])
        XCTAssertEqual(Self.took(back)?.version, 3)
        XCTAssertEqual(back.frame.itinerary?.legs, it.meant)
        XCTAssertEqual(back.frame.itinerary?.userVersion, 1)
        XCTAssertEqual(back.frame.itinerary?.plannedBy, ["user", "user"])
    }

    /// Leg numbers are absolute (INV-31): a replan at leg 2 keeps leg 1 and numbers on from 2; an edit asked below the
    /// first leg's number starts at it.
    func test_absoluteLegs() throws {
        var s = Self.taken()
        let r = TC.step(&s, Self.edit(Self.t0 + 600, "replanOnto", by: TC.Itin.user, at: 2,
                                      legs: [Self.leg("B", "C", "154|300|B"), Self.leg("C", "D", "306|400|C")]))
        XCTAssertEqual(r.violations, [])
        XCTAssertEqual(r.frame.itinerary?.legs?.map(\.no), [1, 2, 3])
        XCTAssertEqual(r.frame.itinerary?.plannedBy, ["user", "engine", "engine"])
        XCTAssertEqual(r.frame.itinerary?.userVersion, 1)
        XCTAssertEqual(TC.Itin.meant(r.frame.itinerary, no: 2)?.rideKey, "305|200|B")
        XCTAssertEqual(Self.lines(r).filter { $0.hasPrefix("ride edit") }, ["ride edit · v2 replanOnto · by engine"])
        var m = TC.DockMemory()
        _ = TC.Itin.apply(&m, TC.EditIn(t: Self.t0, kind: "take", by: "user", at: 3, legs: [Self.leg("A", "B", "x")]))
        _ = TC.Itin.apply(&m, TC.EditIn(t: Self.t0, kind: "wrongWay", by: "engine", at: 1, legs: [Self.leg("A", "C", "y")]))
        XCTAssertEqual(m.legs.map(\.no), [3])
        XCTAssertEqual(m.legs.map(\.rideKey), ["y"])
    }

    /// Unknown kinds and a revert without a plan of yours are refused (one line).
    func test_refusedKinds() {
        var s = TC.State()
        let r = TC.step(&s, Self.edit(Self.t0, "teleport", by: TC.Itin.user, at: 1))
        XCTAssertNil(Self.took(r))
        XCTAssertEqual(Self.lines(r), ["ride edit · refused teleport · unknown kind · by you"])
        let r2 = TC.step(&s, Self.edit(Self.t0, "revert", by: TC.Itin.engine, at: 1))
        XCTAssertNil(Self.took(r2))
        XCTAssertEqual(Self.lines(r2), ["ride edit · refused revert · no plan of yours · by engine"])
        XCTAssertNil(r2.frame.itinerary)
    }

    // MARK: INV-29: the change of an older version goes

    /// A ride with a change (tc-scenarios-s3a.json `s3a-ride4-tight`): an edit drops the change part; the host's next
    /// change snapshot makes it again (no nil gap past the pass, change-21).
    func test_editDropsTheChange() throws {
        let file = try TravelFiles.object("tc-scenarios-s3a.json")
        let sc = try XCTUnwrap((file["scenarios"] as? [[String: Any]])?.first { $0["id"] as? String == "s3a-ride4-tight" })
        let ev = TravelScenarioRunner.events(sc, "s3a-ride4-tight")
        XCTAssertEqual(ev.failures, [])
        var s = TC.State()
        let run = TravelScenarioRunner.run(ev.list, "s3a-ride4-tight", state: &s)
        XCTAssertEqual(run.failures, [])
        let before = try XCTUnwrap(run.results.last)
        XCTAssertNotNil(before.core.change, "the scenario ends with a change")
        let t: Double = before.t + 5
        let r = TC.step(&s, Self.edit(t, "switchChange", by: TC.Itin.user, at: 2, legs: [Self.leg("B", "D", "other")]))
        XCTAssertEqual(r.violations, [])
        XCTAssertNotNil(Self.took(r))
        XCTAssertNil(r.frame.change)
        XCTAssertEqual(r.frame.ride, before.core.ride, "the ride part stays")
        let lastChange = try XCTUnwrap(ev.list.last { $0.kind == "change" })
        let again = TravelScenarioRunner.run([TravelScenarioRunner.Event(t: t + 1, index: 0, kind: "change", payload: lastChange.payload)],
                                             "again", state: &s)
        XCTAssertEqual(again.failures, [])
        XCTAssertNotNil(again.results.last?.core.change)
    }

    // MARK: INV-30, 31, 32 (checks and repairs)

    func test_invariants() throws {
        let prevMem: TC.DockMemory = {
            var m = TC.DockMemory()
            _ = TC.Itin.apply(&m, TC.EditIn(t: Self.t0, kind: "take", by: "user", at: 1,
                                            legs: [Self.leg("A", "B", "k1"), Self.leg("B", "D", "k2")], dest: "D"))
            return m
        }()
        let prev: TC.ItinFrame = TC.Itin.frame(prevMem)
        // INV-32: an automatic stay-on applied without the gate
        let e = Self.edit(Self.t0 + 9, "stayOn", by: TC.Itin.engine, at: 1, legs: [Self.leg("A", "D", "k1")], to: "D")
        var bad = prevMem
        bad.version = 2
        bad.legs = [TC.ItinLeg(no: 1, from: "A", to: "D", rideKey: "k1", plannedBy: "engine")]
        bad.plannedBy = ["engine"]
        let fx: [TC.Effect] = [.edit(TC.EditOut(id: "edit|v2", kind: "stayOn", by: "engine", version: 2)),
                               .log(kind: .ride, line: "ride edit · v2 stayOn → D · by engine")]
        let found = TC.Itin.check(prev: prev, frame: TC.Frame(t: 9, itinerary: TC.Itin.frame(bad)), event: e, effects: fx)
        XCTAssertEqual(found.map(\.inv), ["INV-32"])
        var m = bad
        let out = TC.Itin.repair(&m, before: prevMem, event: e, effects: fx, found: found)
        XCTAssertEqual(m, prevMem)
        XCTAssertNil(TC.Itin.applied(out))
        XCTAssertEqual(out, [.log(kind: .ride, line: "ride edit · refused stayOn → D · not through the rebuild gate · by engine")])
        // INV-30 and INV-31: an engine edit that changed meant and the destination, and numbered back
        let e2 = Self.edit(Self.t0 + 9, "wrongWay", by: TC.Itin.engine, at: 1, legs: [Self.leg("A", "E", "k9")])
        var worse = prevMem
        worse.version = 2
        worse.dest = "E"
        worse.userLegs = [TC.ItinLeg(no: 1, from: "A", to: "E", rideKey: "k9", plannedBy: "engine")]
        worse.legs = [TC.ItinLeg(no: 0, from: "A", to: "E", rideKey: "k9", plannedBy: "engine")] + prevMem.legs
        worse.plannedBy = worse.legs.map(\.plannedBy)
        let fx2: [TC.Effect] = [.edit(TC.EditOut(id: "edit|v2", kind: "wrongWay", by: "engine", version: 2))]
        let found2 = TC.Itin.check(prev: prev, frame: TC.Frame(t: 9, itinerary: TC.Itin.frame(worse)), event: e2, effects: fx2)
        XCTAssertEqual(found2.map(\.inv), ["INV-30", "INV-31", "INV-31"])
        var m2 = worse
        _ = TC.Itin.repair(&m2, before: prevMem, event: e2, effects: fx2, found: found2)
        XCTAssertEqual(m2.userLegs, prevMem.userLegs)
        XCTAssertEqual(m2.dest, "D")
        XCTAssertEqual(m2.legs.map(\.no), [1, 2])
        // the good edits break none
        var s = Self.taken()
        for ev in [Self.edit(Self.t0 + 400, "stayOn", by: TC.Itin.engine, at: 1, legs: [Self.leg("A", "D", "k")], gainS: 240,
                             gate: Self.good),
                   Self.edit(Self.t0 + 500, "takeFaster", by: TC.Itin.engine, at: 2, legs: [Self.leg("B", "D", "f")]),
                   Self.edit(Self.t0 + 600, "revert", by: TC.Itin.engine, at: 2)] {
            XCTAssertEqual(TC.step(&s, ev).violations, [], "\(ev)")
        }
        XCTAssertEqual(TC.Itin.meant(s.dock, no: 2)?.rideKey, "f", "takeFaster is yours")
    }

    // MARK: relaunch (SPEC 3.8)

    /// The Memo keeps the itinerary: after a restore the frame shows the same version, your version, destination, legs and
    /// `meant`; the stored Memo round-trips them (and reads a Memo kept before S7).
    func test_memoKeepsTheItinerary() throws {
        var s = Self.taken()
        let r = TC.step(&s, Self.edit(Self.t0 + 400, "stayOn", by: TC.Itin.engine, at: 1, legs: [Self.leg("A", "D", "k")],
                                      gainS: 240, gate: Self.good))
        let memo: TC.Memo = try XCTUnwrap(r.effects.compactMap { if case .memo(let m) = $0 { return m } else { return nil } }.last)
        XCTAssertEqual(memo.userVersion, 1)
        XCTAssertEqual(memo.dest, "D")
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
        // the JSON leaves the S7 fields out while unset (the S5 shape)
        XCTAssertNil(TravelJSON.memo(TC.Memo(version: 3))["userVersion"])
        XCTAssertNil(TravelJSON.itinerary(TC.ItinFrame(version: 1, plannedBy: []))["legs"])
    }

    // MARK: the host's version guard (INV-29, refreshEta)

    func test_sameVersion() {
        XCTAssertTrue(TC.Itin.sameVersion(asked: 4, now: 4))
        XCTAssertFalse(TC.Itin.sameVersion(asked: 4, now: 5))
    }
}
