import XCTest

/// L2/L3a scenarios and the coverage test (VECTORS-PLAN 4, 7.1; SPEC 2.8 point 3). S0 has no engine yet, so it holds the
/// claims check only: for every step up to `current` in docs/travel/tc-claims.json, every claimed id has a scenario that
/// covers it, every regression id a case, and every ios host test names a test method that exists (SPEC A.5). S1a adds
/// the scenario runner (`test_all`) beside it. Android's twin is TravelScenarioTest.kt.
final class TravelScenarioTests: XCTestCase {
    private func claims() throws -> [String: Any] {
        try TravelFiles.object("tc-claims.json")
    }

    /// The ids each scenario file up to the current step covers (`covers`) or keeps fixed (`regression`), with
    /// tc-field-rides.json.
    private func scenarioIds(_ key: String) throws -> Set<String> {
        let files = try TravelSteps.shippedSteps().map { "tc-scenarios-\($0).json" } + ["tc-field-rides.json"]
        var out: Set<String> = []
        for name in files where TravelFiles.exists(name) {
            for s in try TravelFiles.object(name)["scenarios"] as? [[String: Any]] ?? [] {
                out.formUnion(TravelFiles.strings(s[key]))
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
        let covered = try scenarioIds("covers")
        let kept = try scenarioIds("regression")
        var bad: [String] = []
        for step in try TravelSteps.shippedSteps() {
            let claimed = TravelFiles.strings(steps[step])
            let fixed = TravelFiles.strings(regression[step])
            for id in claimed where !covered.contains(id) { bad.append("\(step): no scenario covers \(id)") }
            for id in fixed where !kept.contains(id) && !covered.contains(id) { bad.append("\(step): no case keeps \(id) fixed") }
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
}
