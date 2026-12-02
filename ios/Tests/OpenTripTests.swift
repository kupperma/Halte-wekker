import XCTest

/// (0.48.0) Fastest trip as the open dock, against docs/open-trip-vectors.json (the vectors Android checks too).
final class OpenTripTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "open-trip-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/open-trip-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func list(_ k: String) throws -> [[String: Any]] { try XCTUnwrap(v[k] as? [[String: Any]], k) }

    func test_shown() throws {
        for c in try list("shown") {
            let n: String = c["name"] as? String ?? ""
            let o: [String: Any] = c["in"] as? [String: Any] ?? [:]
            let i = OpenTrip.Input(newLook: o["newLook"] as? Bool ?? false, open: o["open"] as? Bool ?? false,
                                   docked: o["docked"] as? Bool ?? false, idle: o["idle"] as? Bool ?? false,
                                   firstRun: o["firstRun"] as? Bool ?? false)
            XCTAssertEqual(OpenTrip.shown(i).rawValue, c["want"] as? String, n)
        }
    }

    func test_close() throws {
        for c in try list("close") {
            XCTAssertEqual(OpenTrip.onClose(arrived: c["arrived"] as? Bool ?? false, browsing: c["browsing"] as? Bool ?? false).rawValue, c["want"] as? String, c["name"] as? String ?? "")
        }
    }

    func test_step() throws {
        for c in try list("step") {
            let s = OpenTrip.step(wanted: c["wanted"] as? Bool ?? false, shown: c["shown"] as? Bool ?? false, others: c["others"] as? Int ?? 0)
            XCTAssertEqual(s.rawValue, c["want"] as? String, c["name"] as? String ?? "")
        }
    }

    func test_heading() throws {
        for c in try list("heading") {
            let o: [String: Any] = c["in"] as? [String: Any] ?? [:]
            let h = OpenTrip.heading(dest: o["dest"] as? String ?? "", home: o["home"] as? Bool ?? false,
                                     chosen: o["chosen"] as? Bool ?? false, label: o["label"] as? String)
            XCTAssertEqual(h, c["want"] as? String, c["name"] as? String ?? "")
        }
    }

    func test_undo() throws {
        XCTAssertEqual(v["undoSeconds"] as? Double, OpenTrip.undoSeconds)
        let cases = try list("undo")
        XCTAssertEqual(cases.count, 10)
        for c in cases {
            let k: String = c["state"] as? String ?? ""
            let s = try XCTUnwrap(TripDock.State(rawValue: k), k)
            XCTAssertEqual(OpenTrip.undoOnClear(s), c["want"] as? Bool, k)
        }
    }

    func test_words() throws {
        for c in try list("cleared") {
            XCTAssertEqual(OpenTrip.clearedWords(time: c["time"] as? String), c["want"] as? String)
        }
        for c in try list("checked") {
            XCTAssertEqual(OpenTrip.checkedWords(time: c["time"] as? String ?? ""), c["want"] as? String)
        }
    }

    /// Closing the open trip before you're there never lets the trip go.
    func test_closingKeepsWatching() {
        XCTAssertEqual(OpenTrip.onClose(arrived: false), .dock)
        let docked = OpenTrip.Input(newLook: true, open: true, docked: true, idle: true, firstRun: false)
        XCTAssertEqual(OpenTrip.shown(docked), .dock)
    }
}
