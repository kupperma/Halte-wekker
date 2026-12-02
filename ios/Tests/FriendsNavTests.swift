import XCTest

/// (0.50.0) The Friends tab's pages and its one list, against docs/friends-nav-vectors.json (the vectors Android checks
/// too).
final class FriendsNavTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "friends-nav-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/friends-nav-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func state(_ o: Any?) -> FriendsNav.State {
        let d: [String: Any] = o as? [String: Any] ?? [:]
        return FriendsNav.State(pages: d["pages"] as? [String] ?? [], part: d["part"] as? String)
    }

    func test_constants() throws {
        XCTAssertEqual(v["maxDepth"] as? Int, FriendsNav.maxDepth)
        XCTAssertEqual(v["friendParts"] as? [String], FriendsNav.friendParts)
        XCTAssertEqual(v["groupParts"] as? [String], FriendsNav.groupParts)
    }

    func test_cases() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 20)
        for c in cases {
            let n: String = c["name"] as? String ?? ""
            var s: FriendsNav.State = state(c["start"])
            var handled = true
            for a in c["do"] as? [[String: Any]] ?? [] {
                let act: FriendsNav.Action
                if let p = a["push"] as? String { act = .push(p) }
                else if a["back"] != nil { act = .back }
                else if let p = a["part"] as? String { act = .part(p) }
                else if a["top"] != nil { act = .top }
                else if let k = a["gone"] as? String { act = .gone(k) }
                else if let p = a["path"] as? [String] { act = .path(p) }
                else { XCTFail("unknown action \(a) in \(n)"); continue }
                let r = FriendsNav.reduce(s, act)
                s = r.state
                handled = r.handled
            }
            XCTAssertEqual(s, state(c["want"]), n)
            XCTAssertEqual(handled, c["handled"] as? Bool, n)
            XCTAssertLessThanOrEqual(s.pages.count, FriendsNav.maxDepth, n)
        }
    }

    func test_list() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["list"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 5)
        for c in cases {
            let n: String = c["name"] as? String ?? ""
            let rows: [FriendsList.Row] = (c["rows"] as? [[String: Any]] ?? []).map { r in
                FriendsList.Row(key: r["key"] as? String ?? "", moving: (r["moving"] as? NSNumber)?.doubleValue,
                                campus: r["campus"] as? Bool ?? false, last: (r["last"] as? NSNumber)?.doubleValue)
            }
            let s = FriendsList.sections(rows)
            XCTAssertEqual(s.now, c["now"] as? [String], n)
            XCTAssertEqual(s.rest, c["rest"] as? [String], n)
        }
    }
}
