import XCTest

/// (0.43.5) The trip dock's states, against docs/trip-dock-vectors.json (the vectors Android checks too).
final class TripDockTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "trip-dock-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/trip-dock-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func num(_ o: Any?) -> Double? { (o as? NSNumber)?.doubleValue }

    func test_vectors_state() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["state"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(cases.count, 8)
        for c in cases {
            let i: [String: Any] = c["in"] as? [String: Any] ?? [:]
            var input = TripDock.Input(docked: i["docked"] as? Bool ?? false, leave: num(i["leave"]), departure: num(i["departure"]), now: num(i["now"]) ?? 0)
            input.seen = i["seen"] as? Bool ?? false
            input.riding = i["riding"] as? Bool ?? false
            input.ended = i["ended"] as? Bool ?? false
            input.atStop = i["atStop"] as? Bool ?? false
            input.change = i["change"] as? Bool ?? false
            input.late = i["late"] as? Bool ?? false
            XCTAssertEqual(TripDock.state(input).rawValue, c["want"] as? String, c["name"] as? String ?? "")
        }
    }

    func test_vectors_opensRide() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["opensRide"] as? [[String: Any]])
        for c in cases {
            let a: TripDock.State = try XCTUnwrap(TripDock.State(rawValue: c["from"] as? String ?? ""))
            let b: TripDock.State = try XCTUnwrap(TripDock.State(rawValue: c["to"] as? String ?? ""))
            XCTAssertEqual(TripDock.opensRide(from: a, to: b), c["want"] as? Bool, "\(a) → \(b)")
        }
    }

    func test_vectors_leaveWords() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["leaveWords"] as? [[String: Any]])
        for c in cases {
            let got: String = TripDock.leaveWords(leave: num(c["leave"]) ?? 0, now: num(c["now"]) ?? 0, time: c["time"] as? String ?? "")
            XCTAssertEqual(got, c["want"] as? String)
        }
    }

    func test_vectors_status() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["status"] as? [[String: Any]])
        for c in cases {
            let s: TripDock.State = try XCTUnwrap(TripDock.State(rawValue: c["state"] as? String ?? ""))
            let got: String = TripDock.status(s, leave: c["leave"] as? String ?? "", line: c["line"] as? String ?? "",
                                              departed: c["departed"] as? String ?? "", next: c["next"] as? String,
                                              walk: c["walk"] as? String, stop: c["stop"] as? String, due: c["due"] as? String,
                                              there: c["there"] as? String)
            XCTAssertEqual(got, c["want"] as? String)
        }
    }
}

extension TripDockTests {
    func test_vectors_canDock() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["canDock"] as? [[String: Any]])
        for c in cases {
            let d: Double = (c["departure"] as? NSNumber)?.doubleValue ?? 0
            let n: Double = (c["now"] as? NSNumber)?.doubleValue ?? 0
            XCTAssertEqual(TripDock.canDock(departure: d, now: n), c["want"] as? Bool, c["name"] as? String ?? "")
        }
    }
}

/// (0.45.0) At the stop, when it leaves, and the change's words.
extension TripDockTests {
    func test_vectors_atStop() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["atStop"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(cases.count, 4)
        for c in cases {
            let w: Int = (c["walkBefore"] as? NSNumber)?.intValue ?? 0
            XCTAssertEqual(TripDock.atStop(walkBefore: w, metres: num(c["metres"])), c["want"] as? Bool, c["name"] as? String ?? "")
        }
    }

    func test_vectors_dueWords() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["dueWords"] as? [[String: Any]])
        for c in cases {
            let got: String = TripDock.dueWords(departure: num(c["departure"]) ?? 0, now: num(c["now"]) ?? 0, time: c["time"] as? String ?? "")
            XCTAssertEqual(got, c["want"] as? String)
        }
    }

    func test_vectors_changeWords() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["changeWords"] as? [[String: Any]])
        for c in cases {
            let w: Int = (c["walk"] as? NSNumber)?.intValue ?? 0
            let got: String = TripDock.changeWords(line: c["line"] as? String ?? "", time: c["time"] as? String ?? "",
                                                   platform: c["platform"] as? String, walk: w)
            XCTAssertEqual(got, c["want"] as? String)
        }
    }

    func test_filled_onlyToLeaveNow() {
        XCTAssertTrue(TripDock.filled(.leaveSoon))
        XCTAssertFalse(TripDock.filled(.watching))
        XCTAssertFalse(TripDock.filled(.riding))
    }
}
