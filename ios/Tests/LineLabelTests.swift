import XCTest

/// (0.52.3) A ride's chip label (never "?"), what's a ride, where you change, and Plan's safe pick, against
/// docs/line-label-vectors.json and docs/safe-pick-vectors.json (the vectors Android checks too).
final class LineLabelTests: XCTestCase {
    private func vectors(_ name: String) throws -> [String: Any] {
        let url = Bundle(for: Self.self).url(forResource: name, withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/\(name).json")
        let d = try Data(contentsOf: url)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    func test_vectors_label() throws {
        let v = try vectors("line-label-vectors")
        let cases: [[String: Any]] = try XCTUnwrap(v["label"] as? [[String: Any]])
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let got: String = LineLabel.label(mode: c["mode"] as? String ?? "", train: c["train"] as? Bool ?? false,
                                              short: c["short"] as? String, display: c["display"] as? String, long: c["long"] as? String,
                                              tripShort: c["tripShort"] as? String, agency: c["agency"] as? String, tripId: c["tripId"] as? String)
            XCTAssertEqual(got, c["want"] as? String, c["name"] as? String ?? "")
            XCTAssertNotEqual(got, "?")
        }
    }

    func test_vectors_trainLabel() throws {
        let v = try vectors("line-label-vectors")
        for c in try XCTUnwrap(v["trainLabel"] as? [[String: Any]]) {
            XCTAssertEqual(LineLabel.trainLabel(c["in"] as? String ?? ""), c["want"] as? String, c["in"] as? String ?? "")
        }
    }

    func test_vectors_isRide() throws {
        let v = try vectors("line-label-vectors")
        for c in try XCTUnwrap(v["isRide"] as? [[String: Any]]) {
            let got: Bool = LineLabel.isRide(mode: c["mode"] as? String ?? "", start: (c["start"] as? NSNumber)?.doubleValue ?? 0,
                                             end: (c["end"] as? NSNumber)?.doubleValue ?? 0, fromId: c["fromId"] as? String, toId: c["toId"] as? String)
            XCTAssertEqual(got, c["want"] as? Bool, c["name"] as? String ?? "")
        }
    }

    func test_vectors_via() throws {
        let v = try vectors("line-label-vectors")
        for c in try XCTUnwrap(v["via"] as? [[String: Any]]) {
            let rides: [LineLabel.Leg] = (c["rides"] as? [[String]] ?? []).map { LineLabel.Leg(label: $0[0], kind: $0[1], to: $0[2]) }
            XCTAssertEqual(LineLabel.via(rides), c["want"] as? String, c["name"] as? String ?? "")
        }
    }

    func test_vectors_chipText() throws {
        let v = try vectors("line-label-vectors")
        for c in try XCTUnwrap(v["chipText"] as? [[String: Any]]) {
            let mode: DSWords.Mode = try XCTUnwrap(DSWords.Mode(rawValue: c["mode"] as? String ?? ""))
            XCTAssertEqual(DSWords.chipText(c["line"] as? String ?? "", mode: mode), c["want"] as? String)
        }
    }

    func test_vectors_safePick() throws {
        let v = try vectors("safe-pick-vectors")
        for c in try XCTUnwrap(v["suggested"] as? [[String: Any]]) {
            let ways: [SafePick.Way] = (c["ways"] as? [[String: Any]] ?? []).map {
                SafePick.Way(id: $0["id"] as? String ?? "", arrive: ($0["arrive"] as? NSNumber)?.doubleValue ?? 0, tight: $0["tight"] as? Bool ?? false)
            }
            let name: String = c["name"] as? String ?? ""
            XCTAssertEqual(SafePick.suggested(ways, fastest: c["fastest"] as? String), c["want"] as? String, name)
            XCTAssertEqual(SafePick.fastestTight(ways, fastest: c["fastest"] as? String), c["fastestTight"] as? Bool, name)
        }
        for c in try XCTUnwrap(v["words"] as? [[String: Any]]) {
            XCTAssertEqual(SafePick.fastestWord(tight: c["tight"] as? Bool ?? false), c["want"] as? String)
        }
        XCTAssertEqual(SafePick.surest, v["surest"] as? String)
    }

    /// The field case through Plan's labels: the tight IC + 305 stays, as "Fastest · tight change"; the 306 is the pick.
    func test_planCompare_safePick() {
        let now = Date(timeIntervalSince1970: 1_796_238_000)
        let a = PlanCompare.Option(id: "ic-305", depart: now.addingTimeInterval(180), arrive: now.addingTimeInterval(2880), changes: 1, minRoom: 0, tight: true)
        let b = PlanCompare.Option(id: "306", depart: now.addingTimeInterval(1680), arrive: now.addingTimeInterval(3180), changes: 0, minRoom: nil, tight: false)
        let labels = PlanCompare.labels([a, b], deadline: nil)
        XCTAssertEqual(labels["ic-305"], .fastest)
        let safe = PlanCompare.safePick([a, b], labels: labels, deadline: nil)
        XCTAssertEqual(safe.pick, "306")
        XCTAssertEqual(safe.labels["ic-305"], .fastestTight)
        XCTAssertEqual(safe.labels["306"], .surest)
        // not tight: as before
        let a2 = PlanCompare.Option(id: "ic-305", depart: a.depart, arrive: a.arrive, changes: 1, minRoom: 6, tight: false)
        let l2 = PlanCompare.labels([a2, b], deadline: nil)
        let s2 = PlanCompare.safePick([a2, b], labels: l2, deadline: nil)
        XCTAssertEqual(s2.pick, "ic-305")
        XCTAssertEqual(s2.labels, l2)
    }

    /// The field answer (Transitous, 2 Dec 2026 20:21, 's-Hertogenbosch to Veghel): the train added live has "?" in every
    /// name; the leave-now option's line is IC, not "?".
    func test_fieldPlan_leaveCore() throws {
        let json = """
        {"itineraries":[{"startTime":"2026-12-02T19:21:00Z","endTime":"2026-12-02T20:17:00Z","legs":[
          {"mode":"WALK","startTime":"2026-12-02T19:21:00Z","endTime":"2026-12-02T19:24:00Z","from":{"name":"START"},"to":{"name":"'s-Hertogenbosch"}},
          {"mode":"OTHER","startTime":"2026-12-02T19:24:00Z","endTime":"2026-12-02T19:45:00Z","scheduledStartTime":"2026-12-02T19:24:00Z",
           "from":{"name":"'s-Hertogenbosch","stopId":"nl-OpenOV_4001942"},"to":{"name":"Eindhoven Centraal","stopId":"nl-OpenOV_4001912"},
           "routeShortName":"?","routeLongName":"?","tripShortName":"?","displayName":"?","agencyName":"","realTime":true,
           "tripId":"20261202_19:24_nl-OpenOV_2026-12-02:IFF:IC:303571","headsign":"Venlo"},
          {"mode":"WALK","startTime":"2026-12-02T19:45:00Z","endTime":"2026-12-02T19:47:00Z","from":{"name":"Eindhoven Centraal"},"to":{"name":"Eindhoven, Centraal Station"}},
          {"mode":"BUS","startTime":"2026-12-02T19:47:00Z","endTime":"2026-12-02T20:09:00Z","routeShortName":"305","displayName":"305",
           "from":{"name":"Eindhoven, Centraal Station","stopId":"nl-OpenOV_x"},"to":{"name":"Veghel, Busstation","stopId":"nl-OpenOV_4266695"}},
          {"mode":"WALK","startTime":"2026-12-02T20:09:00Z","endTime":"2026-12-02T20:17:00Z","from":{"name":"Veghel, Busstation"},"to":{"name":"END"}}]}]}
        """
        let opts = LeaveCore.parsePlan(Data(json.utf8), walk: nil)
        XCTAssertEqual(opts.count, 1)
        XCTAssertEqual(opts.first?.line, "IC")
        XCTAssertEqual(opts.first?.train, true)
    }
}
