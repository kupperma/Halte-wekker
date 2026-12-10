import XCTest

/// SPEC 2.6, A.2: once a step moves a screen's fields to the frame, the listed files and builder bodies no longer read
/// the legacy fields. The lists are shared with Android in docs/travel/legacy-readers.json (rule in its `about`). Each
/// step adds `func test_<step>() throws { try checkStep("<step>") }` with its entries; S0 has none, only the self-test.
final class LegacyReaderTests: XCTestCase {
    private func checks() throws -> [[String: Any]] {
        try TravelFiles.object("legacy-readers.json")["checks"] as? [[String: Any]] ?? []
    }

    /// The ios entries of `step`, each read and checked; a shipped step needs at least one.
    func checkStep(_ step: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let mine = try checks().filter { $0["step"] as? String == step && $0["platform"] as? String == "ios" }
        if try TravelSteps.shipped(step) {
            XCTAssertFalse(mine.isEmpty, "\(step) has no ios entry in legacy-readers.json", file: file, line: line)
        }
        var bad: [String] = []
        for c in mine { bad += try Self.violations(c) }
        XCTAssertEqual(bad, [], "legacy reads left in \(step) (SPEC A.2):\n" + bad.joined(separator: "\n"),
                       file: file, line: line)
    }

    /// The forbidden reads of one entry in its file, "<path> (<within>) line N: <line>".
    static func violations(_ c: [String: Any]) throws -> [String] {
        let path = try XCTUnwrap(c["file"] as? String, "file of \(c)")
        XCTAssertTrue(TravelFiles.sourceExists(path), "\(path) exists")
        return try violations(c, TravelFiles.source(path))
    }

    static func violations(_ c: [String: Any], _ text: String) throws -> [String] {
        let path = c["file"] as? String ?? "?"
        let within = c["within"] as? String
        var scope = text
        if let w = within {
            guard let r = try SourceScan.bodyRange(text, w) else { return ["\(path): no body for \(w)"] }
            scope = SourceScan.slice(text, r)
        }
        var roots = TravelFiles.strings(c["roots"])
        if roots.isEmpty { roots = ["frame"] }
        let place = path + (within.map { " (\($0))" } ?? "")
        return try SourceScan.reads(scope, TravelFiles.strings(c["forbidden"]), roots: roots).map { place + " " + $0 }
    }

    /// Every entry is well formed, and every step with ios entries has its test method here.
    func test_schema() throws {
        let own = SourceScan.code(try TravelFiles.source("ios/Tests/LegacyReaderTests.swift"))
        for c in try checks() {
            let step = try XCTUnwrap(c["step"] as? String, "step of \(c)")
            XCTAssertTrue(try TravelSteps.known(step), "known step \(step)")
            let platform = c["platform"] as? String ?? ""
            XCTAssertTrue(["ios", "android"].contains(platform), "platform of \(c)")
            XCTAssertFalse(TravelFiles.strings(c["forbidden"]).isEmpty, "forbidden names in \(c)")
            XCTAssertNotNil(c["file"] as? String, "file of \(c)")
            if let w = c["within"] as? String { XCTAssertNoThrow(try NSRegularExpression(pattern: w), w) }
            if platform == "ios" {
                let method = "func\\s+test_" + NSRegularExpression.escapedPattern(for: step) + "\\s*\\("
                XCTAssertNotNil(try SourceScan.finds(method, own), "LegacyReaderTests.test_\(step)() exists")
            }
        }
    }

    /// Self-test of the read rule (legacy-readers.json `about`) and of the body extraction.
    func test_harness() throws {
        let src = """
        func title(frame: Frame, s: RideState) -> String {
            let a = frame.ride.nextStop            // passes: rooted at frame
            let b = frame.ride?.arrival!.at        // passes
            // nextStop in a comment passes
            let c = "nextStop in a string passes"
            return nextStop + s.shownArrival + self.nextStop + trip.legTo + list[0].nextStop + $0.nextStop
        }
        func other() { let x = shownArrival }
        """
        func lineNumbers(_ hits: [String]) -> [Int] {
            hits.compactMap { h in
                h.components(separatedBy: "line ").dropFirst().first?.components(separatedBy: ":").first.flatMap { Int($0) }
            }
        }
        let hits = try SourceScan.reads(src, ["nextStop", "shownArrival", "legTo"])
        XCTAssertEqual(lineNumbers(hits), [6, 8])
        let body = try XCTUnwrap(try SourceScan.body(src, "func title\\b"))
        XCTAssertTrue(body.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("}"))
        XCTAssertFalse(body.contains("func other"))
        XCTAssertEqual(lineNumbers(try SourceScan.reads(body, ["legTo"])), [6])
        XCTAssertEqual(SourceScan.root("x = frame.ride?.to!.name", "x = frame.ride?.to!.".count), "frame")
        XCTAssertEqual(SourceScan.root("self.nextStop", 5), "self")
        XCTAssertNil(SourceScan.root("nextStop", 0))
        XCTAssertEqual(SourceScan.root("rows[0].nextStop", 8), "?")
        XCTAssertEqual(SourceScan.root("$0.nextStop", 3), "$0")

        // With `within` only that body counts; other roots can be allowed; a body that is not there fails.
        let entry: [String: Any] = ["file": "ios/App/X.swift", "within": "func title\\b", "forbidden": ["shownArrival"]]
        XCTAssertEqual(try Self.violations(entry, src), ["ios/App/X.swift (func title\\b) line 6: "
            + "return nextStop + s.shownArrival + self.nextStop + trip.legTo + list[0].nextStop + $0.nextStop"])
        let rooted: [String: Any] = ["file": "x", "within": "func title\\b", "forbidden": ["nextStop"], "roots": ["frame", "self"]]
        XCTAssertEqual(lineNumbers(try Self.violations(rooted, src)), [6])
        let missing: [String: Any] = ["file": "x", "within": "func nowhere\\b", "forbidden": ["nextStop"]]
        XCTAssertEqual(try Self.violations(missing, src), ["x: no body for func nowhere\\b"])
    }
}
