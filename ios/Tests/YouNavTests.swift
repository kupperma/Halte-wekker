import XCTest

/// (0.51.0) The You tab's pages, against docs/you-nav-vectors.json (the vectors Android checks too).
final class YouNavTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "you-nav-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/you-nav-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    func test_constants() throws {
        XCTAssertEqual(v["maxDepth"] as? Int, YouNav.maxDepth)
        XCTAssertEqual(v["sections"] as? [[String]], YouNav.sections)
        let headers: [Any] = try XCTUnwrap(v["headers"] as? [Any])
        XCTAssertEqual(headers.map { $0 as? String }, YouNav.headers)
        XCTAssertEqual(v["ownPage"] as? [String: String], YouNav.ownPage)
        let rows: [String: [String]] = try XCTUnwrap(v["rows"] as? [String: [String]])
        XCTAssertEqual(Set(rows.keys), Set(YouNav.rows.keys))
        for (k, w) in rows {
            XCTAssertEqual(w, [YouNav.rows[k]?.title ?? "", YouNav.rows[k]?.sub ?? ""], k)
        }
    }

    func test_everyTopicAndRowIsOnTheTop() {
        let all: [String] = YouNav.sections.flatMap { $0 }
        XCTAssertEqual(all.count, Set(all).count)
        for t in SettingsTopic.allCases { XCTAssertTrue(all.contains(YouNav.topic(t.rawValue)), t.rawValue) }
        for k in YouNav.rows.keys { XCTAssertTrue(all.contains(k), k) }
        XCTAssertEqual(YouNav.headers.count, YouNav.sections.count)
    }

    func test_movedSettingsStillFound() {
        for (id, page) in YouNav.ownPage {
            let e: SettingsEntry? = SettingsIndex.all.first { $0.id == id }
            XCTAssertNotNil(e, id)
            XCTAssertEqual(YouNav.hit(id, topic: e?.topic.rawValue ?? ""), page)
        }
    }

    func test_hits() throws {
        let hits: [[String: Any]] = try XCTUnwrap(v["hits"] as? [[String: Any]])
        for h in hits {
            let id: String = h["id"] as? String ?? ""
            XCTAssertEqual(YouNav.hit(id, topic: h["topic"] as? String ?? ""), h["want"] as? String, id)
            XCTAssertEqual(YouNav.movedToYou(id), h["moved"] as? Bool, id)
        }
    }

    func test_cases() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 10)
        for c in cases {
            let n: String = c["name"] as? String ?? ""
            var s: [String] = c["start"] as? [String] ?? []
            var handled = true
            for a in c["do"] as? [[String: Any]] ?? [] {
                if let p = a["open"] as? String {
                    s = YouNav.open(p); handled = true
                } else if let p = a["push"] as? String {
                    s = YouNav.push(s, p); handled = true
                } else if a["back"] != nil {
                    let r = YouNav.back(s); s = r.pages; handled = r.handled
                } else {
                    XCTFail("unknown action \(a) in \(n)")
                }
            }
            XCTAssertEqual(s, c["want"] as? [String], n)
            XCTAssertEqual(handled, c["handled"] as? Bool, n)
            XCTAssertLessThanOrEqual(s.count, YouNav.maxDepth, n)
        }
    }
}
