import XCTest

/// (0.54.21) How loud the wake-up before your stop is, by whether you're clearly awake, against
/// docs/arrival-alert-vectors.json (Android checks the same).
final class ArrivalAlertVectorTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "arrival-alert-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/arrival-alert-vectors.json")
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: try Data(contentsOf: url)) as? [String: Any])
    }

    private func num(_ c: [String: Any], _ k: String) -> Double? { (c[k] as? NSNumber)?.doubleValue }
    private func level(_ s: String?) -> ArrivalAlert.Level {
        switch s { case "inApp": return .inApp; case "notify": return .notify; case "full": return .full; default: return .none }
    }
    private func screen(_ s: String?) -> ArrivalAlert.Screen {
        switch s { case "foreground": return .foreground; case "unlocked": return .unlocked; default: return .locked }
    }

    func test_constants() {
        XCTAssertEqual(num(v, "escalateAfter"), ArrivalAlert.escalateAfter)
        XCTAssertEqual(num(v, "finalMetres"), ArrivalAlert.finalMetres)
    }

    func test_cases() throws {
        for c in try XCTUnwrap(v["cases"] as? [[String: Any]]) {
            let i = ArrivalAlert.Input(screen: screen(c["screen"] as? String), gentleWhenAwake: c["gentleWhenAwake"] as? Bool ?? false,
                                       acked: c["acked"] as? Bool ?? false, current: level(c["current"] as? String),
                                       since: num(c, "since"), metres: num(c, "metres"), startedMetres: num(c, "startedMetres"))
            let got = ArrivalAlert.decide(i)
            XCTAssertEqual(got, level(c["want"] as? String), c["name"] as? String ?? "")
            XCTAssertFalse(ArrivalAlert.why(i, level: got).isEmpty)
        }
    }

    /// Locked is never weaker than the full alarm, whatever came before, unless acknowledged.
    func test_lockedAlwaysFull() {
        for cur in ArrivalAlert.Level.allCases {
            for g in [true, false] {
                let i = ArrivalAlert.Input(screen: .locked, gentleWhenAwake: g, acked: false, current: cur, since: 1, metres: 3000, startedMetres: 3000)
                XCTAssertEqual(ArrivalAlert.decide(i), .full)
            }
        }
    }

    func test_words() throws {
        for c in try XCTUnwrap(v["stopKey"] as? [[String: Any]]) {
            XCTAssertEqual(ArrivalAlert.stopKey(lat: num(c, "lat") ?? 0, lon: num(c, "lon") ?? 0), c["want"] as? String)
        }
        let t = try XCTUnwrap(v["cardTitle"] as? [String: Any])
        XCTAssertEqual(ArrivalAlert.cardTitle(stop: t["stop"] as? String ?? ""), t["want"] as? String)
    }
}
