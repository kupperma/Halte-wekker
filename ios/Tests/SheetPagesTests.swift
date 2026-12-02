import XCTest

/// (0.49.0) The pages inside one sheet, against docs/sheet-pages-vectors.json (the vectors Android checks too).
final class SheetPagesTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "sheet-pages-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/sheet-pages-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    func test_constants() throws {
        XCTAssertEqual(v["maxDepth"] as? Int, SheetPages.maxDepth)
        XCTAssertEqual(v["parents"] as? [String: String], SheetPages.parents)
    }

    func test_cases() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 10)
        for c in cases {
            let n: String = c["name"] as? String ?? ""
            var s: [String] = c["start"] as? [String] ?? []
            var handled = true
            for a in c["do"] as? [[String: Any]] ?? [] {
                if let p = a["push"] as? String {
                    s = SheetPages.push(s, p); handled = true
                } else if a["back"] != nil {
                    let r = SheetPages.back(s); s = r.pages; handled = r.handled
                } else if let p = a["drop"] as? String {
                    s = SheetPages.drop(s, p); handled = true
                } else {
                    XCTFail("unknown action \(a) in \(n)")
                }
            }
            XCTAssertEqual(s, c["want"] as? [String], n)
            XCTAssertEqual(SheetPages.screens(s), c["screens"] as? [String], n)
            XCTAssertEqual(handled, c["handled"] as? Bool, n)
            XCTAssertLessThanOrEqual(s.count, SheetPages.maxDepth, n)
        }
    }
}
