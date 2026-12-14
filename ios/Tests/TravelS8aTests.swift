import XCTest

/// Travel step S8a (SPEC 6 S8a, 4.14): the items carried over from S7 on iOS (the RebuildGate's leg age as Android's,
/// the revert after a vehicle switch, the wrong-bus fix through the core's rule).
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

    // MARK: S8a TCPlan (SPEC 4.14, INV-33)

    private static let a: Double = 1_797_000_000

    private static func row(_ id: String, start: Double, dep: Double, at: Double? = nil, live: Bool = false, end: Double,
                            cancelled: Bool = false, metres: Double? = nil) -> TC.PlanIn.Row {
        TC.PlanIn.Row(id: id, start: a + start, dep: a + dep, at: at.map { a + $0 }, live: live, end: a + end,
                      cancelled: cancelled, metres: metres)
    }

    /// plan-4: a no-live bus 2 min past its time with you 80 m from its stop may be late and can be taken; with no
    /// metres it is gone after `passGrace`; a live one has left 60 s after its live time; cancelled first.
    func test_rowStateLateNoLive() {
        let r = Self.row("R1", start: -60, dep: 0, end: 1800, metres: 80)
        XCTAssertEqual(TC.Plan.state(t: Self.a + 120, row: r, deadline: nil, walk: nil), .mayBeLate)
        XCTAssertTrue(TC.Plan.takeable(.mayBeLate))
        XCTAssertTrue(TC.Plan.keep(t: Self.a + 120, row: r, walk: nil))
        XCTAssertEqual(TC.Plan.state(t: Self.a + 301, row: r, deadline: nil, walk: nil), .departed)
        let far = Self.row("R2", start: -60, dep: 0, end: 1800)
        XCTAssertEqual(TC.Plan.state(t: Self.a + 120, row: far, deadline: nil, walk: nil), .departed)
        let live = Self.row("R3", start: -60, dep: 0, at: 0, live: true, end: 1800, metres: 80)
        XCTAssertEqual(TC.Plan.state(t: Self.a + 59, row: live, deadline: nil, walk: nil), .open)
        XCTAssertEqual(TC.Plan.state(t: Self.a + 61, row: live, deadline: nil, walk: nil), .departed)
        var gone = r
        gone.cancelled = true
        XCTAssertEqual(TC.Plan.state(t: Self.a, row: gone, deadline: nil, walk: nil), .cancelled)
    }

    /// plan-6: kept by door start, not the first departure. Y (12 min walk, bus at +6 min) is too late at t; X (2 min
    /// walk, at its stop) is open, and neither beats the other by door start, so X stays.
    func test_doorStart() {
        let y = Self.row("Y", start: -360, dep: 360, end: 4800, metres: 1000)
        let x = Self.row("X", start: 180, dep: 300, end: 4860, metres: 150)
        XCTAssertEqual(TC.Plan.state(t: Self.a, row: y, deadline: nil, walk: nil), .tooLate)
        XCTAssertEqual(TC.Plan.state(t: Self.a, row: x, deadline: nil, walk: nil), .open)
        XCTAssertEqual(TC.Plan.useful([y, x]), ["Y", "X"])
        // the door rule without metres: 90 s after the door start
        let home = Self.row("H", start: -90, dep: 600, end: 3600)
        XCTAssertEqual(TC.Plan.state(t: Self.a, row: home, deadline: nil, walk: nil), .open)
        XCTAssertEqual(TC.Plan.state(t: Self.a + 1, row: home, deadline: nil, walk: nil), .tooLate)
        // dominance by door start: leaves no earlier and is there sooner
        let worse = Self.row("W", start: 100, dep: 400, end: 5000)
        XCTAssertEqual(TC.Plan.useful([worse, x]), ["X"])
    }

    /// plan-3: an Arrive-by row there after the deadline is afterDeadline and never takeable; one in time is open.
    func test_afterDeadline() {
        let late = Self.row("L", start: 600, dep: 900, end: 4600)
        let inTime = Self.row("T", start: 0, dep: 300, end: 3500)
        XCTAssertEqual(TC.Plan.state(t: Self.a, row: late, deadline: Self.a + 3600, walk: nil), .afterDeadline)
        XCTAssertFalse(TC.Plan.takeable(.afterDeadline))
        XCTAssertEqual(TC.Plan.state(t: Self.a, row: inTime, deadline: Self.a + 3600, walk: nil), .open)
        var s = TC.State()
        let step = TC.step(&s, .plan(TC.PlanIn(t: Self.a, tz: 3600, mode: "arrive", at: Self.a + 3600, rows: [late, inTime])))
        XCTAssertEqual(step.violations, [])
        XCTAssertEqual(step.frame.plan?.rows.map(\.state), ["afterDeadline", "open"])
        XCTAssertEqual(step.frame.plan?.rows.map(\.takeable), [false, true])
        XCTAssertEqual(step.frame.plan?.deadline, Int(Self.a) + 3600)
    }

    /// plan-13: an empty successful answer says No trips and leaves no row; a failed one does not say No trips.
    func test_emptyAnswer() {
        var s = TC.State()
        let ok = TC.step(&s, .plan(TC.PlanIn(t: Self.a, tz: 3600, rows: [])))
        XCTAssertEqual(ok.frame.plan?.noTrips, true)
        XCTAssertEqual(ok.frame.plan?.rows.count, 0)
        let failed = TC.step(&s, .plan(TC.PlanIn(t: Self.a + 15, tz: 3600, rows: [], failed: true)))
        XCTAssertEqual(failed.frame.plan?.noTrips, false)
        XCTAssertEqual(failed.frame.plan?.failed, true)
        XCTAssertEqual(ok.violations + failed.violations, [])
    }

    /// plan-17: the window opens at the half hour at or before the earliest row you can still take (here a door start
    /// 30 s before a half hour, 60 s before t, so the half hour before), never before the earliest window; with none
    /// earlier, the mode's own start.
    func test_window() {
        let tz = 3600
        let half: Double = TC.Plan.floorTick(Self.a, tz: tz) + 1800       // a local half hour
        let t: Double = half + 30
        XCTAssertEqual(TC.Plan.windowStart(t: t, mode: "now", at: nil, tz: tz, takeableStarts: [half - 30]), Int(half) - 1800)
        XCTAssertEqual(TC.Plan.windowStart(t: t, mode: "now", at: nil, tz: tz, takeableStarts: [half + 60]), Int(half))
        XCTAssertEqual(TC.Plan.windowStart(t: t, mode: "now", at: nil, tz: tz, takeableStarts: [half - 7200]), Int(half) - 1800)
        var s = TC.State()
        let f = TC.step(&s, .plan(TC.PlanIn(t: t, tz: tz, rows: [
            TC.PlanIn.Row(id: "J", start: half - 30, dep: half + 270, end: half + 3000, metres: 150)])))
        XCTAssertEqual(f.frame.plan?.window, Int(half) - 1800)
        XCTAssertEqual(f.frame.plan?.rows.first?.takeable, true)
    }

    /// The rows age at every step's time from the last answer (a clock tick, no new answer), and INV-33 holds.
    func test_rowsAge() {
        var s = TC.State()
        let r = Self.row("R", start: -60, dep: 0, end: 1800, metres: 80)
        let first = TC.step(&s, .plan(TC.PlanIn(t: Self.a - 30, tz: 3600, rows: [r])))
        XCTAssertEqual(first.frame.plan?.rows.first?.state, "open")
        let later = TC.step(&s, .clock(t: Self.a + 120, tz: 3600))
        XCTAssertEqual(later.frame.plan?.rows.first?.state, "mayBeLate")
        let gone = TC.step(&s, .clock(t: Self.a + 400, tz: 3600))
        XCTAssertEqual(gone.frame.plan?.rows.first?.state, "departed")
        XCTAssertEqual(first.violations + later.violations + gone.violations, [])
    }

    /// INV-33's check and repair: a broken frame row takes the recomputed state and is never more takeable.
    func test_inv33() {
        var m = TC.PlanMemory()
        let late = Self.row("L", start: 600, dep: 900, end: 4600)
        m.last = TC.PlanIn(t: Self.a, tz: 3600, mode: "arrive", at: Self.a + 3600, rows: [late])
        var f = TC.Plan.frame(m, t: Self.a)!
        XCTAssertEqual(TC.Plan.check(f, m, t: Self.a), [])
        f.rows[0].state = "open"
        f.rows[0].takeable = true
        let found = TC.Plan.check(f, m, t: Self.a)
        XCTAssertEqual(found.map(\.inv), ["INV-33"])
        let fixed = TC.Plan.repair(f, m, t: Self.a, found: found)
        XCTAssertEqual(fixed.rows[0].state, "afterDeadline")
        XCTAssertFalse(fixed.rows[0].takeable)
        var empty = TC.Plan.frame(TC.PlanMemory(last: TC.PlanIn(t: Self.a, rows: [])), t: Self.a)!
        empty.rows = [TC.PlanFrame.Row(id: "X", state: "open", takeable: true, start: 0, dep: 0, end: 0)]
        let e = TC.Plan.check(empty, TC.PlanMemory(last: TC.PlanIn(t: Self.a, rows: [])), t: Self.a)
        XCTAssertTrue(e.contains { $0.key == "" })
    }

    /// The host reads the frame: the rows' states, Take, the best and the chart window come from `frame.plan`; the
    /// answer's rows go to the core on each answer and each re-read (`sendPlan`); the keep and the dominance are the
    /// core's, by door start (no `LiveKeep.keep`, no `PlanCompare.useful` in Plan).
    func test_hostReadsFrame() throws {
        let view = SourceScan.code(try TravelFiles.source("ios/App/PlanResultsView.swift"))
        XCTAssertFalse(view.contains("ResultsChart.catchable(") || view.contains("ResultsChart.state("))
        XCTAssertTrue(view.contains("travel.frame.plan?.rows"))
        XCTAssertTrue(view.contains("travel.frame.plan?.window"))
        let model = SourceScan.code(try TravelFiles.source("ios/App/PlanTrip.swift"))
        XCTAssertFalse(model.contains("LiveKeep.keep(") || model.contains("PlanCompare.useful("))
        XCTAssertTrue(model.contains("TravelHost.shared.send(.plan(TC.PlanIn("))
        XCTAssertGreaterThanOrEqual(model.components(separatedBy: "sendPlan(here:").count - 1, 4)
    }
}
