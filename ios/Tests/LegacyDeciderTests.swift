import XCTest

/// SPEC 3.7, A.3: every place that starts a ride or sets the vehicle is listed in docs/travel/decider-allow.json (rule
/// in its `about`), and from its step on it carries `// TC: <tag>` and its count of call lines is pinned, so no new
/// decider appears unseen. S1c adds `test_vehicleWritesOnlyInSetVehicle`, S2a `test_startsOnlyFromEffects`. S0: the
/// schema, the (still empty) active list and a self-test. Android's twin is LegacyDeciderTest.kt.
final class LegacyDeciderTests: XCTestCase {
    private func file() throws -> [String: Any] {
        try TravelFiles.object("decider-allow.json")
    }

    private func sites() throws -> [[String: Any]] {
        try file()["sites"] as? [[String: Any]] ?? []
    }

    /// The problems of one site in `text`: its count, and a tag from its list on every call line.
    static func problems(_ site: [String: Any], _ text: String) throws -> [String] {
        let path = site["file"] as? String ?? "?"
        let pattern = site["pattern"] as? String ?? ""
        let lines = try SourceScan.sites(text, pattern)
        var out: [String] = []
        let count = (site["count"] as? NSNumber)?.intValue ?? -1
        if lines.count != count {
            let at = lines.map(String.init).joined(separator: ", ")
            out.append("\(path) \(pattern): \(count) call lines listed, \(lines.count) found at \(at)")
        }
        let tags = TravelFiles.strings(site["tags"])
        for l in lines {
            let tag = SourceScan.tagOf(text, l)
            if !tags.contains(tag ?? "\u{0}") {
                out.append("\(path):\(l) \(pattern): tag \(tag ?? "none"), wants // TC: one of \(tags)")
            }
        }
        return out
    }

    /// Sites whose step has shipped (A.3 checks 1 and 2). Empty in S0.
    func test_sitesTagged() throws {
        var bad: [String] = []
        for s in try sites() {
            let path = s["file"] as? String ?? ""
            guard path.hasPrefix("ios/"), try TravelSteps.shipped(s["step"] as? String ?? "") else { continue }
            bad += try Self.problems(s, TravelFiles.source(path))
        }
        XCTAssertEqual(bad, [], "start and vehicle-write sites (SPEC 3.7, A.3):\n" + bad.joined(separator: "\n"))
    }

    /// Every site is well formed: a known step, a pattern that compiles, tags, and a file that exists on this platform.
    func test_schema() throws {
        let pats = try XCTUnwrap(try file()["patterns"] as? [String: Any])
        let ios = Set(TravelFiles.strings(pats["ios"]))
        XCTAssertFalse(ios.isEmpty)
        XCTAssertFalse(TravelFiles.strings(pats["android"]).isEmpty)
        let tagRule = try NSRegularExpression(pattern: "^(D1|(effect|look|hand|edit|setVehicle) S[0-9][a-z]?)$")
        var seen: Set<String> = []
        for s in try sites() {
            let path = try XCTUnwrap(s["file"] as? String, "file of \(s)")
            let pattern = try XCTUnwrap(s["pattern"] as? String, "pattern of \(s)")
            XCTAssertNoThrow(try NSRegularExpression(pattern: pattern), pattern)
            let fresh = seen.insert(path + "\u{0}" + pattern).inserted
            XCTAssertTrue(fresh, "one entry per file and pattern: \(path) \(pattern)")
            XCTAssertTrue(try TravelSteps.known(s["step"] as? String ?? ""), "known step in \(s)")
            XCTAssertGreaterThanOrEqual((s["count"] as? NSNumber)?.intValue ?? -1, 0, "count in \(s)")
            let tags = TravelFiles.strings(s["tags"])
            let wellFormed = tags.allSatisfy { t in
                tagRule.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil
            }
            XCTAssertTrue(!tags.isEmpty && wellFormed, "tags in \(s)")
            if path.hasPrefix("ios/") {
                XCTAssertTrue(ios.contains(pattern), "ios pattern \(pattern) listed")
                XCTAssertTrue(TravelFiles.sourceExists(path), "\(path) exists")
            }
        }
    }

    /// Self-test: counts leave out definitions and comments; a tag counts on the line or the line above.
    func test_harness() throws {
        let src = """
        private func startOn(_ id: String) -> String? { nil }
        func a() {
            // TC: effect S2a
            startOn("x")
            startOn("y") // TC: effect S2a
            // startOn("commented out")
            startOn("z")
            s.vehicleTripId = "t"
            if s.vehicleTripId == nil { return }
        }
        """
        XCTAssertEqual(try SourceScan.sites(src, "startOn\\("), [4, 5, 7])
        XCTAssertEqual(SourceScan.tagOf(src, 4), "effect S2a")
        XCTAssertEqual(SourceScan.tagOf(src, 5), "effect S2a")
        XCTAssertNil(SourceScan.tagOf(src, 7))
        XCTAssertEqual(try SourceScan.sites(src, "vehicleTripId\\s*=(?!=)"), [8])
        XCTAssertEqual(try SourceScan.sites("@MainActor static func startOn(_ x: Int) {}\n  startOn(1)", "startOn\\("), [2])
        let site: [String: Any] = ["file": "x.swift", "pattern": "startOn\\(", "count": 3, "tags": ["effect S2a"], "step": "s2a"]
        let one = try Self.problems(site, src)
        XCTAssertEqual(one.count, 1)
        XCTAssertTrue(one.first?.contains(":7 ") ?? false, "\(one)")
        var wrongCount = site
        wrongCount["count"] = 2
        XCTAssertEqual(try Self.problems(wrongCount, src).count, 2)
    }
}
