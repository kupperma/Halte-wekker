import XCTest

/// Travel step S8a (SPEC 6 S8a, 4.14): the items carried over from S7 on iOS (the RebuildGate's leg age as Android's,
/// the revert after a vehicle switch, the wrong-bus fix through the core's rule); TCPlan (tc-plan-vectors.json, INV-33)
/// and the host's reads of `frame.plan`. The scenarios (tc-scenarios-s8a.json with s8a-relaunch) run in
/// TravelScenarioTests; the dock's seen-at-the-tap rule in TravelS6bTests.test_seen.
final class TravelS8aTests: XCTestCase {
    private static func hostBody(_ text: String, _ decl: String) throws -> String {
        let r = try XCTUnwrap(try SourceScan.bodyRange(text, decl), decl)
        return SourceScan.code(SourceScan.slice(text, r), keepStrings: true)
    }

    /// The leg's age counts from when you got on the vehicle you're on (Android's `TravelEdits.legAge`): from the leg's
    /// start when the vehicle came before it, from the vehicle's coming after it, 0 for another vehicle or none.
    func test_legAge() {
        XCTAssertEqual(ItinGate.legAge(now: 1000, legStart: 400, vehicle: "T305a", found: "T305a", foundAt: 100), 600)
        XCTAssertEqual(ItinGate.legAge(now: 1000, legStart: 400, vehicle: "T305a", found: "T305a", foundAt: 940), 60)
        XCTAssertEqual(ItinGate.legAge(now: 1000, legStart: 400, vehicle: "T305b", found: "T305a", foundAt: 100), 0)
        XCTAssertEqual(ItinGate.legAge(now: 1000, legStart: 400, vehicle: nil, found: "T305a", foundAt: 100), 0)
        XCTAssertEqual(ItinGate.legAge(now: 1000, legStart: 400, vehicle: "T305a", found: nil, foundAt: 0), 0)
    }

    /// Just after a vehicle switch the RebuildGate refuses a stay-on as "leg under 2 min" (the leg age is 0), as Android.
    func test_gateRefusesJustAfterASwitch() {
        let age: Double = ItinGate.legAge(now: 2000, legStart: 400, vehicle: "T306a", found: "T306a", foundAt: 1990)
        let g = TC.GateIn(how: "gps", confirmedS: 600, legAgeS: age, toStopM: 5000, toStopS: 900, newEnd: 1000, liveEnd: 2000)
        XCTAssertEqual(TC.Itinerary.gate(g, how: "gps", liveEnd: 2000, changesNew: 0, changesNow: 1), "leg under 2 min")
        var later = g
        later.legAgeS = ItinGate.legAge(now: 2200, legStart: 400, vehicle: "T306a", found: "T306a", foundAt: 1990)
        XCTAssertNil(TC.Itinerary.gate(later, how: "gps", liveEnd: 2000, changesNew: 0, changesNow: 1))
    }

    /// The core's `revert` puts your version back after an automatic edit (the host writes it only on the edit effect);
    /// with no automatic edit since your version it makes no edit.
    func test_revertEdit() {
        var s = TC.State()
        _ = TC.step(&s, .edit(TC.EditIn(t: 100, kind: "take", by: "user", legs: [
            TC.EditLeg(ride: "T305a", to: "stop:hb"), TC.EditLeg(ride: "T-IC-A", to: "stop:bd")], dest: "stop:bd")))
        let none = TC.step(&s, .edit(TC.EditIn(t: 110, kind: "revert", by: "engine")))
        XCTAssertNil(TC.Itinerary.applied(none.effects))
        _ = TC.step(&s, .edit(TC.EditIn(t: 120, kind: "stayOn", by: "engine", at: 1,
                                        legs: [TC.EditLeg(ride: "T305a", to: "stop:bd")],
                                        gate: TC.GateIn(how: "gps", confirmedS: 600, legAgeS: 600, toStopM: 9000,
                                                        toStopS: 1200, newEnd: 1000, liveEnd: 2000))))
        XCTAssertEqual(s.dock.legs.map(\.by), ["engine"])
        let back = TC.step(&s, .edit(TC.EditIn(t: 130, kind: "revert", by: "engine")))
        XCTAssertEqual(TC.Itinerary.applied(back.effects)?.what, "revert")
        XCTAssertEqual(s.dock.legs.map(\.ride), ["T305a", "T-IC-A"])
        XCTAssertEqual(s.dock.legs.map(\.to), ["stop:hb", "stop:bd"])
    }

    /// The carried-over host paths, pinned: the gate's leg age from the vehicle's coming (`foundSince`, set in the
    /// `vehicle` didSet), the revert after a matcher switch that made no plan of its own (only while asleep, only when the
    /// new one still reaches your planned stop, written through `applyStayRoute` on the core's edit), the automatic edit's
    /// route kept only while it was your plan, and the wrong-bus fix through `TC.Itinerary.wrongBusFix`.
    func test_carriedHostPaths() throws {
        let tm: String = try TravelFiles.source("ios/App/TripManager.swift")
        let gate: String = try Self.hostBody(tm, #"private func rebuildGate\("#)
        XCTAssertTrue(gate.contains("ItinGate.legAge(") && gate.contains("legAgeS: age"))
        XCTAssertFalse(gate.contains("legAgeS: now.timeIntervalSince(legStart)"))
        XCTAssertTrue(tm.contains("if oldValue?.tripId != vehicle?.tripId { foundSince = vehicle.map { (tripId: $0.tripId, at: Date()) } }"))
        let sw: String = try Self.hostBody(tm, #"private func switchVehicle\("#)
        XCTAssertTrue(sw.contains("if !replanned { revertAfterSwitch(to: v, stops: stops) }"))
        XCTAssertEqual(sw.components(separatedBy: "replanned = true").count - 1, 2)
        let rv: String = try Self.hostBody(tm, #"private func revertAfterSwitch\("#)
        XCTAssertTrue(rv.contains("phase == .sleeping") && rv.contains("goesAhead(stops, to: to)"))
        XCTAssertTrue(rv.contains(#"guard itinEdit("revert", by: TC.Itinerary.engine, at: 1, parts: []) else { return false }"#))
        XCTAssertTrue(rv.contains("applyStayRoute(a.route, to: to, stay: false)"))
        let auto: String = try Self.hostBody(tm, #"private func noteAuto\("#)
        XCTAssertTrue(auto.contains("if wasYours, let r = before"))
        let edit: String = try Self.hostBody(tm, #"private func itinEdit\("#)
        XCTAssertTrue(edit.contains("noteAuto(kind, by: by, at: at, before: before, wasYours: wasYours)"))
        let fix: String = try Self.hostBody(tm, #"private func wrongBusFix\("#)
        XCTAssertTrue(fix.contains("TC.Itinerary.wrongBusFix(vehicle: v.tripId"))
        XCTAssertFalse(fix.contains("ob?.1.first"))
    }

    // MARK: S8a TCPlan (SPEC 4.14, INV-33): docs/travel/tc-plan-vectors.json, shared with Android's PlanTest

    private static func file(_ name: String) throws -> [String: Any] {
        try TravelFiles.object(name)
    }

    private static func cases(_ section: String) throws -> [[String: Any]] {
        try XCTUnwrap(try file("tc-plan-vectors.json")[section] as? [[String: Any]], "section " + section)
    }

    private static func canon(_ o: Any?) -> String {
        guard let x = o, !(x is NSNull) else { return "null" }
        return TravelJSON.canonical(x)
    }

    private static func triples(_ vs: [TC.Violation]) -> [[String]] {
        vs.map { [$0.inv, $0.key, $0.detail] }
    }

    private static func wantTriples(_ o: Any?) -> [[String]] {
        (o as? [[String: Any]] ?? []).map { v in
            [v["inv"] as? String ?? "", v["key"] as? String ?? "", v["detail"] as? String ?? ""]
        }
    }

    private static func rows(_ i: [String: Any], _ name: String) throws -> [TC.PlanIn.Row] {
        try (i["rows"] as? [[String: Any]] ?? []).map { try TravelJSON.planRowIn($0, name) }
    }

    func test_sections() throws {
        let v = try Self.file("tc-plan-vectors.json")
        XCTAssertEqual(Set(v.filter { $0.value is [Any] }.keys),
                       ["rowState", "afterDeadline", "keep", "window", "emptyAnswer", "refreshDue"])
        XCTAssertNotNil(try Self.file("tc-inv-vectors.json")["INV-33"] as? [Any], "tc-inv-vectors.json section INV-33")
        XCTAssertNotNil(try Self.file("tc-scenarios-s8a.json")["scenarios"] as? [Any], "tc-scenarios-s8a.json")
        XCTAssertTrue(TC.Inv.all.contains("INV-33"))
        XCTAssertEqual(TC.Inv.repairWords("INV-33"), "recomputed")
    }

    /// rowState, afterDeadline: in {t, mode, at?, row, walk?} -> want {state, takeable} (plan-3, plan-4, plan-6).
    private func states(_ section: String, min: Int) throws {
        let cs = try Self.cases(section)
        XCTAssertGreaterThanOrEqual(cs.count, min, section)
        for c in cs {
            let name: String = section + "/" + (c["name"] as? String ?? "")
            let i = try XCTUnwrap(c["in"] as? [String: Any], name)
            let w = try XCTUnwrap(c["want"] as? [String: Any], name)
            let r: TC.PlanIn.Row = try TravelJSON.planRowIn(try XCTUnwrap(i["row"] as? [String: Any], name), name)
            let st: String = TC.Plan.rowState(t: try XCTUnwrap(TravelJSON.num(i["t"]), name), row: r,
                                              mode: i["mode"] as? String ?? "now", at: TravelJSON.num(i["at"]),
                                              walk: TravelJSON.planWalk(i["walk"]))
            XCTAssertEqual(st, w["state"] as? String, name + ": state")
            XCTAssertEqual(TC.Plan.takeable.contains(st), w["takeable"] as? Bool, name + ": takeable")
        }
    }

    func test_rowState() throws { try states("rowState", min: 10) }
    func test_afterDeadline() throws { try states("afterDeadline", min: 5) }

    /// keep: in {t, mode, at?, rows, walk?} -> want {keep: ids} (plan-6: by door start and Reach).
    func test_keep() throws {
        let cs = try Self.cases("keep")
        XCTAssertGreaterThanOrEqual(cs.count, 5)
        for c in cs {
            let name: String = "keep/" + (c["name"] as? String ?? "")
            let i = try XCTUnwrap(c["in"] as? [String: Any], name)
            let w = try XCTUnwrap(c["want"] as? [String: Any], name)
            let got: [String] = TC.Plan.keep(t: try XCTUnwrap(TravelJSON.num(i["t"]), name), rows: try Self.rows(i, name),
                                             mode: i["mode"] as? String ?? "now", at: TravelJSON.num(i["at"]),
                                             walk: TravelJSON.planWalk(i["walk"]))
            XCTAssertEqual(got, w["keep"] as? [String], name)
        }
    }

    /// window: in {t, tz, mode, at?, rows} -> want {window} (plan-17).
    func test_window() throws {
        let cs = try Self.cases("window")
        XCTAssertGreaterThanOrEqual(cs.count, 5)
        for c in cs {
            let name: String = "window/" + (c["name"] as? String ?? "")
            let i = try XCTUnwrap(c["in"] as? [String: Any], name)
            let w = try XCTUnwrap(c["want"] as? [String: Any], name)
            let got: Int = TC.Plan.window(t: try XCTUnwrap(TravelJSON.num(i["t"]), name), tz: TravelJSON.int(i["tz"]) ?? 3600,
                                          mode: i["mode"] as? String ?? "now", at: TravelJSON.num(i["at"]),
                                          rows: try Self.rows(i, name), walk: TravelJSON.planWalk(i["walk"]))
            XCTAssertEqual(got, TravelJSON.int(w["window"]), name)
        }
    }

    /// emptyAnswer: the events through a fresh state; per step `frame.plan` (or null) and the violations (plan-13, the
    /// failed ask, Plan closed, the re-read).
    func test_emptyAnswer() throws {
        let cs = try Self.cases("emptyAnswer")
        XCTAssertGreaterThanOrEqual(cs.count, 4)
        for c in cs {
            let name: String = "emptyAnswer/" + (c["name"] as? String ?? "")
            let i = try XCTUnwrap(c["in"] as? [String: Any], name)
            let ev = TravelScenarioRunner.events(i, name)
            XCTAssertEqual(ev.failures, [], name + ": events")
            let r = TravelScenarioRunner.run(ev.list, name)
            XCTAssertEqual(r.failures, [], name + ": run")
            let steps = try XCTUnwrap((c["want"] as? [String: Any])?["steps"] as? [[String: Any]], name + ": steps")
            XCTAssertEqual(r.results.count, steps.count, name + ": steps")
            for (k, (got, want)) in zip(r.results, steps).enumerated() {
                let at: String = name + " step \(k)"
                XCTAssertEqual(TC.Num.whole(got.t), TravelJSON.int(want["t"]), at + ": t")
                XCTAssertEqual(Self.canon(got.frame["plan"]), Self.canon(want["plan"]), at + ": plan")
                XCTAssertEqual(got.violations, TravelFiles.strings(want["violations"]), at + ": violations")
            }
        }
    }

    /// refreshDue: in {lastAsk?, now, moved?} -> want bool, through `TC.Plan.refreshDue` and iOS `PlanRefresh.due`.
    func test_refreshDue() throws {
        let cs = try Self.cases("refreshDue")
        XCTAssertGreaterThanOrEqual(cs.count, 5)
        for c in cs {
            let name: String = "refreshDue/" + (c["name"] as? String ?? "")
            let i = try XCTUnwrap(c["in"] as? [String: Any], name)
            let now: Double = try XCTUnwrap(TravelJSON.num(i["now"]), name)
            let want: Bool = try XCTUnwrap(c["want"] as? Bool, name)
            XCTAssertEqual(TC.Plan.refreshDue(lastAsk: TravelJSON.num(i["lastAsk"]), now: now, moved: TravelJSON.num(i["moved"])),
                           want, name)
            XCTAssertEqual(PlanRefresh.due(lastAsk: TravelJSON.num(i["lastAsk"]), now: now, moved: TravelJSON.num(i["moved"])),
                           want, name + " (PlanRefresh.due)")
        }
    }

    /// INV-33 (tc-inv-vectors.json aboutS8a): {t, plan memory, frame} -> the violations, and the frame recomputed
    /// (`TC.Plan.frame`) when any is found (else the frame as made).
    func test_inv33() throws {
        let cs = try XCTUnwrap(try Self.file("tc-inv-vectors.json")["INV-33"] as? [[String: Any]], "INV-33")
        XCTAssertGreaterThanOrEqual(cs.count, 5)
        var fired = false
        var clean = false
        for c in cs {
            let name: String = "INV-33/" + (c["name"] as? String ?? "")
            let i = try XCTUnwrap(c["in"] as? [String: Any], name)
            let w = try XCTUnwrap(c["want"] as? [String: Any], name)
            let t: Double = try XCTUnwrap(TravelJSON.num(i["t"]), name)
            let m: TC.PlanMemory = try TravelJSON.planMemory(try XCTUnwrap(i["plan"] as? [String: Any], name), name)
            let f: TC.PlanFrame = try TravelJSON.planFrameIn(try XCTUnwrap(i["frame"] as? [String: Any], name), name)
            let got: [TC.Violation] = TC.Plan.check33(t: t, m, f)
            XCTAssertEqual(Self.triples(got), Self.wantTriples(w["violations"]), name + ": violations")
            let repaired: TC.PlanFrame? = got.isEmpty ? f : TC.Plan.frame(m, t: t)
            XCTAssertEqual(Self.canon(repaired.map(TravelJSON.plan)), Self.canon(w["plan"]), name + ": plan")
            if got.isEmpty { clean = true } else { fired = true }
            // the recomputed frame is clean
            if let r = TC.Plan.frame(m, t: t) { XCTAssertEqual(TC.Plan.check33(t: t, m, r), [], name + ": recomputed clean") }
        }
        XCTAssertTrue(fired && clean, "INV-33 has a violating and a clean case")
    }

    /// The plan memory is never kept: a restore drops it (Plan asks again after a relaunch), and Plan closed drops it.
    func test_restoreDropsPlan() {
        var s = TC.State()
        let rows: [TC.PlanIn.Row] = [TC.PlanIn.Row(id: "A", start: 1_797_000_120, arrive: 1_797_003_000, dep: 1_797_000_300,
                                                   live: true, metres: 100)]
        let a = TC.step(&s, .plan(TC.PlanIn(t: 1_797_000_000, rows: rows, tz: 3600)))
        XCTAssertEqual(a.frame.plan?.keep, ["A"])
        XCTAssertEqual(a.frame.plan?.lastAsk, 1_797_000_000)
        let b = TC.step(&s, .clock(t: 1_797_000_030, tz: 3600))
        XCTAssertEqual(b.frame.plan?.rows.first?.state, "open")
        let r = TC.step(&s, .restore(TC.RestoreIn(t: 1_797_000_040, memo: TC.Memo())))
        XCTAssertNil(r.frame.plan)
        XCTAssertFalse(s.plan.held)
        _ = TC.step(&s, .plan(TC.PlanIn(t: 1_797_000_050, rows: rows, tz: 3600)))
        let c = TC.step(&s, .plan(TC.PlanIn(t: 1_797_000_060, closed: true)))
        XCTAssertNil(c.frame.plan)
    }

    /// The host floor: a due re-ask waits a minute after the host's last ask (SPEC 9 risk 12), else it goes.
    func test_hostFloor() {
        XCTAssertTrue(PlanRefresh.ask(due: true, lastAsk: nil, now: Self.a))
        XCTAssertFalse(PlanRefresh.ask(due: false, lastAsk: nil, now: Self.a))
        XCTAssertFalse(PlanRefresh.ask(due: true, lastAsk: Self.a, now: Self.a + 30))
        XCTAssertTrue(PlanRefresh.ask(due: true, lastAsk: Self.a, now: Self.a + 60))
    }

    private static let a: Double = 1_797_000_000

    /// The host reads the frame: the rows' states, Take, the best, "No trips" and the chart window come from
    /// `frame.plan`; the answer's rows go to the core on each answer, a re-read on each tick, and Plan closed; the keep
    /// and the dominance are the core's, by door start (no `LiveKeep.keep`, no `PlanCompare.useful` in Plan).
    func test_hostReadsFrame() throws {
        let view = SourceScan.code(try TravelFiles.source("ios/App/PlanResultsView.swift"))
        XCTAssertFalse(view.contains("ResultsChart.catchable(") || view.contains("ResultsChart.state(")
                       || view.contains("ResultsChart.initialStart("))
        XCTAssertTrue(view.contains("travel.frame.plan?.rows"))
        XCTAssertTrue(view.contains("travel.frame.plan?.window"))
        XCTAssertTrue(view.contains("travel.frame.plan?.words == TC.Plan.noTrips"))
        XCTAssertTrue(view.contains("TC.Plan.window(t: n, tz: o, mode: planMode, at: a.0, rows: [], walk: nil)"))
        let model = SourceScan.code(try TravelFiles.source("ios/App/PlanTrip.swift"))
        XCTAssertFalse(model.contains("LiveKeep.keep(") || model.contains("PlanCompare.useful("))
        XCTAssertTrue(model.contains("TravelHost.shared.send(.plan(TC.PlanIn("))
        XCTAssertGreaterThanOrEqual(model.components(separatedBy: "sendPlan(here:").count - 1, 5)
        XCTAssertTrue(model.contains("sendPlan(here: here, answer: false, now: now)"))
        XCTAssertTrue(model.contains("sendPlan(here: here, answer: true, ok: false)"))
        XCTAssertTrue(model.contains(".onDisappear { model.closePlan() }"))
        XCTAssertTrue(model.contains("TravelHost.shared.frame.plan?.askDue"))
    }
}
