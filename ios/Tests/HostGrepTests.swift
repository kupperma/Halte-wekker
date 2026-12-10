import XCTest

/// Appendix A.5: source checks for fixes in host code the core can't see. docs/travel/host-greps.json holds one entry
/// per check: `{method, file, within, mustContain, mustNotContain}`; the entries for ios/ files run here, each in its
/// own `test_<method>()` (the name tc-claims.json gives as a host test). `within` limits the check to one function body.
/// S0 ships the harness with no entries; the steps that claim a host-grep id add the entry and its method.
final class HostGrepTests: XCTestCase {
    struct Entry: Equatable {
        var method: String
        var file: String
        var within: String?
        var mustContain: [String]
        var mustNotContain: [String]
    }

    static func entries() throws -> [Entry] {
        let raw = try TravelFiles.json("host-greps.json")
        var list: [[String: Any]] = raw as? [[String: Any]] ?? []
        if let o = raw as? [String: Any] {
            list = (o["greps"] ?? o["entries"]) as? [[String: Any]] ?? []
        }
        return list.map { e in
            Entry(method: e["method"] as? String ?? "", file: e["file"] as? String ?? "", within: e["within"] as? String,
                  mustContain: e["mustContain"] as? [String] ?? [], mustNotContain: e["mustNotContain"] as? [String] ?? [])
        }
    }

    /// What's wrong with `e` against `text`.
    static func findings(_ e: Entry, text: String) throws -> [String] {
        var scope = text
        if let w = e.within {
            guard let b = SourceScan.body(of: w, in: text) else { return ["\(e.file): no body for \(w)"] }
            scope = b
        }
        var out: [String] = []
        for p in e.mustContain {
            let found: Bool = try SourceScan.matches(p, scope)
            if !found { out.append("\(e.file): misses \(p)") }
        }
        for p in e.mustNotContain {
            let found: Bool = try SourceScan.matches(p, scope)
            if found { out.append("\(e.file): has \(p)") }
        }
        return out
    }

    /// Runs the iOS entry named `method`.
    static func checkEntry(_ method: String) throws -> [String] {
        let all = try entries().filter { $0.method == method && $0.file.hasPrefix("ios/") }
        guard !all.isEmpty else { return ["no iOS entry \(method) in host-greps.json"] }
        var out: [String] = []
        for e in all {
            let text = try TravelFiles.source(e.file)
            out += try findings(e, text: text)
        }
        return out
    }

    /// Every iOS entry has its test method here, and every method name is unique per platform.
    func test_everyEntryHasItsMethod() throws {
        let mine = try TravelFiles.source("ios/Tests/HostGrepTests.swift")
        let ios = try Self.entries().filter { $0.file.hasPrefix("ios/") }
        for e in ios {
            XCTAssertTrue(mine.contains("func test_\(e.method)()"), "HostGrepTests has no test_\(e.method)()")
        }
        for e in try Self.entries() {
            XCTAssertTrue(e.file.hasPrefix("ios/") || e.file.hasPrefix("android/"), "host-greps.json: \(e.file)")
            XCTAssertFalse(e.method.isEmpty, "host-greps.json: an entry without a method")
        }
    }

    func test_selfTest() throws {
        let src = """
        func mapReason() -> String {
            LiveReason.startsHere(x)
        }
        func other() { Fmt.time(t) }
        """
        let ok = Entry(method: "m", file: "ios/App/Go.swift", within: "func mapReason(", mustContain: ["LiveReason\\.startsHere"],
                       mustNotContain: ["Fmt\\."])
        XCTAssertEqual(try Self.findings(ok, text: src), [])
        var whole = ok
        whole.within = nil
        XCTAssertEqual(try Self.findings(whole, text: src), ["ios/App/Go.swift: has Fmt\\."])
        var gone = ok
        gone.within = "func nothing("
        XCTAssertEqual(try Self.findings(gone, text: src), ["ios/App/Go.swift: no body for func nothing("])
        var miss = ok
        miss.mustContain = ["TripDock\\.leaveWords"]
        XCTAssertEqual(try Self.findings(miss, text: src), ["ios/App/Go.swift: misses TripDock\\.leaveWords"])
    }
}
