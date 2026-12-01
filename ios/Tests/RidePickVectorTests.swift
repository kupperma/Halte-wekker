import XCTest

/// (0.45.1) The "I'm actually on…" list against docs/ride-pick-vectors.json (Android checks the same): "Moves with you"
/// only by a fresh own GPS fix right with you, every line leaving the stops around you lately, a line by its number;
/// with the field report of 1 December (Breda: the 5 missing from a list of eight).
final class RidePickVectorTests: XCTestCase {
    private var v: [String: Any] = [:]
    private let t0 = Date(timeIntervalSince1970: 7_000_000)

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "ride-pick-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/ride-pick-vectors.json")
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: try Data(contentsOf: url)) as? [String: Any])
    }

    private func num(_ c: [String: Any], _ k: String) -> Double? { (c[k] as? NSNumber)?.doubleValue }

    private func row(_ c: [String: Any]) -> RidePick.Row {
        var r = RidePick.Row(tripId: c["tripId"] as? String ?? "", line: c["line"] as? String ?? "", isTrain: c["isTrain"] as? Bool ?? false,
                             headsign: c["headsign"] as? String ?? "", metres: num(c, "metres"), byGPS: c["byGPS"] as? Bool ?? false,
                             moves: c["moves"] as? Bool ?? false, current: c["current"] as? Bool ?? false, candidate: false)
        r.fit = RidePick.Fit(rawValue: c["fit"] as? String ?? "none") ?? .none
        r.stop = c["stop"] as? String ?? ""
        return r
    }

    func test_constants() {
        XCTAssertEqual(num(v, "withYouMetres"), RidePick.withYouMetres)
        XCTAssertEqual(num(v, "withYouAge"), RidePick.withYouAge)
        XCTAssertEqual(num(v, "stopsNear"), RidePick.stopsNear)
        XCTAssertEqual(num(v, "stopsBack"), RidePick.stopsBack)
        XCTAssertEqual(num(v, "stopsAhead"), RidePick.stopsAhead)
        XCTAssertEqual(num(v, "perLine").map(Int.init), RidePick.perLine)
        XCTAssertEqual(num(v, "searchFrom").map(Int.init), RidePick.searchFrom)
        XCTAssertEqual(num(v, "limit").map(Int.init), RidePick.limit)
    }

    func test_fit() throws {
        for c in try XCTUnwrap(v["fit"] as? [[String: Any]]) {
            let f = RidePick.fit(passed: c["passed"] as? Bool ?? false, byGPS: c["byGPS"] as? Bool ?? false, gpsAge: num(c, "gpsAge"),
                                 metres: num(c, "metres"))
            XCTAssertEqual(f.rawValue, c["expect"] as? String, c["name"] as? String ?? "")
        }
    }

    func test_rank() throws {
        let r = try XCTUnwrap(v["rank"] as? [String: Any])
        let rows = try XCTUnwrap(r["rows"] as? [[String: Any]]).map(row)
        XCTAssertEqual(RidePick.rank(rows).map(\.tripId), r["expect"] as? [String])
    }

    func test_addStops() throws {
        for c in try XCTUnwrap(v["addStops"] as? [[String: Any]]) {
            let name = c["name"] as? String ?? ""
            let rows = try XCTUnwrap(c["rows"] as? [[String: Any]]).map(row)
            let deps: [RidePick.StopRide] = try XCTUnwrap(c["deps"] as? [[String: Any]]).map { d in
                RidePick.StopRide(tripId: d["tripId"] as? String ?? "", line: d["line"] as? String ?? "", isTrain: d["isTrain"] as? Bool ?? false,
                                  headsign: d["headsign"] as? String ?? "", stop: d["stop"] as? String ?? "",
                                  time: t0.addingTimeInterval(num(d, "time") ?? 0), metres: num(d, "metres") ?? .infinity,
                                  cancelled: d["cancelled"] as? Bool ?? false)
            }
            let out = RidePick.addStops(rows, deps, now: t0.addingTimeInterval(num(c, "now") ?? 0))
            XCTAssertEqual(out.map(\.tripId), c["expect"] as? [String], name)
            for (id, stop) in (c["expectStop"] as? [String: String]) ?? [:] {
                XCTAssertEqual(out.first { $0.tripId == id }?.stop, stop, name)
            }
            // the ones from the map keep what they said; the added ones are by their times, not "moving with you"
            for r in out where !rows.contains(where: { $0.tripId == r.tripId }) {
                XCTAssertFalse(r.moves, name); XCTAssertEqual(r.fit, .none, name); XCTAssertNotNil(r.stopTime, name)
            }
        }
    }

    /// 1 December: with the departures around you, the 5 is in the list, and typing "5" finds it.
    func test_breda1DecemberFindsTheFive() throws {
        let c = try XCTUnwrap((v["addStops"] as? [[String: Any]])?.first)
        let rows = try XCTUnwrap(c["rows"] as? [[String: Any]]).map(row)
        XCTAssertFalse(rows.contains { $0.line == "5" })
        XCTAssertEqual(rows.filter { $0.fit == .withYou }.count, 0, "none of the four on that road is surely the one")
        let deps: [RidePick.StopRide] = try XCTUnwrap(c["deps"] as? [[String: Any]]).map { d in
            RidePick.StopRide(tripId: d["tripId"] as? String ?? "", line: d["line"] as? String ?? "", isTrain: false,
                              headsign: d["headsign"] as? String ?? "", stop: d["stop"] as? String ?? "",
                              time: t0.addingTimeInterval(num(d, "time") ?? 0), metres: num(d, "metres") ?? .infinity,
                              cancelled: d["cancelled"] as? Bool ?? false)
        }
        let out = RidePick.addStops(rows, deps, now: t0)
        XCTAssertGreaterThanOrEqual(out.count, RidePick.searchFrom)
        XCTAssertLessThanOrEqual(out.count, RidePick.limit)
        XCTAssertEqual(RidePick.matching(out, "5").map(\.tripId), ["t5a", "t5b"])
    }

    func test_matching() throws {
        let m = try XCTUnwrap(v["matching"] as? [String: Any])
        let rows = try XCTUnwrap(m["rows"] as? [[String: Any]]).map(row)
        for c in try XCTUnwrap(m["cases"] as? [[String: Any]]) {
            XCTAssertEqual(RidePick.matching(rows, c["q"] as? String ?? "").map(\.tripId), c["expect"] as? [String], c["q"] as? String ?? "")
        }
    }

    func test_words() throws {
        for c in try XCTUnwrap(v["words"] as? [[String: Any]]) {
            XCTAssertEqual(RidePick.fitWords(RidePick.Fit(rawValue: c["fit"] as? String ?? "") ?? .none), c["expect"] as? String)
        }
        for c in try XCTUnwrap(v["stopDetail"] as? [[String: Any]]) {
            XCTAssertEqual(RidePick.stopDetail(stop: c["stop"] as? String ?? "", time: c["time"] as? String ?? "", left: c["left"] as? Bool ?? false),
                           c["expect"] as? String)
        }
    }

    /// The ones the on-board look can't tell from its best (`OnBoardRules.rivals`), with 1 December's look.
    func test_rivals() throws {
        XCTAssertEqual(num(v, "rivalGap"), OnBoardRules.rivalGap)
        XCTAssertEqual(num(v, "rivalMax").map(Int.init), OnBoardRules.rivalMax)
        for c in try XCTUnwrap(v["rivals"] as? [[String: Any]]) {
            let passed: [OnBoardRules.Passed] = try XCTUnwrap(c["passed"] as? [[String: Any]]).map { p in
                OnBoardRules.Passed(id: p["id"] as? String ?? "", line: p["line"] as? String ?? "", cost: num(p, "cost") ?? .nan,
                                    timetableOnly: p["timetableOnly"] as? Bool ?? false)
            }
            XCTAssertEqual(OnBoardRules.rivals(passed, best: c["best"] as? String ?? ""), c["expect"] as? [String], c["name"] as? String ?? "")
        }
    }
}
