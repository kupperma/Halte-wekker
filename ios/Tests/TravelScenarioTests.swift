import XCTest

/// The scenario side of the travel core (VECTORS-PLAN 4, 7.1). S0 ships the coverage check of docs/travel/tc-claims.json
/// (SPEC 2.8 item 3, Appendix A.5): for every step shipped so far, each issue id it claims is covered by a scenario of
/// that step's file (or a field ride), and each iOS host test named for it exists in ios/Tests. The scenario runner
/// (`test_all`) comes with the first scenario file (S1a).
final class TravelScenarioTests: XCTestCase {
    /// "Class/method" names an existing test: ios/Tests/Class.swift defines `func method(`.
    static func methodExists(_ ref: String) -> Bool {
        let parts = ref.split(separator: "/").map(String.init)
        guard parts.count == 2, !parts[0].isEmpty, parts[1].hasPrefix("test_") else { return false }
        let path = "ios/Tests/" + parts[0] + ".swift"
        guard let text = try? TravelFiles.source(path) else { return false }
        return text.contains("class " + parts[0]) && text.contains("func " + parts[1] + "(")
    }

    /// The ids the scenarios of `step` (and the field rides) say they cover.
    static func covered(step: String) throws -> Set<String> {
        var out: Set<String> = []
        for name in ["tc-scenarios-\(step).json", "tc-field-rides.json"] where TravelFiles.exists(name) {
            let o = try TravelFiles.object(name)
            for s in o["scenarios"] as? [[String: Any]] ?? [] {
                for id in s["covers"] as? [String] ?? [] { out.insert(id) }
            }
        }
        return out
    }

    func test_claims() throws {
        let claims = try TravelFiles.object("tc-claims.json")
        let steps = claims["steps"] as? [String: Any] ?? [:]
        let hostTests = claims["hostTests"] as? [String: Any] ?? [:]
        for step in steps.keys {
            XCTAssertTrue(TravelSteps.order.contains(step), "tc-claims.json: unknown step \(step)")
        }
        for step in TravelSteps.shipped {
            let ids = steps[step] as? [String] ?? []
            let covers = try Self.covered(step: step)
            for id in ids {
                XCTAssertTrue(covers.contains(id), "\(step) claims \(id) but no scenario covers it")
                let host = hostTests[id] as? [String: Any] ?? [:]
                if let m = host["ios"] as? String {
                    XCTAssertTrue(Self.methodExists(m), "\(id): host test \(m) not found in ios/Tests")
                }
            }
        }
        for (id, v) in hostTests {
            let host = v as? [String: Any] ?? [:]
            if let m = host["ios"] as? String {
                XCTAssertTrue(m.range(of: "^[A-Z][A-Za-z]+Tests/test_[A-Za-z0-9_]+$", options: .regularExpression) != nil,
                              "\(id): iOS host test \(m) is not Class/test_name")
            }
        }
    }

    func test_claimsSelfTest() {
        XCTAssertTrue(Self.methodExists("TravelScenarioTests/test_claims"))
        XCTAssertTrue(Self.methodExists("DockHoldTests/test_constants"))
        XCTAssertFalse(Self.methodExists("DockHoldTests/test_noSuchMethod"))
        XCTAssertFalse(Self.methodExists("NoSuchClassTests/test_claims"))
        XCTAssertFalse(Self.methodExists("TravelScenarioTests"))
        XCTAssertFalse(Self.methodExists("TravelScenarioTests/claims"))
    }
}
