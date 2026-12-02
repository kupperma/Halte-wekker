import XCTest

/// (0.52.1) NS's messages on a train (`TrainNotice`) against docs/train-notice-vectors.json (Android checks the same):
/// the field report of 2 December, the 09:13 IC from Eindhoven ending at Tilburg on a ride to Breda.
final class TrainNoticeTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "train-notice-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/train-notice-vectors.json")
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: try Data(contentsOf: url)) as? [String: Any])
    }

    private func list(_ k: String) -> [[String: Any]] { (v[k] as? [[String: Any]]) ?? [] }
    private func s(_ c: [String: Any], _ k: String) -> String? { c[k] as? String }

    func test_endsAt() {
        let cases = list("endsAt")
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let text: String = s(c, "text") ?? ""
            let got = TrainNotice.endsAt(text)
            XCTAssertEqual(got?.station, s(c, "station"), text)
            if let got { XCTAssertEqual(got.reason, s(c, "reason"), text) }
        }
    }

    func test_notices() {
        for c in list("notices") {
            let name: String = s(c, "name") ?? ""
            let raw: [[String: Any]] = (c["messages"] as? [[String: Any]]) ?? []
            let msgs: [TrainNotice.Message] = raw.map { TrainNotice.Message(text: $0["text"] as? String ?? "", style: $0["style"] as? String ?? "") }
            let got = TrainNotice.notices(msgs, cancelled: c["cancelled"] as? Bool ?? false)
            let want: [[String: Any]] = (c["expect"] as? [[String: Any]]) ?? []
            XCTAssertEqual(got.count, want.count, name)
            for (w, g) in zip(want, got) {
                XCTAssertEqual(g.kind.rawValue, w["kind"] as? String, name)
                if w.keys.contains("station") { XCTAssertEqual(g.station, w["station"] as? String, name) }
                if w.keys.contains("reason") { XCTAssertEqual(g.reason, w["reason"] as? String, name) }
                if w.keys.contains("text") { XCTAssertEqual(g.text, w["text"] as? String, name) }
            }
        }
    }

    func test_cuts() {
        for c in list("cuts") {
            let stops: [String]? = c["stops"] as? [String]
            let got = TrainNotice.cut(endsAt: s(c, "endsAt") ?? "", exit: s(c, "exit") ?? "", stops: stops, from: s(c, "from"))
            XCTAssertEqual(got.rawValue, s(c, "expect"), s(c, "name") ?? "")
        }
    }

    func test_same() {
        let cases: [[Any]] = (v["same"] as? [[Any]]) ?? []
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let a: String = c[0] as? String ?? "", b: String = c[1] as? String ?? ""
            XCTAssertEqual(TrainNotice.same(a, b), c[2] as? Bool, "\(a) / \(b)")
        }
    }

    func test_lines() {
        for c in list("lines") {
            let kind: TrainNotice.Kind = TrainNotice.Kind(rawValue: s(c, "kind") ?? "") ?? .info
            let n = TrainNotice.Notice(kind: kind, station: s(c, "station"), reason: s(c, "reason"), text: s(c, "text") ?? "")
            let cut: TrainNotice.Cut = TrainNotice.Cut(rawValue: s(c, "cut") ?? "") ?? .no
            let dutch: Bool = c["dutch"] as? Bool ?? false
            XCTAssertEqual(TrainNotice.line(n, exit: s(c, "exit"), cut: cut, dutch: dutch), s(c, "expect"))
            XCTAssertEqual(TrainNotice.warns(n, cut: cut), c["warns"] as? Bool, s(c, "expect") ?? "")
        }
    }

    func test_alerts() {
        for c in list("alerts") {
            let n = TrainNotice.Notice(kind: .endsEarly, station: s(c, "station"), reason: s(c, "reason"))
            let cut: TrainNotice.Cut = TrainNotice.Cut(rawValue: s(c, "cut") ?? "") ?? .no
            let a = TrainNotice.alert(n, train: s(c, "train") ?? "", exit: s(c, "exit") ?? "", cut: cut, dutch: c["dutch"] as? Bool ?? false)
            XCTAssertEqual(a.title, s(c, "title"))
            XCTAssertEqual(a.body, s(c, "body"))
        }
    }

    func test_dutch() {
        let cases: [[Any]] = (v["dutch"] as? [[Any]]) ?? []
        for c in cases {
            XCTAssertEqual(TrainNotice.dutch(c[0] as? [String] ?? []), c[1] as? Bool)
        }
    }
}
