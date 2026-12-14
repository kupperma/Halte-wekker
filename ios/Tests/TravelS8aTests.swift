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
}
