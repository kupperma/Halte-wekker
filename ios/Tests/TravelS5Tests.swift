import XCTest

/// S5 (SPEC 4.11, 3.8, 5, 6 S5): trip identity (`TC.Keys`, docs/travel/tc-keys-vectors.json: rideKey, tripKey,
/// dockedChange, handoff, restore), INV-22, 23, 24, 37 (tc-inv-vectors.json `aboutS5`), shared with Android's
/// TravelCoreTest. The event cases run through a fresh state with `TC.step`, as the scenario runner does.
final class TravelS5Tests: XCTestCase {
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

    /// An effect as the shared files write it: a log line without its field-log kind (always `ride` for S5).
    private static func shared(_ e: [String: Any]) -> [String: Any] {
        var x = e
        if x["kind"] as? String == "log" { x["logKind"] = nil }
        return x
    }

    // MARK: sections

    func test_sections() throws {
        let keys = try Self.file("tc-keys-vectors.json")
        let want: Set<String> = ["rideKey", "tripKey", "dockedChange", "handoff", "restore"]
        XCTAssertEqual(Set(keys.filter { $0.value is [Any] }.keys), want)
        let inv = try Self.file("tc-inv-vectors.json")
        for s in ["INV-22", "INV-23", "INV-24", "INV-37"] {
            XCTAssertNotNil(inv[s] as? [Any], "tc-inv-vectors.json section " + s)
        }
    }

    // MARK: keys (SPEC 4.11)

    func test_rideKey() throws {
        let cs = try Self.cases(try Self.file("tc-keys-vectors.json"), "rideKey")
        XCTAssertGreaterThanOrEqual(cs.count, 4)
        for c in cs {
            let name: String = "rideKey/" + (c["name"] as? String ?? "")
            let trip: TC.DoorTripIn = try TravelJSON.doorTripIn(["rides": [try XCTUnwrap(c["in"])]], name)
            let r: TC.DoorTripIn.Ride = try XCTUnwrap(trip.rides.first, name)
            let w = try XCTUnwrap(c["want"] as? [String: Any], name + ": want")
            XCTAssertEqual(TC.Keys.rideKey(r), w["key"] as? String, name)
        }
    }

    func test_tripKey() throws {
        let cs = try Self.cases(try Self.file("tc-keys-vectors.json"), "tripKey")
        XCTAssertGreaterThanOrEqual(cs.count, 3)
        for c in cs {
            let name: String = "tripKey/" + (c["name"] as? String ?? "")
            let trip: TC.DoorTripIn = try TravelJSON.doorTripIn(c["in"], name)
            let w = try XCTUnwrap(c["want"] as? [String: Any], name + ": want")
            XCTAssertEqual(TC.Keys.tripKey(trip), w["key"] as? String, name + ": key")
            XCTAssertEqual(TC.Keys.short(trip), w["short"] as? String, name + ": short")
            XCTAssertEqual(TC.Keys.short(TC.TripSnap(trip)), w["short"] as? String, name + ": short of the snapshot")
            XCTAssertEqual(TC.TripSnap(trip).key, w["key"] as? String, name + ": snapshot key")
        }
    }

    /// The event cases: per step the dock and itinerary (once the dock memory holds anything), the effects in order and
    /// the violations.
    private func events(_ section: String, min: Int) throws {
        let cs = try Self.cases(try Self.file("tc-keys-vectors.json"), section)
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
                XCTAssertEqual(Self.canon(got.frame["itinerary"]), Self.canon(want["itinerary"]), at + ": itinerary")
                XCTAssertEqual(Self.canon(got.effects.map(Self.shared)), Self.canon(want["effects"] ?? []), at + ": effects")
                XCTAssertEqual(got.violations, TravelFiles.strings(want["violations"]), at + ": violations")
            }
        }
    }

    func test_dockedChange() throws { try events("dockedChange", min: 5) }
    func test_handoff() throws { try events("handoff", min: 5) }
    func test_restore() throws { try events("restore", min: 3) }

    // MARK: INV-22, 23, 24, 37 (SPEC 5)

    /// A case: the event, the S5 part of the frame before it (`prev`) and after it, the step's log and notice effects.
    /// The violations in order with key and detail, and the repaired frame and effects.
    private func dockInv(_ id: String, min: Int) throws {
        let cs = try Self.cases(try Self.file("tc-inv-vectors.json"), id)
        XCTAssertGreaterThanOrEqual(cs.count, min, id)
        var fired = false
        var clean = false
        for c in cs {
            let name: String = id + "/" + (c["name"] as? String ?? "")
            let ev = TravelScenarioRunner.events(["events": [try XCTUnwrap(c["event"])]], name)
            XCTAssertEqual(ev.failures, [], name + ": event")
            let e: TC.Event = try XCTUnwrap(Self.coreEvent(try XCTUnwrap(ev.list.first, name), name), name + ": event")
            let frame: TC.Frame = try TravelJSON.frameIn(try XCTUnwrap(c["frame"] as? [String: Any], name + ": frame"), name)
            var prev: TC.DockFrame?
            var prevItin: TC.ItinFrame?
            if let p = c["prev"] as? [String: Any] {
                var withT: [String: Any] = p
                withT["t"] = frame.t
                let pf: TC.Frame = try TravelJSON.frameIn(withT, name)
                prev = pf.dock
                prevItin = pf.itinerary
            }
            let effects: [TC.Effect] = try TravelJSON.effectsIn(c["effects"] as? [[String: Any]] ?? [], name)
            let found: [TC.Violation] = TC.Dock.check(prev: prev, prevItin: prevItin, frame: frame, event: e, effects: effects)
            let w = try XCTUnwrap(c["want"] as? [String: Any], name + ": want")
            let want: [[String: Any]] = w["violations"] as? [[String: Any]] ?? []
            XCTAssertEqual(found.map(\.inv), want.map { $0["inv"] as? String ?? "" }, name + ": violations")
            XCTAssertEqual(found.map(\.key), want.map { $0["key"] as? String ?? "" }, name + ": keys")
            XCTAssertEqual(found.map(\.detail), want.map { $0["detail"] as? String ?? "" }, name + ": details")
            let fixed = found.isEmpty ? (frame: frame, effects: effects)
                : TC.Dock.repair(prev: prev, frame: frame, event: e, effects: effects, found: found)
            let rep = try XCTUnwrap(w["repaired"] as? [String: Any], name + ": repaired")
            let rf = try XCTUnwrap(rep["frame"] as? [String: Any], name + ": repaired frame")
            let got: [String: Any] = TravelJSON.frame(fixed.frame)
            XCTAssertEqual(Self.canon(got["dock"]), Self.canon(rf["dock"]), name + ": repaired dock")
            XCTAssertEqual(Self.canon(got["itinerary"]), Self.canon(rf["itinerary"]), name + ": repaired itinerary")
            XCTAssertEqual(Self.canon(fixed.effects.map { Self.shared(TravelJSON.effect($0)) }), Self.canon(rep["effects"] ?? []),
                           name + ": repaired effects")
            if found.isEmpty { clean = true } else { fired = true }
        }
        XCTAssertTrue(fired, id + " has a violating case")
        XCTAssertTrue(clean, id + " has a clean case")
    }

    /// One event of a case as the core takes it (the scenario runner's reading).
    private static func coreEvent(_ e: TravelScenarioRunner.Event, _ name: String) throws -> TC.Event? {
        let o: [String: Any] = e.payload as? [String: Any] ?? [:]
        switch e.kind {
        case "user": return .user(try TravelJSON.userIn(o, name, t: e.t))
        case "dock": return .dock(try TravelJSON.dockEventIn(o, name, t: e.t))
        case "restore": return .restore(try TravelJSON.restoreEventIn(o, name, t: e.t))
        case "clock": return .clock(t: e.t, tz: TravelJSON.int(o["tz"]) ?? 3600)
        default: return nil
        }
    }

    func test_inv22() throws { try dockInv("INV-22", min: 4) }
    func test_inv23() throws { try dockInv("INV-23", min: 3) }
    func test_inv24() throws { try dockInv("INV-24", min: 5) }
    func test_inv37() throws { try dockInv("INV-37", min: 3) }

    /// Each S5 invariant's guard word (SPEC 2.5: a repair only degrades).
    func test_guardWords() {
        XCTAssertEqual(TC.Inv.repairWords("INV-22"), "set to the tapped trip")
        XCTAssertEqual(TC.Inv.repairWords("INV-23"), "previous trip kept")
        XCTAssertEqual(TC.Inv.repairWords("INV-24"), "one line")
        XCTAssertEqual(TC.Inv.repairWords("INV-37"), "restored")
    }

    // MARK: the engine's own S5 rules (beyond the shared cases)

    private func trip(_ id: String, dep: Double, line: String = "5") -> TC.DoorTripIn {
        TC.DoorTripIn(rides: [TC.DoorTripIn.Ride(trip: id, line: line, kind: "bus", from: "stop:s", dep: dep, arr: dep + 900)])
    }

    /// An answer without the docked trip asks for its own trip at most once a minute per ride key (`want`), and never
    /// moves the key (INV-23).
    func test_wantOncePerMinute() {
        var s = TC.State()
        let t0: Double = 50_000
        let a = trip("TA01", dep: t0 + 1800), b = trip("TB01", dep: t0 + 2400)
        _ = TC.step(&s, .user(TC.UserIn(t: t0, take: a, tz: 0)))
        func wants(_ t: Double) -> Int {
            TC.step(&s, .dock(TC.DockIn(t: t, tz: 0, trips: [b], best: 0))).effects.filter {
                if case .want = $0 { return true }
                return false
            }.count
        }
        XCTAssertEqual(wants(t0 + 10), 1)
        XCTAssertEqual(wants(t0 + 40), 0, "within the minute")
        XCTAssertEqual(wants(t0 + 70), 1, "a minute after the last")
        XCTAssertEqual(s.dock.key, TC.Keys.tripKey(a))
        XCTAssertEqual(TC.step(&s, .clock(t: t0 + 80, tz: 0)).frame.dock?.inAnswer, false)
    }

    /// A relaunch: the Memo the core emitted brings back the docked trip, its version and the guard lines of the ride
    /// key, with one restore line; the restore step itself emits no Memo.
    func test_memoRoundTripThroughRestore() throws {
        var s = TC.State()
        let t0: Double = 50_000
        let a = trip("TA01", dep: t0 + 1800)
        var memo: TC.Memo?
        for x in TC.step(&s, .user(TC.UserIn(t: t0, take: a, tz: 0))).effects {
            if case .memo(let m) = x { memo = m }
        }
        let m = try XCTUnwrap(memo)
        XCTAssertEqual(m.tripKey, TC.Keys.tripKey(a))
        XCTAssertEqual(m.version, 1)
        var fresh = TC.State()
        let r = TC.step(&fresh, .restore(TC.RestoreIn(t: t0 + 60, memo: m, tz: 0)))
        XCTAssertEqual(r.frame.dock?.tripKey, TC.Keys.tripKey(a))
        XCTAssertEqual(r.frame.itinerary?.version, 1)
        XCTAssertEqual(r.violations, [])
        XCTAssertFalse(r.effects.contains { if case .memo = $0 { return true }; return false })
        let lines: [String] = r.effects.compactMap { if case .log(_, let l) = $0 { return l }; return nil }
        XCTAssertEqual(lines, ["ride restore · " + TC.Keys.short(a) + " v1 · 0 told"])
    }
}
