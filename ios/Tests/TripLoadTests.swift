import XCTest

/// (0.54.2) Plan's results when the planner doesn't answer, against docs/trip-load-vectors.json (the vectors Android
/// checks too): failed or not, the one retry, the last good answer standing in, and the empty card.
final class TripLoadTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "trip-load-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/trip-load-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private static func num(_ o: Any?) -> Double? { (o as? NSNumber)?.doubleValue }
    private func cases(_ k: String) throws -> [[String: Any]] { try XCTUnwrap(v[k] as? [[String: Any]], k) }
    private var now: Double { Self.num(v["now"]) ?? 0 }

    func test_toast_names_no_vendor() throws {
        XCTAssertEqual(TripLoad.toast, v["toast"] as? String)
        XCTAssertFalse(TripLoad.toast.contains("Transitous"))
    }

    func test_failed() throws {
        for c in try cases("failed") {
            let t: Int = (c["trips"] as? NSNumber)?.intValue ?? 0
            let e: Int = (c["errors"] as? NSNumber)?.intValue ?? 0
            XCTAssertEqual(TripLoad.failed(trips: t, errors: e), c["want"] as? Bool, "\(t) \(e)")
        }
    }

    func test_retry() throws {
        for c in try cases("retry") {
            let got: Double? = TripLoad.retryDelay(attempt: (c["attempt"] as? NSNumber)?.intValue ?? 0, failed: c["failed"] as? Bool ?? false,
                                                   coolingLeft: Self.num(c["coolingLeft"]))
            let want: Double? = Self.num(c["want"])
            XCTAssertEqual(got, want, c["name"] as? String ?? "")
        }
    }

    func test_stale() throws {
        for c in try cases("stale") {
            var s: TripLoad.Stale? = nil
            if let o = c["stale"] as? [String: Any] {
                s = TripLoad.Stale(savedAt: Self.num(o["savedAt"]) ?? 0, fromLat: Self.num(o["fromLat"]), fromLon: Self.num(o["fromLon"]),
                                   departures: (o["departures"] as? [NSNumber] ?? []).map(\.doubleValue))
            }
            let f: [Any] = c["from"] as? [Any] ?? []
            let got: Bool = TripLoad.staleUsable(s, now: now, fromLat: Self.num(f.first), fromLon: Self.num(f.last))
            XCTAssertEqual(got, c["want"] as? Bool, c["name"] as? String ?? "")
        }
    }

    func test_decide_text_empty_note() throws {
        for c in try cases("decide") {
            let got: TripLoad.Show = TripLoad.decide(freshCount: (c["fresh"] as? NSNumber)?.intValue ?? 0, failed: c["failed"] as? Bool ?? false,
                                                     staleOK: c["staleOK"] as? Bool ?? false)
            XCTAssertEqual(got.rawValue, c["want"] as? String)
        }
        for c in try cases("staleText") {
            XCTAssertEqual(TripLoad.staleText(age: Self.num(c["age"]) ?? 0), c["want"] as? String)
        }
        for c in try cases("empty") {
            let show: TripLoad.Show = try XCTUnwrap(TripLoad.Show(rawValue: c["show"] as? String ?? ""))
            let got: TripLoad.Empty? = TripLoad.empty(show, board: c["board"] as? Bool ?? false)
            if let w = c["want"] as? [String: Any] {
                XCTAssertEqual(got?.title, w["title"] as? String)
                XCTAssertEqual(got?.detail, w["detail"] as? String)
                XCTAssertEqual(got?.primary, w["primary"] as? String)
                XCTAssertEqual(got?.secondary, w["secondary"] as? String)
            } else {
                XCTAssertNil(got, c["show"] as? String ?? "")
            }
        }
        for c in try cases("note") {
            let show: TripLoad.Show = try XCTUnwrap(TripLoad.Show(rawValue: c["show"] as? String ?? ""))
            XCTAssertEqual(TripLoad.note(show), c["want"] as? String)
        }
    }
}
