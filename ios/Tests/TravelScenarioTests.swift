import XCTest

/// L2/L3a scenarios and the coverage test (VECTORS-PLAN 4, 7.1; SPEC 2.8 point 3). S0 has no engine yet, so it holds the
/// claims check only: for every step up to `current` in docs/travel/tc-claims.json, every claimed id has a scenario that
/// covers it, every regression id a case, and every ios host test names a test method that exists (SPEC A.5). S1a adds
/// the scenario runner (`test_all`) beside it. Android's twin is TravelScenarioTest.kt.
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
