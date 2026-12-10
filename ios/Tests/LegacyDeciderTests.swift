import XCTest

/// Appendix A.3: every place that sets the vehicle or starts a ride is listed in docs/travel/decider-allow.json with
/// its tag (SPEC 3.7), so a start path can't decide on its own again. Per file the call sites of each pattern
/// (definitions left out) must number as listed, and each carries `// TC: <tag>` on its line or the line above.
/// A file that calls a listed pattern but isn't listed fails too. S0 ships the harness; S1c, S2a and S2b fill the list.
final class LegacyDeciderTests: XCTestCase {
    struct Site: Equatable {
        var file: String
        var pattern: String
        var count: Int
        var tag: String
    }

    /// The iOS part of decider-allow.json: the patterns and the sites in ios/.
    static func allowList() throws -> (patterns: [String], sites: [Site]) {
        let o = try TravelFiles.object("decider-allow.json")
        let byPlatform = o["patterns"] as? [String: Any] ?? [:]
        let patterns = byPlatform["ios"] as? [String] ?? []
        var sites: [Site] = []
        for s in o["sites"] as? [[String: Any]] ?? [] {
            let file = s["file"] as? String ?? ""
            guard file.hasPrefix("ios/") else { continue }
            let count = (s["count"] as? NSNumber)?.intValue ?? -1
            sites.append(Site(file: file, pattern: s["pattern"] as? String ?? "", count: count, tag: s["tag"] as? String ?? ""))
        }
        return (patterns, sites)
    }

    /// The lines (1-based) that call `pattern`: matching lines that aren't its definition (`func name(`) or a comment.
    static func callSites(_ pattern: String, in text: String) throws -> [Int] {
        let all = try SourceScan.lines(matching: pattern, in: text)
        let defs = Set(try SourceScan.lines(matching: "\\bfunc\\s+(" + pattern + ")", in: text))
        return all.filter { !defs.contains($0) }
    }

    /// What's wrong with one listed site in its file's text.
    static func check(_ site: Site, text: String) throws -> [String] {
        let lines = text.components(separatedBy: "\n")
        let calls = try callSites(site.pattern, in: text)
        var out: [String] = []
        if calls.count != site.count {
            out.append("\(site.file): \(site.pattern) called \(calls.count) times, listed \(site.count)")
        }
        let mark = "// TC: " + site.tag
        for n in calls {
            let here = lines[n - 1].contains(mark)
            let above = n >= 2 && lines[n - 2].contains(mark)
            if !here && !above { out.append("\(site.file):\(n): \(site.pattern) without `\(mark)`") }
        }
        return out
    }

    /// Files (path → text) that call a pattern without a site for that file and pattern.
    static func unlisted(_ patterns: [String], _ sites: [Site], files: [(String, String)]) throws -> [String] {
        var out: [String] = []
        for p in patterns {
            for (path, text) in files {
                let n = try callSites(p, in: text).count
                if n > 0 && !sites.contains(where: { $0.file == path && $0.pattern == p }) {
                    out.append("\(path): \(p) called \(n) times, not in decider-allow.json")
                }
            }
        }
        return out
    }

    func test_sites() throws {
        let allow = try Self.allowList()
        for site in allow.sites {
            XCTAssertTrue(TravelFiles.sourceExists(site.file), site.file)
            guard TravelFiles.sourceExists(site.file) else { continue }
            XCTAssertEqual(try Self.check(site, text: TravelFiles.source(site.file)), [])
        }
    }

    func test_patternsListed() throws {
        let allow = try Self.allowList()
        guard !allow.patterns.isEmpty else { return }
        var files: [(String, String)] = []
        for dir in ["ios/App", "ios/Shared", "ios/Widget"] {
            for f in TravelFiles.files(under: dir, ext: "swift") {
                let text = try TravelFiles.source(f)
                files.append((f, text))
            }
        }
        XCTAssertGreaterThan(files.count, 100, "the app sources weren't found")
        XCTAssertEqual(try Self.unlisted(allow.patterns, allow.sites, files: files), [])
    }

    func test_selfTest() throws {
        let src = """
        func startOn(_ v: Int) {}
        func a() {
            // TC: effect S2a
            startOn(1)
            startOn(2) // TC: effect S2a
            let k = 0
            startOn(3)
            // startOn(4) in a comment is no call
        }
        """
        let site = Site(file: "ios/App/Go.swift", pattern: "startOn\\(", count: 3, tag: "effect S2a")
        XCTAssertEqual(try Self.callSites("startOn\\(", in: src), [4, 5, 7])
        XCTAssertEqual(try Self.check(site, text: src), ["ios/App/Go.swift:7: startOn\\( without `// TC: effect S2a`"])
        var two = site
        two.count = 2
        XCTAssertEqual(try Self.check(two, text: src).first, "ios/App/Go.swift: startOn\\( called 3 times, listed 2")
        let files = [("ios/App/Go.swift", src), ("ios/App/Home.swift", "x.startOn(9)")]
        XCTAssertEqual(try Self.unlisted(["startOn\\("], [site], files: files),
                       ["ios/App/Home.swift: startOn\\( called 1 times, not in decider-allow.json"])
    }
}
