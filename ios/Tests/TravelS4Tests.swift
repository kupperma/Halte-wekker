import XCTest

/// S4 (SPEC 4.10, 5, 6 S4): stops by where the vehicle is (`TC.Along`, docs/travel/tc-along-vectors.json: vehicleIndex,
/// passed, rows, nextStop, samples, observedLate), INV-19, 20, 21 (tc-inv-vectors.json `aboutS4`) and the Live
/// Activity's stop marks (tc-project-vectors.json `activityS4`), shared with Android's TravelCoreTest. Each along case
/// runs its events through a fresh state with `TC.step`, as the scenario runner does.
final class TravelS4Tests: XCTestCase {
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

    // MARK: sections

    func test_sections() throws {
        let along = try Self.file("tc-along-vectors.json")
        let want: Set<String> = ["vehicleIndex", "passed", "rows", "nextStop", "samples", "observedLate"]
        XCTAssertEqual(Set(along.filter { $0.value is [Any] }.keys), want)
        let inv = try Self.file("tc-inv-vectors.json")
        for s in ["INV-19", "INV-20", "INV-21"] {
            XCTAssertNotNil(inv[s] as? [Any], "tc-inv-vectors.json section " + s)
        }
        let project = try Self.file("tc-project-vectors.json")
        XCTAssertNotNil(project["activityS4"] as? [Any], "tc-project-vectors.json section activityS4")
    }

    // MARK: TCAlong (SPEC 4.10)

    /// One along case: its events from a fresh state, every violation of the run as the case says (none), the results
    /// and the state the last step left (the Trust's samples).
    private func run(_ c: [String: Any], _ name: String) throws -> (results: [TravelScenarioRunner.Result], state: TC.State) {
        let input = try XCTUnwrap(c["in"] as? [String: Any], name + ": in")
        let ev = TravelScenarioRunner.events(input, name)
        XCTAssertEqual(ev.failures, [], name + ": events")
        var s = TC.State()
        let r = TravelScenarioRunner.run(ev.list, name, state: &s)
        XCTAssertEqual(r.failures, [], name + ": run")
        XCTAssertFalse(r.results.isEmpty, name + ": no step")
        let w = c["want"] as? [String: Any] ?? [:]
        let all: [String] = r.results.flatMap(\.violations)
        XCTAssertEqual(all, TravelFiles.strings(w["violations"]), name + ": violations")
        return (r.results, s)
    }

    private static func ride(_ r: TravelScenarioRunner.Result?) -> [String: Any]? {
        r?.frame["ride"] as? [String: Any]
    }

    /// Each case of a section: `got` gives the want's keys from the run.
    private func along(_ section: String, min: Int,
                       _ got: ([TravelScenarioRunner.Result], TC.State) -> [String: Any]) throws {
        let cs = try Self.cases(try Self.file("tc-along-vectors.json"), section)
        XCTAssertGreaterThanOrEqual(cs.count, min, section)
        for c in cs {
            let name: String = section + "/" + (c["name"] as? String ?? "")
            let r = try run(c, name)
            let w = try XCTUnwrap(c["want"] as? [String: Any], name + ": want")
            let have: [String: Any] = got(r.results, r.state)
            for k in w.keys.sorted() where k != "violations" {
                XCTAssertEqual(Self.canon(have[k]), Self.canon(w[k]), name + ": " + k)
            }
        }
    }

    func test_vehicleIndex() throws {
        try along("vehicleIndex", min: 8) { rs, _ in ["along": Self.ride(rs.last)?["along"] ?? NSNull()] }
    }

    func test_passed() throws {
        try along("passed", min: 4) { rs, _ in
            let per: [Any] = rs.map { r in
                let a = Self.ride(r)?["along"] as? [String: Any]
                return a?["passed"] ?? NSNull()
            }
            return ["passed": per]
        }
    }

    func test_rows() throws {
        try along("rows", min: 6) { rs, _ in ["stops": Self.ride(rs.last)?["stops"] ?? NSNull()] }
    }

    func test_nextStop() throws {
        try along("nextStop", min: 5) { rs, _ in ["nextStop": Self.ride(rs.last)?["nextStop"] ?? NSNull()] }
    }

    /// The Trust's road samples after the run, the shown metres and how they were measured, and the INV-20 guard lines
    /// (a dropped reading is logged once per key, not a violation: the sample never got in).
    func test_samples() throws {
        try along("samples", min: 6) { rs, s in
            let samples: [Any] = s.ride.samples.map { x -> Any in
                let pair: [Any] = [Self.number(x.t), Self.number(x.remaining)]
                return pair
            }
            let logs: [String] = rs.flatMap(\.logs).filter { $0.hasPrefix("ride guard · INV-20") }
            let r = Self.ride(rs.last)
            return ["samples": samples, "metres": r?["metres"] ?? NSNull(), "metresBy": r?["metresBy"] ?? NSNull(),
                    "logs": logs]
        }
    }

    func test_observedLate() throws {
        try along("observedLate", min: 3) { rs, _ in
            let sources: [Any] = rs.map { r in
                let a = Self.ride(r)?["arrival"] as? [String: Any]
                return a?["source"] ?? NSNull()
            }
            let r = Self.ride(rs.last)
            return ["sources": sources, "arrival": r?["arrival"] ?? NSNull(), "words": r?["words"] ?? NSNull()]
        }
    }

    private static func number(_ x: Double) -> Any {
        x == x.rounded() && abs(x) < 9e15 ? Int(x) as Any : x as Any
    }

    // MARK: INV-19, 20, 21 (SPEC 5)

    /// A case: the frame, the rows' memory before (`prevAlong`), the readings with how each was measured, and the
    /// lateness seen at the last two stops passed. The violations in order, the repaired ride (INV-21 with the last
    /// lateness seen) and the readings INV-20 keeps.
    private func alongInv(_ id: String, min: Int) throws {
        let cs = try Self.cases(try Self.file("tc-inv-vectors.json"), id)
        XCTAssertGreaterThanOrEqual(cs.count, min, id)
        var fired = false
        var clean = false
        for c in cs {
            let name: String = id + "/" + (c["name"] as? String ?? "")
            let frame: TC.Frame = try TravelJSON.frameIn(try XCTUnwrap(c["frame"] as? [String: Any], name + ": frame"), name)
            let r: TC.RideFrame = try XCTUnwrap(frame.ride, name + ": ride")
            var before = TC.AlongMemory()
            if let p = c["prevAlong"] as? [String: Any] {
                before = TC.AlongMemory(key: p["key"] as? String, passed: TravelJSON.int(p["passed"]))
            }
            let readings: [TC.Along.Reading] = try Self.readings(c["samples"], name)
            let cross: [Double] = (c["cross"] as? [Any] ?? []).compactMap { TravelJSON.num($0) }
            let got: [TC.Violation] = TC.Inv.checkAlong(r, before: before, readings: readings, cross: cross)
            let w = try XCTUnwrap(c["want"] as? [String: Any], name + ": want")
            XCTAssertEqual(got.map(\.inv), TravelFiles.strings(w["violations"]), name + ": violations")
            let fixed: TC.RideFrame = TC.Inv.repairAlong(r, violations: got, before: before, lateness: cross.last)
            let rep = try XCTUnwrap(w["repaired"] as? [String: Any], name + ": repaired")
            XCTAssertEqual(TravelJSON.int(rep["t"]), frame.t, name + ": repaired t")
            XCTAssertEqual(TravelJSON.canonical(TravelJSON.ride(fixed)), Self.canon(rep["ride"]), name + ": repaired ride")
            let kept = TC.Along.kept(readings, isTrain: r.vehicle.kind == .train).kept
            XCTAssertEqual(Self.canon(kept.map(Self.reading)), Self.canon(w["samples"]), name + ": kept samples")
            if got.isEmpty { clean = true } else { fired = true }
        }
        XCTAssertTrue(fired, id + " has a violating case")
        XCTAssertTrue(clean, id + " has a clean case")
    }

    private static func readings(_ o: Any?, _ name: String) throws -> [TC.Along.Reading] {
        var out: [TC.Along.Reading] = []
        for x in o as? [[String: Any]] ?? [] {
            let t: Double = try XCTUnwrap(TravelJSON.num(x["t"]), name + ": sample t")
            let m: Double = try XCTUnwrap(TravelJSON.num(x["m"]), name + ": sample m")
            out.append(TC.Along.Reading(sample: RideEta.Sample(t: t, remaining: m), by: x["by"] as? String ?? "road"))
        }
        return out
    }

    private static func reading(_ x: TC.Along.Reading) -> [String: Any] {
        ["t": number(x.sample.t), "m": number(x.sample.remaining), "by": x.by]
    }

    func test_inv19() throws { try alongInv("INV-19", min: 4) }
    func test_inv20() throws { try alongInv("INV-20", min: 3) }
    func test_inv21() throws { try alongInv("INV-21", min: 3) }

    // MARK: the S4 review's keep and fix-time rules (the step-level cases are the along vectors)

    /// A time pass is kept only while no place was ever known for the key; once one was, it is shown but not kept, so
    /// the place undoes it when it comes back. A place pass and the board rule are always kept.
    func test_timePassNotKeptOncePlaced() {
        var m = TC.AlongMemory(key: "TRUN-A", passed: nil)
        TC.Along.keepPassed(&m, 4, by: .time, boardP: nil)
        XCTAssertEqual(m.passed, 4, "no place known yet: the time pass is kept")
        m = TC.AlongMemory(key: "TRUN-A", passed: 3, placed: true)
        TC.Along.keepPassed(&m, 4, by: .time, boardP: nil)
        XCTAssertEqual(m.passed, 3, "a place was known: the time pass is shown, never kept")
        m = TC.AlongMemory(key: "TRUN-A", passed: nil, placed: true)
        TC.Along.keepPassed(&m, 4, by: .time, boardP: 0)
        XCTAssertEqual(m.passed, 0, "the board rule is kept")
        m = TC.AlongMemory(key: "TRUN-A", passed: 3, placed: true)
        TC.Along.keepPassed(&m, 5, by: .you, boardP: nil)
        XCTAssertEqual(m.passed, 5, "a place pass is kept")
        TC.Along.keepPassed(&m, 6, by: .vehicle, boardP: nil)
        XCTAssertEqual(m.passed, 6)
    }

    /// Readings are timed by their fix (t - fixAge); two readings of the same fix are never judged, and under 1 s apart
    /// only the jump and back rules apply.
    func test_readingsByTheirFix() {
        XCTAssertEqual(TC.Along.fixTime(fixAge: 2, t: 100), 98)
        XCTAssertEqual(TC.Along.fixTime(fixAge: nil, t: 100), 100)
        XCTAssertEqual(TC.Along.fixTime(fixAge: 0, t: 100), 100)
        XCTAssertEqual(TC.Along.fixTime(fixAge: -3, t: 100), 100)
        XCTAssertEqual(TC.Along.fixTime(fixAge: .nan, t: 100), 100)
        let a = RideEta.Sample(t: 98, remaining: 6000)
        XCTAssertNil(TC.Along.implausible(a, RideEta.Sample(t: 98, remaining: 5000), isTrain: false), "the same fix")
        XCTAssertNil(TC.Along.implausible(a, RideEta.Sample(t: 98.5, remaining: 5960), isTrain: false),
                     "40 m in 0.5 s: too close for a speed")
        XCTAssertNotNil(TC.Along.implausible(a, RideEta.Sample(t: 98.5, remaining: 6200), isTrain: false),
                        "200 m back in 0.5 s: the back rule holds")
        XCTAssertNotNil(TC.Along.implausible(a, RideEta.Sample(t: 98.5, remaining: 5400), isTrain: false),
                        "600 m forward in 0.5 s: the jump rule holds")
        XCTAssertEqual(TC.Along.implausible(a, RideEta.Sample(t: 100, remaining: 5900), isTrain: false), "-100 m in 2 s")
    }

    /// Each S4 invariant's guard word (SPEC 2.5: a repair only degrades).
    func test_guardWords() {
        XCTAssertEqual(TC.Inv.repairWords("INV-19"), "rebuilt")
        XCTAssertEqual(TC.Inv.repairWords("INV-20"), "dropped")
        XCTAssertEqual(TC.Inv.repairWords("INV-21"), "late")
    }

    // MARK: the Live Activity's stop marks (TCProject)

    func test_activityS4() throws {
        let cs = try Self.cases(try Self.file("tc-project-vectors.json"), "activityS4")
        XCTAssertGreaterThanOrEqual(cs.count, 4)
        for c in cs {
            let name: String = "activityS4/" + (c["name"] as? String ?? "")
            let i = try XCTUnwrap(c["in"] as? [String: Any], name + ": in")
            let frame: TC.Frame = try TravelJSON.frameIn(try XCTUnwrap(i["frame"] as? [String: Any], name + ": frame"), name)
            let got: TC.Project.ActivityS4 = TC.Project.activityS4(frame)
            let have: [String: Any] = ["stops": got.stops]
            XCTAssertEqual(TravelJSON.canonical(have), Self.canon(c["want"]), name)
        }
    }
}
