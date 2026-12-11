import XCTest

/// SPEC 3.7, A.3: every place that starts a ride or sets the vehicle is listed in docs/travel/decider-allow.json (rule
/// in its `about`): from S0 no app file has a call of a listed pattern without an entry (`test_noUnlistedSites`), and
/// from its step on each entry carries `// TC: <tag>` and its count of call lines is pinned (`test_sitesTagged`). S1c
/// adds `test_vehicleWritesOnlyInSetVehicle`, S2a `test_startsOnlyFromEffects`. Android's twin is LegacyDeciderTest.kt.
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

    /// A.3 point 1 on every app file: each (file, pattern) pair with call lines (as `SourceScan.sites` counts them) but
    /// no `sites` entry, and each entry whose count differs, "<file> <pattern>: …"; `files` maps a path from the root to
    /// its text.
    static func unlisted(patterns: [String], sites: [[String: Any]], files: [String: String]) throws -> [String] {
        var listed: [String: Int] = [:]
        for s in sites {
            let key = (s["file"] as? String ?? "") + "\u{0}" + (s["pattern"] as? String ?? "")
            listed[key] = (s["count"] as? NSNumber)?.intValue ?? -1
        }
        var out: [String] = []
        for path in files.keys.sorted() {
            let text = files[path] ?? ""
            for p in patterns {
                var lines: [Int] = []
                if try SourceScan.finds(p, text) != nil { lines = try SourceScan.sites(text, p) }
                let at = lines.map(String.init).joined(separator: ", ")
                if let n = listed[path + "\u{0}" + p] {
                    if n != lines.count { out.append("\(path) \(p): \(n) call lines listed, \(lines.count) found at \(at)") }
                } else if !lines.isEmpty {
                    out.append("\(path) \(p): lines \(at), not listed")
                }
            }
        }
        return out
    }

    /// A.3 point 1 from S0, whatever the step: no app file has a start or vehicle-write call of a listed pattern without
    /// a `sites` entry, and every entry's count of call lines holds, so a new decider (a by-hand start in a new view, a
    /// second next-leg start in TripManager) cannot skip the start gate unseen. Tags are checked from each site's step
    /// (`test_sitesTagged`). Every app source counts: ios/App outside TravelCore, ios/Shared, ios/Widget.
    func test_noUnlistedSites() throws {
        let pats = TravelFiles.strings((try file()["patterns"] as? [String: Any])?["ios"])
        XCTAssertFalse(pats.isEmpty)
        var files: [String: String] = [:]
        for dir in ["ios/App", "ios/Shared", "ios/Widget"] {
            for f in TravelFiles.files(under: dir, ext: "swift") where !f.hasPrefix("ios/App/TravelCore/") {
                files[f] = try TravelFiles.source(f)
            }
        }
        XCTAssertNotNil(files["ios/App/TripManager.swift"], "the app sources are read")
        let bad = try Self.unlisted(patterns: pats, sites: try sites(), files: files)
        XCTAssertEqual(bad, [], "start or vehicle-write calls not as decider-allow.json lists them (SPEC 3.7, A.3):\n"
            + bad.joined(separator: "\n"))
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

        // A by-hand start in a file with no entry for its pattern is found; a definition and a comment do not count; a
        // listed pair passes with its count and fails with another.
        let files = ["ios/App/NewRow.swift": "func startByHand(_ t: Trip) {}\nButton { trip.startByHand(t) }\n// startByHand(x)",
                     "ios/App/Go.swift": "startOn(a)\nstartOn(b)"]
        let listed: [[String: Any]] = [["file": "ios/App/Go.swift", "pattern": "startOn\\(", "count": 2]]
        XCTAssertEqual(try Self.unlisted(patterns: ["startOn\\(", "startByHand\\("], sites: listed, files: files),
                       ["ios/App/NewRow.swift startByHand\\(: lines 2, not listed"])
        let three: [[String: Any]] = [["file": "ios/App/Go.swift", "pattern": "startOn\\(", "count": 3]]
        XCTAssertEqual(try Self.unlisted(patterns: ["startOn\\("], sites: three, files: files),
                       ["ios/App/Go.swift startOn\\(: 3 call lines listed, 2 found at 1, 2"])
        XCTAssertEqual(try Self.unlisted(patterns: ["startOn\\("], sites: [], files: files), ["ios/App/Go.swift startOn\\(: lines 1, 2, not listed"])
    }

    // MARK: S2a, A.3 point 4

    /// The effect runners `TravelHost.effectRunners` names, by file, read from its source (`"<file>": ["<func>", …]`).
    static func runners(_ host: String) throws -> [String: [String]] {
        let code = SourceScan.code(host, keepStrings: true)
        guard let decl = try SourceScan.finds("effectRunners[^=]*=[^\\n]*", code) else { return [:] }
        let entry = try NSRegularExpression(pattern: "\"([^\"]+)\"\\s*:\\s*\\[([^\\]]*)\\]")
        let name = try NSRegularExpression(pattern: "\"(\\w+)\"")
        var out: [String: [String]] = [:]
        for m in entry.matches(in: decl, range: NSRange(decl.startIndex..., in: decl)) {
            guard let f = Range(m.range(at: 1), in: decl), let l = Range(m.range(at: 2), in: decl) else { continue }
            let list = String(decl[l])
            out[String(decl[f])] = name.matches(in: list, range: NSRange(list.startIndex..., in: list)).compactMap { n in
                Range(n.range(at: 1), in: list).map { String(list[$0]) }
            }
        }
        return out
    }

    /// The 1-based line of character `offset` of `text`.
    static func lineOf(_ text: String, _ offset: Int) -> Int {
        Array(text).prefix(offset).filter(\.isNewline).count + 1
    }

    /// The call lines of `pattern` tagged `// TC: effect …` that lie outside the bodies of `runners` ("<path>:<line> …").
    static func outsideRunners(_ text: String, path: String, pattern: String, runners: [String]) throws -> [String] {
        var bodies: [ClosedRange<Int>] = []
        for r in runners {
            guard let b = try SourceScan.bodyRange(text, "func \(r)\\(") else { continue }
            bodies.append(lineOf(text, b.lowerBound)...lineOf(text, b.upperBound))
        }
        var out: [String] = []
        for l in try SourceScan.sites(text, pattern) {
            guard let tag = SourceScan.tagOf(text, l), tag.hasPrefix("effect ") else { continue }
            if !bodies.contains(where: { $0.contains(l) }) {
                out.append("\(path):\(l) \(pattern): tagged \(tag) outside the effect runners \(runners)")
            }
        }
        return out
    }

    /// A runner's own rules: a function `<runner>(_ x: [TC.Effect] …)`, called at least once, and every call hands it
    /// what `TravelHost.shared.send(` returned, on the call's line.
    static func runnerProblems(_ text: String, path: String, runner: String) throws -> [String] {
        let code = SourceScan.code(text)
        var out: [String] = []
        if try SourceScan.finds("func \(runner)\\(\\s*_\\s+\\w+\\s*:\\s*\\[TC\\.Effect\\]", code) == nil {
            out.append("\(path): no func \(runner)(_ fx: [TC.Effect] …)")
        }
        let lines = SourceScan.lines(code)
        let calls = try SourceScan.sites(code, "\\b\(runner)\\(")
        if calls.isEmpty { out.append("\(path): \(runner) is never called") }
        for l in calls where !lines[l - 1].contains(runner + "(TravelHost.shared.send(") {
            out.append("\(path):\(l) \(runner) called with something else than TravelHost.shared.send(…)")
        }
        return out
    }

    /// S2a (SPEC 3.7, A.3 point 4; logs-4, logs-10): a start site tagged `// TC: effect …` lies inside one of the effect
    /// runners `TravelHost.effectRunners` names for its file, and each runner takes `[TC.Effect]` and is called only
    /// with what `TravelHost.shared.send(` returned. The S2a sites (Go's `startOn`) carry that tag on every call line
    /// whatever step the claims have shipped: Go board, stand, confirm and a "Which one?" pick start only on the gate's
    /// `startRide`.
    func test_startsOnlyFromEffects() throws {
        let runners = try Self.runners(TravelFiles.source("ios/App/TravelHost.swift"))
        XCTAssertFalse(runners.isEmpty, "TravelHost.effectRunners lists the effect runners")
        var bad: [String] = []
        var tagged = 0
        for s in try sites() {
            let path = s["file"] as? String ?? ""
            let pattern = s["pattern"] as? String ?? ""
            guard path.hasPrefix("ios/"), TravelFiles.strings(s["tags"]).contains(where: { $0.hasPrefix("effect ") }) else { continue }
            let text = try TravelFiles.source(path)
            for l in try SourceScan.sites(text, pattern) {
                if SourceScan.tagOf(text, l)?.hasPrefix("effect ") == true {
                    tagged += 1
                } else if s["step"] as? String == "s2a" {
                    bad.append("\(path):\(l) \(pattern): not tagged // TC: effect S2a")
                }
            }
            bad += try Self.outsideRunners(text, path: path, pattern: pattern, runners: runners[path] ?? [])
        }
        for path in runners.keys.sorted() {
            let text = try TravelFiles.source(path)
            for r in runners[path] ?? [] { bad += try Self.runnerProblems(text, path: path, runner: r) }
        }
        XCTAssertGreaterThan(tagged, 0, "effect-tagged start sites")
        XCTAssertEqual(bad, [], "starts outside the core's effects (SPEC 3.7, A.3 point 4):\n" + bad.joined(separator: "\n"))
    }

    /// Self-test of the effect-runner checks: a tagged call inside a runner passes, one outside fails; a runner called
    /// with its own list fails.
    func test_effectHarness() throws {
        let host = """
        static let effectRunners: [String: [String]] = ["ios/App/Go.swift": ["runGate", "runPicked"]]
        """
        XCTAssertEqual(try Self.runners(host), ["ios/App/Go.swift": ["runGate", "runPicked"]])
        let src = """
        func look() async {
            if await runGate(TravelHost.shared.send(.look(l)), ctx) { return }
        }
        private func runGate(_ fx: [TC.Effect], _ c: Int) async -> Bool {
            for e in fx {
                let why = await startOn(v) // TC: effect S2a
            }
            return true
        }
        func other() async {
            // TC: effect S2a
            _ = await startOn(w)
            _ = await runGate(mine, ctx)
        }
        """
        let out = try Self.outsideRunners(src, path: "x.swift", pattern: "startOn\\(", runners: ["runGate"])
        XCTAssertEqual(out.count, 1, "\(out)")
        XCTAssertTrue(out.first?.hasPrefix("x.swift:12 ") ?? false, "\(out)")
        let calls = try Self.runnerProblems(src, path: "x.swift", runner: "runGate")
        XCTAssertEqual(calls.count, 1, "\(calls)")
        XCTAssertTrue(calls.first?.hasPrefix("x.swift:13 ") ?? false, "\(calls)")
        XCTAssertEqual(try Self.runnerProblems(src, path: "x.swift", runner: "runPicked").count, 2)
    }
}
