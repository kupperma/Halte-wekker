import XCTest

/// Appendix A.2: once a step moves a screen's values to the frame, the listed screen files (or builder bodies inside
/// TripManager.swift) no longer read the legacy fields. A read is a bare or `self.` use of the name, so
/// `frame.ride.nextStop` passes and `nextStop` fails. One `test_<step>()` per step; each step adds its rows (SPEC 2.6).
final class LegacyReaderTests: XCTestCase {
    /// One row: a file (from the checkout's root), optionally one function body in it (its declaration text), and the
    /// names that may not be read there.
    struct Rule {
        var file: String
        var body: String?
        var forbidden: [String]
    }

    /// The findings of `rules` against `read` (a path → its text), one line per finding.
    static func findings(_ rules: [Rule], read: (String) throws -> String) throws -> [String] {
        var out: [String] = []
        for r in rules {
            let text = try read(r.file)
            var scope = text
            if let decl = r.body {
                guard let b = SourceScan.body(of: decl, in: text) else {
                    out.append("\(r.file): no body for \(decl)")
                    continue
                }
                scope = b
            }
            for name in r.forbidden {
                let lines = try SourceScan.reads(name, in: scope)
                if !lines.isEmpty {
                    let at = r.body.map { " in " + $0 } ?? ""
                    out.append("\(r.file)\(at): reads \(name) (lines \(lines) of the scope)")
                }
            }
        }
        return out
    }

    /// The rows checked on this branch: those of every shipped step. S0 lists none.
    static let rows: [String: [Rule]] = [:]

    func test_s0() throws {
        let rules: [Rule] = TravelSteps.shipped.flatMap { Self.rows[$0] ?? [] }
        let found = try Self.findings(rules, read: TravelFiles.source)
        XCTAssertEqual(found, [])
    }

    func test_selfTest() throws {
        let src = """
        struct Screen {
            var a: Int { frame.ride.nextStop }
            func state() -> Int {
                // nextStop in a comment is not a read
                let x = "}"
                return self.shownArrival + x.count
            }
            func other() -> Int { nextStop }
        }
        """
        let read: (String) throws -> String = { _ in src }
        let inBody = [Rule(file: "S.swift", body: "func state(", forbidden: ["shownArrival", "nextStop"])]
        XCTAssertEqual(try Self.findings(inBody, read: read), ["S.swift in func state(: reads shownArrival (lines [4] of the scope)"])
        let whole = [Rule(file: "S.swift", body: nil, forbidden: ["nextStop", "leg?.mode"])]
        XCTAssertEqual(try Self.findings(whole, read: read), ["S.swift: reads nextStop (lines [8] of the scope)"])
        let missing = [Rule(file: "S.swift", body: "func gone(", forbidden: ["x"])]
        XCTAssertEqual(try Self.findings(missing, read: read), ["S.swift: no body for func gone("])
        XCTAssertEqual(try SourceScan.reads("leg?.mode", in: "let k = leg?.mode == .train"), [1])
        XCTAssertEqual(try SourceScan.reads("legTo", in: "let k = t.legTo\nlet j = legToo"), [])
        XCTAssertEqual(SourceScan.body(of: "func f(", in: "a\n  func f() { if x { y } }\nb"), "  func f() { if x { y } }")
    }
}
