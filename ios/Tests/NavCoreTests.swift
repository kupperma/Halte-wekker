import XCTest

/// (0.46.0) The three tabs and back, against docs/nav-vectors.json (the vectors Android checks too).
final class NavCoreTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "nav-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/nav-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func state(_ o: [String: Any]) -> NavCore.State {
        var s = NavCore.State()
        s.tab = NavCore.Tab(rawValue: o["tab"] as? String ?? "") ?? .trips
        for t in NavCore.Tab.allCases { s.stacks[t] = o[t.rawValue] as? [String] ?? [] }
        s.sheet = o["sheet"] as? String
        return s
    }

    private func action(_ o: [String: Any]) -> NavCore.Action? {
        if let t = o["select"] as? String, let tab = NavCore.Tab(rawValue: t) { return .select(tab) }
        if let p = o["push"] as? String { return .push(p) }
        if let t = o["open"] as? String, let tab = NavCore.Tab(rawValue: t) { return .open(tab, o["page"] as? String) }
        if let k = o["sheet"] as? String { return .sheet(k) }
        if o["close"] != nil { return .close }
        if o["back"] != nil { return .back }
        return nil
    }

    func test_vectors() throws {
        XCTAssertEqual(v["maxDepth"] as? Int, NavCore.maxDepth)
        let cases: [[String: Any]] = try XCTUnwrap(v["cases"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(cases.count, 20)
        for c in cases {
            let name: String = c["name"] as? String ?? ""
            var s = state(c["start"] as? [String: Any] ?? [:])
            var handled = true
            for a in c["do"] as? [[String: Any]] ?? [] {
                let act = try XCTUnwrap(action(a), name)
                let r = NavCore.reduce(s, act)
                s = r.state
                handled = r.handled
            }
            let want = state(c["want"] as? [String: Any] ?? [:])
            XCTAssertEqual(s.tab, want.tab, name)
            XCTAssertEqual(s.sheet, want.sheet, name)
            for t in NavCore.Tab.allCases { XCTAssertEqual(s.stack(t), want.stack(t), "\(name) \(t.rawValue)") }
            XCTAssertEqual(handled, c["handled"] as? Bool, name)
        }
    }

    /// Back never leaves more than two pages to go through, from any tab.
    func test_backAlwaysEnds() {
        var s = NavCore.State()
        s.tab = .you
        for p in ["a", "b", "c", "d"] { s = NavCore.reduce(s, .push(p)).state }
        XCTAssertEqual(s.pages.count, NavCore.maxDepth)
        var steps = 0
        while NavCore.reduce(s, .back).handled { s = NavCore.reduce(s, .back).state; steps += 1; if steps > 10 { break } }
        XCTAssertEqual(steps, 3)
        XCTAssertEqual(s.tab, .trips)
    }
}
