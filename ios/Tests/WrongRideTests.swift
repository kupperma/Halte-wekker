import XCTest

/// (0.43.4) Another one of the held one's kind fits your GPS on two looks in a row while the held one is off its road:
/// switch at once (`RideGuards.switchToFitting`), against docs/wrong-ride-vectors.json (Android checks the same
/// vectors), with the replay of 27 November: the switch comes at the second far look, not 10 minutes later.
final class WrongRideTests: XCTestCase {
    private var v: [String: Any] = [:]
    private let t0 = Date(timeIntervalSince1970: 7_000_000)

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "wrong-ride-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/wrong-ride-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func num(_ c: [String: Any], _ k: String) -> Double? { (c[k] as? NSNumber)?.doubleValue }

    private func look(_ c: [String: Any]) throws -> RideGuards.FitLook {
        RideGuards.FitLook(at: t0.addingTimeInterval(try XCTUnwrap(num(c, "at"))), best: c["best"] as? String, fits: c["fits"] as? Bool ?? false,
                           sameKind: c["sameKind"] as? Bool ?? false, heldMetres: num(c, "heldMetres"))
    }

    func test_constants() {
        XCTAssertEqual(num(v, "fitOffRoadTrain"), RideGuards.fitOffRoadTrain)
        XCTAssertEqual(num(v, "fitOffRoadBus"), RideGuards.fitOffRoadBus)
        XCTAssertEqual(num(v, "fitRowGap"), RideGuards.fitRowGap)
    }

    func test_cases() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["cases"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(cases.count, 12)
        for c in cases {
            let looks: [RideGuards.FitLook] = try (try XCTUnwrap(c["looks"] as? [[String: Any]])).map { try look($0) }
            let train: Bool = c["train"] as? Bool ?? true
            XCTAssertEqual(RideGuards.switchToFitting(looks, heldIsTrain: train), c["expect"] as? String, c["name"] as? String ?? "")
        }
    }

    /// 27 November, look by look as the detection sees them: it switches at the second look with the planned train far
    /// off its road (182 s into the leg), where the old hold lasted until 648 s (the replan after the GPS stall).
    func test_replay27November() throws {
        let r: [String: Any] = try XCTUnwrap(v["replay"] as? [String: Any])
        let fitCost: Double = try XCTUnwrap(num(v, "fitCost"))
        let rows: [[String: Any]] = try XCTUnwrap(r["looks"] as? [[String: Any]])
        var looks: [RideGuards.FitLook] = []
        var switchedAt: Double?
        for row in rows {
            let at: Double = try XCTUnwrap(num(row, "at"))
            let best: String? = row["best"] as? String
            let fits: Bool = num(row, "cost").map { $0 < fitCost } ?? false
            looks.append(RideGuards.FitLook(at: t0.addingTimeInterval(at), best: best, fits: fits, sameKind: best != nil, heldMetres: num(row, "heldMetres")))
            if switchedAt == nil, RideGuards.switchToFitting(looks, heldIsTrain: true) != nil { switchedAt = at }
        }
        XCTAssertEqual(switchedAt, num(r, "switchAt"))
        XCTAssertLessThan(try XCTUnwrap(switchedAt), try XCTUnwrap(num(r, "oldHoldUntil")))
        // while the planned one was still on its road (the shared track out of the station) it held
        XCTAssertGreaterThan(try XCTUnwrap(switchedAt), 85)
    }
    // MARK: (0.44.1) off its route, nothing else fitting: a quiet word

    func test_offRoute() throws {
        let o: [String: Any] = try XCTUnwrap(v["offRoute"] as? [String: Any])
        XCTAssertEqual(num(o, "offFor"), OffRoute.offFor)
        let cases: [[String: Any]] = try XCTUnwrap(o["cases"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(cases.count, 10)
        for c in cases {
            let looks: [OffRoute.Look] = try XCTUnwrap(c["looks"] as? [[String: Any]]).map { l in
                OffRoute.Look(at: t0.addingTimeInterval(num(l, "at") ?? 0), heldMetres: num(l, "heldMetres"), tripMetres: num(l, "tripMetres"))
            }
            let due: Bool = OffRoute.due(looks, isTrain: c["train"] as? Bool ?? false, otherFits: c["otherFits"] as? Bool ?? false,
                                         byHand: c["byHand"] as? Bool ?? false, told: c["told"] as? Bool ?? false)
            XCTAssertEqual(due, c["expect"] as? Bool, c["name"] as? String ?? "")
        }
        for c in try XCTUnwrap(o["words"] as? [[String: Any]]) {
            XCTAssertEqual(OffRoute.title(line: c["line"] as? String ?? "", isTrain: c["train"] as? Bool ?? false), c["expect"] as? String)
        }
        for c in try XCTUnwrap(o["body"] as? [[String: Any]]) {
            XCTAssertEqual(OffRoute.body(to: c["to"] as? String ?? "", line: c["line"] as? String, isTrain: c["train"] as? Bool ?? false,
                                         from: c["from"] as? String, at: c["at"] as? String), c["expect"] as? String)
        }
    }

    /// 1 December, Breda, look by look as the same-bus check saw them (anonymised): told once the 5 had gone its own way
    /// for a minute, while the old code only looked again in a while.
    func test_offRouteBreda1December() throws {
        let o: [String: Any] = try XCTUnwrap(v["offRoute"] as? [String: Any])
        guard let r = o["replay"] as? [String: Any] else { return }
        var looks: [OffRoute.Look] = []
        var toldAt: Double?
        for l in try XCTUnwrap(r["looks"] as? [[String: Any]]) {
            let at: Double = num(l, "at") ?? 0
            looks.append(OffRoute.Look(at: t0.addingTimeInterval(at), heldMetres: num(l, "heldMetres")))
            if toldAt == nil, OffRoute.due(looks, isTrain: false, otherFits: false, byHand: false, told: false) { toldAt = at }
        }
        XCTAssertEqual(toldAt, num(r, "toldAt"))
    }
}
