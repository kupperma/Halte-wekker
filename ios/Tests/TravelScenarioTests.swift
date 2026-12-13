import XCTest

/// L2/L3a scenarios and the coverage test (VECTORS-PLAN 4, 7.1; SPEC 2.8 point 3): for every step up to `current` in
/// docs/travel/tc-claims.json, every claimed id has a scenario that covers it, every regression id a case, and every
/// ios host test names a test method that exists (SPEC A.5); from S1a the scenario runner (`test_all`,
/// TravelScenarioRunner) runs them. Android's twin is TravelScenarioTest.kt.
final class TravelScenarioTests: XCTestCase {
    private func claims() throws -> [String: Any] {
        try TravelFiles.object("tc-claims.json")
    }

    /// The scenarios of a file in docs/travel; none if the file is not there yet.
    private func scenarios(_ name: String) throws -> [[String: Any]] {
        guard TravelFiles.exists(name) else { return [] }
        return try TravelFiles.object(name)["scenarios"] as? [[String: Any]] ?? []
    }

    /// The ids each scenario file up to the current step keeps fixed (`regression`), with tc-field-rides.json.
    private func keptIds() throws -> Set<String> {
        let files = try TravelSteps.shippedSteps().map { "tc-scenarios-\($0).json" } + ["tc-field-rides.json"]
        var out: Set<String> = []
        for name in files {
            for s in try scenarios(name) { out.formUnion(TravelFiles.strings(s["regression"])) }
        }
        return out
    }

    /// Per step, the ids its own scenarios cover (VECTORS-PLAN 4.2 rule 6): those of its tc-scenarios-<step>.json and of
    /// the field cases whose `step` is that step. A scenario of another step does not count.
    static func coveredByStep(stepFiles: [String: [[String: Any]]], field: [[String: Any]]) -> [String: Set<String>] {
        var out: [String: Set<String>] = [:]
        for (step, list) in stepFiles {
            for s in list { out[step, default: []].formUnion(TravelFiles.strings(s["covers"])) }
        }
        for s in field {
            guard let step = s["step"] as? String else { continue }
            out[step, default: []].formUnion(TravelFiles.strings(s["covers"]))
        }
        return out
    }

    /// "<step>: no scenario covers <id>" for every id a step claims that none of its own scenarios covers.
    static func uncovered(steps: [String], claims: [String: Any], covered: [String: Set<String>]) -> [String] {
        var out: [String] = []
        for step in steps {
            let mine = covered[step] ?? []
            for id in TravelFiles.strings(claims[step]) where !mine.contains(id) {
                out.append("\(step): no \(step) scenario (or \(step) field case) covers \(id)")
            }
        }
        return out
    }

    /// True if "Class/method" names an XCTest of this platform: ios/Tests holds Class.swift and it has `func method(`.
    static func hostTestExists(_ ref: String, under dir: String = "ios/Tests") -> Bool {
        let parts = ref.components(separatedBy: "/")
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return false }
        guard let path = TravelFiles.files(under: dir, ext: "swift").first(where: {
            ($0 as NSString).lastPathComponent == parts[0] + ".swift"
        }), let text = try? TravelFiles.source(path) else { return false }
        let method = "func\\s+" + NSRegularExpression.escapedPattern(for: parts[1]) + "\\s*\\("
        return (try? SourceScan.finds(method, SourceScan.code(text))) != nil
    }

    /// The form of an ios host test reference: an XCTest class and a `test_` method.
    static func iosRefWellFormed(_ ref: String) -> Bool {
        ref.range(of: "^[A-Z][A-Za-z0-9]*Tests/test_[A-Za-z0-9_]+$", options: .regularExpression) != nil
    }

    func test_claims() throws {
        let c = try claims()
        XCTAssertEqual((c["version"] as? NSNumber)?.intValue, 2)
        let order = try TravelSteps.order()
        XCTAssertTrue(order.contains(try TravelSteps.current()), "current is a step")
        let steps = try XCTUnwrap(c["steps"] as? [String: Any])
        for s in steps.keys { XCTAssertTrue(order.contains(s), "claims for a known step: \(s)") }
        let regression = c["regression"] as? [String: Any] ?? [:]
        let host = try XCTUnwrap(c["hostTests"] as? [String: Any])
        let shipped = try TravelSteps.shippedSteps()
        var stepFiles: [String: [[String: Any]]] = [:]
        for step in shipped { stepFiles[step] = try scenarios("tc-scenarios-\(step).json") }
        let covered = Self.coveredByStep(stepFiles: stepFiles, field: try scenarios("tc-field-rides.json"))
        let coveredAnywhere = covered.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        let kept = try keptIds()
        var bad: [String] = Self.uncovered(steps: shipped, claims: steps, covered: covered)
        for step in shipped {
            let claimed = TravelFiles.strings(steps[step])
            let fixed = TravelFiles.strings(regression[step])
            for id in fixed where !kept.contains(id) && !coveredAnywhere.contains(id) {
                bad.append("\(step): no case keeps \(id) fixed")
            }
            for id in claimed + fixed {
                guard let ref = (host[id] as? [String: Any])?["ios"] as? String else { continue }
                if !Self.hostTestExists(ref) { bad.append("\(step): host test \(ref) of \(id) does not exist") }
            }
        }
        for (id, v) in host {
            guard let ref = (v as? [String: Any])?["ios"] as? String else { continue }
            if !Self.iosRefWellFormed(ref) { bad.append("\(id): ios host test \(ref) is not Class/test_method") }
        }
        XCTAssertEqual(bad, [], "coverage (SPEC 2.8, A.5):\n" + bad.joined(separator: "\n"))
    }

    /// L2 and L3a (VECTORS-PLAN 4.2, 7.1): every scenario of every shipped step (tc-scenarios-<step>.json, from S1a) and
    /// every field case of a shipped step (tc-field-rides.json), in each of its modes, through `TC.step` with every
    /// invariant after every event; a violation it does not list under `repaired` fails, and so does a listed one that
    /// never fires. One canonical frame per event goes to ios/build/travel-out for tools/travel/compare.mjs.
    func test_all() throws {
        var bad: [String] = []
        var ran = 0
        for (step, list) in try runnable(&bad) {
            let r = Self.runScenarios(step: step, list)
            bad += r.bad
            ran += r.ran
        }
        if try TravelSteps.shippedSteps().contains(where: { $0 != "s0" }) {
            XCTAssertGreaterThan(ran, 0, "no scenario ran")
        }
        XCTAssertEqual(bad, [], "scenarios (VECTORS-PLAN 4):\n" + bad.joined(separator: "\n"))
    }

    /// One step's scenarios (and field cases), each in each of its modes, through `TC.step` with every invariant after
    /// every event: the problems found and the runs made (`test_all`; TravelStartTests runs S2a's before it ships).
    static func runScenarios(step: String, _ list: [[String: Any]]) -> (bad: [String], ran: Int) {
        var bad: [String] = []
        var ran = 0
        for s in list {
            let id: String = s["id"] as? String ?? "?"
            let platform: String = s["platform"] as? String ?? "both"
            guard platform == "both" || platform == "ios" else { continue }
            let given: [String] = TravelFiles.strings(s["modes"])
            let modes: [String] = given.isEmpty ? ["normal", "sparse"] : given
            if sparseRequired.contains(step) && !modes.contains("sparse") {
                bad.append("\(id): a \(step) scenario runs in sparse mode too (VECTORS-PLAN 4.3)")
            }
            let ev = TravelScenarioRunner.events(s, id)
            bad += ev.failures
            for mode in modes {
                guard mode == "normal" || mode == "sparse" || mode == "relaunch" else {
                    bad.append("\(id): mode \(mode) is not one of normal, sparse, relaunch")
                    continue
                }
                let name: String = id + " (" + mode + ")"
                var run: (results: [TravelScenarioRunner.Result], failures: [String])
                if mode == "relaunch" {
                    // (S5, VECTORS-PLAN 4.3) the state dropped at relaunchAfter, the Memo restored
                    guard let after = TravelJSON.num(s["relaunchAfter"]) else {
                        bad.append("\(id): relaunch mode without relaunchAfter")
                        continue
                    }
                    let r = TravelScenarioRunner.relaunch(ev.list, name, after: after)
                    run = (r.results, r.failures)
                    if let ri = r.restored {
                        let normal = TravelScenarioRunner.run(ev.list, id + " (normal)")
                        bad += TravelScenarioRunner.relaunchProblems(r.results, restored: ri, normal: normal.results, name)
                    } else {
                        bad.append("\(name): no event after relaunchAfter")
                    }
                } else {
                    let events = mode == "sparse" ? TravelScenarioRunner.sparse(ev.list) : ev.list
                    run = TravelScenarioRunner.run(events, name)
                }
                bad += run.failures
                bad += violationProblems(run.results, repaired: TravelFiles.strings(s["repaired"]), name)
                for x in s["expect"] as? [[String: Any]] ?? [] {
                    // (S5) an expectation for one mode only
                    if let m = x["mode"] as? String, m != mode { continue }
                    if let f = TravelScenarioRunner.check(x, run.results, sparse: mode == "sparse", name) { bad.append(f) }
                }
                TravelScenarioRunner.write(id, mode, run.results)
                ran += 1
            }
        }
        return (bad, ran)
    }

    /// Steps whose scenarios must also hold in sparse mode (VECTORS-PLAN 4.3).
    static let sparseRequired: Set<String> = ["s1a", "s2a", "s6b"]

    /// The scenarios to run, per step: each shipped step's own file (required from S1a) and its field cases.
    private func runnable(_ bad: inout [String]) throws -> [(String, [[String: Any]])] {
        var out: [(String, [[String: Any]])] = []
        let field: [[String: Any]] = try scenarios("tc-field-rides.json")
        for step in try TravelSteps.shippedSteps() where step != "s0" {
            let name = "tc-scenarios-\(step).json"
            if !TravelFiles.exists(name) { bad.append("\(step): \(name) is missing") }
            let mine: [[String: Any]] = try scenarios(name) + field.filter { $0["step"] as? String == step }
            out.append((step, mine))
        }
        return out
    }

    /// A violation a scenario does not list under `repaired`, and a listed one that never fired (4.2 rule 3).
    static func violationProblems(_ results: [TravelScenarioRunner.Result], repaired: [String], _ name: String) -> [String] {
        var out: [String] = []
        var fired: Set<String> = []
        for r in results {
            for v in r.violations {
                fired.insert(v)
                if !repaired.contains(v) { out.append("\(name): \(v) at t \(TC.Num.whole(r.t))") }
            }
        }
        for v in repaired where !fired.contains(v) { out.append("\(name): \(v) is listed as repaired but never fired") }
        return out
    }

    /// Self-test of the runner: sparse mode, the expectation rules and the violation rule on a small made-up scenario.
    func test_runner() {
        let a: Double = 1_797_000_000
        func look(_ t: Double, anchor: Double, verdict: String, key: String = "T305b|1797000000") -> [String: Any] {
            let w: [String: Any] = ["tz": 3600, "watching": true, "idle": true, "dockedKey": key, "line": "305·0001",
                                    "anchor": anchor, "verdict": verdict, "hold": "none", "movedMax": 0.0]
            return ["t": t, "watch": w]
        }
        var events: [[String: Any]] = []
        var t = a
        while t <= a + 1260 {
            events.append(look(t, anchor: a, verdict: t <= a + 60 ? "toCome" : "left"))
            events.append(["t": t + 30, "clock": true])
            t += 30
        }
        let scenario: [String: Any] = ["id": "self-test", "events": events]
        let ev = TravelScenarioRunner.events(scenario, "self-test")
        XCTAssertEqual(ev.failures, [])
        let sparse = TravelScenarioRunner.sparse(ev.list)
        XCTAssertFalse(sparse.contains { $0.kind == "clock" && $0.index != ev.list.last?.index })
        XCTAssertTrue(sparse.contains { $0.t == a + 90 }, "the verdict changed at a+90: kept")
        XCTAssertFalse(sparse.contains { $0.t == a + 120 }, "30 s after a kept look with the same payload: dropped")
        for (mode, list) in [("normal", ev.list), ("sparse", sparse)] {
            let run = TravelScenarioRunner.run(list, mode)
            XCTAssertEqual(run.failures, [])
            let isSparse = mode == "sparse"
            let stop: [String: Any] = ["t": a + 1200, "path": "effects", "containsKind": "stopWatching"]
            XCTAssertNil(TravelScenarioRunner.check(stop, run.results, sparse: isSparse, mode), mode)
            let once: [String: Any] = ["path": "effects", "containsKind": "stopWatching", "once": true]
            XCTAssertNil(TravelScenarioRunner.check(once, run.results, sparse: isSparse, mode), mode)
            let before: [String: Any] = ["within": [a, a + 1199], "path": "effects", "notContainsKind": "stopWatching"]
            XCTAssertNil(TravelScenarioRunner.check(before, run.results, sparse: false, mode), mode)
            let anchor: [String: Any] = ["t": a + 600, "path": "watch.anchor", "eq": a, "±": 0]
            XCTAssertNil(TravelScenarioRunner.check(anchor, run.results, sparse: isSparse, mode), mode)
            let wrong: [String: Any] = ["t": a + 600, "path": "watch.verdict", "eq": "toCome"]
            XCTAssertNotNil(TravelScenarioRunner.check(wrong, run.results, sparse: isSparse, mode), mode)
            let noGuard: [String: Any] = ["path": "log", "prefix": "ride guard", "count": 0]
            XCTAssertNil(TravelScenarioRunner.check(noGuard, run.results, sparse: isSparse, mode), mode)
            XCTAssertEqual(Self.violationProblems(run.results, repaired: [], mode), [])
            XCTAssertEqual(Self.violationProblems(run.results, repaired: ["INV-05"], mode).count, 1)
        }
        XCTAssertTrue(TravelScenarioRunner.same(NSNumber(value: 1_797_000_030), 1_797_000_000, tolerance: 60))
        XCTAssertFalse(TravelScenarioRunner.same(NSNumber(value: 1), true, tolerance: nil))
        let inner: [String: Any] = ["y": true, "x": NSNull()]
        XCTAssertEqual(TravelJSON.canonical(["b": 1, "a": inner, "c": "é\""] as [String: Any]),
                       "{\"a\":{\"y\":true},\"b\":1,\"c\":\"é\\\"\"}")
    }

    /// Self-test of the host-test lookup on this target's own methods.
    func test_harness() {
        XCTAssertTrue(Self.hostTestExists("TravelScenarioTests/test_claims"))
        XCTAssertTrue(Self.hostTestExists("TravelCoreTests/test_view"))
        XCTAssertFalse(Self.hostTestExists("TravelScenarioTests/test_nope"))
        XCTAssertFalse(Self.hostTestExists("NoSuchTests/test_claims"))
        XCTAssertFalse(Self.hostTestExists("TravelScenarioTests"))
        XCTAssertTrue(Self.iosRefWellFormed("HostGrepTests/test_goMapStartsHere"))
        XCTAssertFalse(Self.iosRefWellFormed("HostGrepTest/goMapStartsHere"))
    }

    /// Self-test of the per-step coverage (VECTORS-PLAN 4.2 rule 6): S3a claims ride-4 beside S1b's ride-4 (tc-claims.json),
    /// so S1b's scenario does not cover S3a's part; an S3a scenario or an S3a field case does.
    func test_coverageByStep() {
        let claims: [String: Any] = ["s1b": ["known-K15", "ride-4"], "s3a": ["ride-4", "ride-5"]]
        let s1b: [[String: Any]] = [["id": "s1b-k15-ic-not-calling", "covers": ["known-K15", "ride-4"]]]
        let s3a: [[String: Any]] = [["id": "s3a-one-next-ride", "covers": ["ride-5"]]]
        let none = Self.coveredByStep(stepFiles: ["s1b": s1b, "s3a": s3a], field: [])
        XCTAssertEqual(Self.uncovered(steps: ["s1b", "s3a"], claims: claims, covered: none),
                       ["s3a: no s3a scenario (or s3a field case) covers ride-4"])
        let s1bField: [[String: Any]] = [["id": "F1", "step": "s1b", "covers": ["ride-4"]]]
        let stillNone = Self.coveredByStep(stepFiles: ["s1b": s1b, "s3a": s3a], field: s1bField)
        XCTAssertEqual(Self.uncovered(steps: ["s1b", "s3a"], claims: claims, covered: stillNone).count, 1)
        let s3aField: [[String: Any]] = [["id": "F10", "step": "s3a", "covers": ["ride-4"]]]
        let both = Self.coveredByStep(stepFiles: ["s1b": s1b, "s3a": s3a], field: s3aField)
        XCTAssertEqual(Self.uncovered(steps: ["s1b", "s3a"], claims: claims, covered: both), [])
        XCTAssertEqual(Self.uncovered(steps: ["s1b"], claims: claims, covered: none), [], "only shipped steps count")
    }
}
