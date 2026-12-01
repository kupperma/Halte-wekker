import XCTest

/// (0.43.5) When "Was it full?" is asked and how a tap on it routes, against docs/busy-ask-vectors.json.
final class BusyAskTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "busy-ask-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/busy-ask-vectors.json")
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: try Data(contentsOf: url)) as? [String: Any])
    }

    func test_vectors_timing() throws {
        for c in try XCTUnwrap(v["timing"] as? [[String: Any]]) {
            let t = BusyAsk.timing(why: c["why"] as? String ?? "", ringing: c["ringing"] as? Bool ?? false,
                                   secondsToWake: (c["secondsToWake"] as? NSNumber)?.doubleValue)
            XCTAssertEqual(t.rawValue, c["want"] as? String, c["name"] as? String ?? "")
        }
    }

    func test_vectors_route() throws {
        for c in try XCTUnwrap(v["route"] as? [[String: Any]]) {
            let r = BusyAsk.route(action: c["action"] as? String ?? "", isBusyAsk: c["busyAsk"] as? Bool ?? false, defaultAction: "DEFAULT",
                                  full: "BUSY_FULL", busy: "BUSY_BUSY", fine: "BUSY_FINE")
            let s: String
            switch r {
            case .answer(let l): s = "answer:" + l.word.lowercased()
            case .sheet: s = "sheet"
            case .none: s = "none"
            }
            XCTAssertEqual(s, c["want"] as? String)
        }
    }
}
