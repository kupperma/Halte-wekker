import XCTest

/// (0.54.10, Android 0.21.12 `UpdateCheckTest`) the update banner's rules against docs/update-check-vectors.json.
final class UpdateCheckTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "update-check-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/update-check-vectors.json")
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: try Data(contentsOf: url)) as? [String: Any])
    }

    private func num(_ c: [String: Any], _ k: String) -> Double? { (c[k] as? NSNumber)?.doubleValue }
    private func cases(_ k: String) throws -> [[String: Any]] { try XCTUnwrap(v[k] as? [[String: Any]], k) }

    func test_constants() {
        XCTAssertEqual(num(v, "everySeconds"), UpdateCheck.every)
        XCTAssertEqual(num(v, "retrySeconds"), UpdateCheck.retry)
    }

    func test_compare() throws {
        for c in try cases("compare") {
            let a: String = c["a"] as? String ?? ""
            let b: String = c["b"] as? String ?? ""
            XCTAssertEqual(UpdateCheck.compare(a, b), c["want"] as? Int, "\(a) vs \(b)")
        }
    }

    func test_parse() throws {
        for c in try cases("parse") {
            let s: String = c["s"] as? String ?? ""
            XCTAssertEqual(UpdateCheck.parse(s), c["want"] as? [Int], s)
        }
    }

    func test_android() throws {
        for c in try cases("android") {
            let list: [[String: Any]] = c["releases"] as? [[String: Any]] ?? []
            let rs: [UpdateCheck.Release] = list.map {
                UpdateCheck.Release(tag: $0["tag"] as? String ?? "", title: $0["title"] as? String ?? "", draft: $0["draft"] as? Bool ?? false)
            }
            XCTAssertEqual(UpdateCheck.androidLatest(rs), c["want"] as? String, c["name"] as? String ?? "")
        }
    }

    func test_releasesJSON() throws {
        let json = Data(#"[{"tag_name":"android-v0.21.11","name":"Android app 0.21.11","draft":false},{"tag_name":"ios-v0.54.9","name":"iPhone app 0.54.9"}]"#.utf8)
        let rs = try XCTUnwrap(UpdateCheck.releases(json: json))
        XCTAssertEqual(UpdateCheck.androidLatest(rs), "0.21.11")
        XCTAssertNil(UpdateCheck.releases(json: Data("{}".utf8)))
    }

    func test_ios() throws {
        for c in try cases("ios") {
            let source: [String: Any] = c["source"] as? [String: Any] ?? [:]
            XCTAssertEqual(UpdateCheck.iosLatest(source: source), c["want"] as? String, c["name"] as? String ?? "")
        }
    }

    func test_shouldCheck() throws {
        for c in try cases("shouldCheck") {
            let got: Bool = UpdateCheck.shouldCheck(now: num(c, "now") ?? 0, lastOk: num(c, "lastOk"), lastTry: num(c, "lastTry"),
                                                    busy: c["busy"] as? Bool ?? false)
            XCTAssertEqual(got, c["want"] as? Bool, c["name"] as? String ?? "")
        }
    }

    func test_banner() throws {
        for c in try cases("banner") {
            let got: String? = UpdateCheck.banner(current: c["current"] as? String ?? "", latest: c["latest"] as? String,
                                                  dismissed: c["dismissed"] as? String)
            XCTAssertEqual(got, c["want"] as? String, c["name"] as? String ?? "")
        }
    }

    /// (0.54.21) the banner said 0.54.18 while 0.54.20 was out: the newest known is kept, the ETag only with its version.
    func test_keep() throws {
        for c in try cases("keep") {
            XCTAssertEqual(UpdateCheck.keep(known: c["known"] as? String, got: c["got"] as? String), c["want"] as? String, c["name"] as? String ?? "")
        }
    }

    func test_sendETag() throws {
        for c in try cases("sendETag") {
            XCTAssertEqual(UpdateCheck.sendETag(etag: c["etag"] as? String, latest: c["latest"] as? String), c["want"] as? String,
                           c["name"] as? String ?? "")
        }
    }

    func test_aboutLine() throws {
        for c in try cases("aboutLine") {
            let got: String = UpdateCheck.aboutLine(current: c["current"] as? String ?? "", latest: c["latest"] as? String)
            XCTAssertEqual(got, c["want"] as? String)
        }
    }
}
