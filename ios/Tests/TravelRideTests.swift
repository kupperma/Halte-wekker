import XCTest

/// The ride's unit vectors (SPEC 4.3, VECTORS-PLAN 3.2): docs/travel/tc-ride-vectors.json, shared with Android's
/// TravelCoreTest. One test per section; a section without a test, or a test without a section, fails.
final class TravelRideTests: XCTestCase {
    private static let sections: Set<String> = ["boardIndex", "target", "bind", "trustKey", "titles"]
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        v = try TravelFiles.object("tc-ride-vectors.json")
    }

    func test_sections() {
        let present = Set(v.filter { $0.value is [Any] }.keys)
        XCTAssertEqual(present, Self.sections, "tc-ride-vectors.json sections and this test's list differ")
    }

    /// Rule 3: the host's index; else the nearest call within 1500 m of the leg's first stop; else 0.
    func test_boardIndex() throws {
        for c in try cases("boardIndex") {
            let name = c["name"] as? String ?? ""
            let i = c["in"] as? [String: Any] ?? [:]
            let calls: [TC.RideIn.Call] = TravelJSON.callList(i["calls"])
            let from: TC.StopRef = TravelJSON.stopRef(i["from"] as? [String: Any] ?? [:])
            let got: Int = TC.Ride.boardIndex(calls: calls, from: from, given: TravelJSON.int(i["given"]))
            let want = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(got, TravelJSON.int(want["index"]), name)
        }
    }

    /// Rule 2 and 4: the vehicle's own calls (owner, at least 2) and the stop it really calls at after the board.
    func test_target() throws {
        for c in try cases("target") {
            let name = c["name"] as? String ?? ""
            let i = c["in"] as? [String: Any] ?? [:]
            let vKey: String = i["vehicleKey"] as? String ?? ""
            let legTo: TC.StopRef = TravelJSON.stopRef(i["to"] as? [String: Any] ?? [:])
            var own: [TC.RideIn.Call]?
            if let calls = try TravelJSON.calls(i["calls"], name), calls.owner == vKey, calls.list.count >= 2 {
                own = calls.list
            }
            let board: Int = TravelJSON.int(i["board"]) ?? 0
            let got: TC.RideFrame.To = TC.Ride.target(calls: own, to: legTo, board: board,
                                                      offPlan: TravelJSON.offPlan(i["offPlan"]), cutAt: nil)
            let want = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(got.calls.rawValue, want["calls"] as? String, name + ": calls")
            XCTAssertEqual(got.index, TravelJSON.int(want["index"]), name + ": index")
            XCTAssertEqual(got.offPlan, want["offPlan"] as? Bool, name + ": offPlan")
            XCTAssertEqual(got.key, want["key"] as? String, name + ": key")
        }
    }

    /// Rule 5 (INV-02): the times bound to the target, and why each other one was left out.
    func test_bind() throws {
        for c in try cases("bind") {
            let name = c["name"] as? String ?? ""
            let i = c["in"] as? [String: Any] ?? [:]
            var times: [TC.TimeIn] = []
            for x in i["times"] as? [[String: Any]] ?? [] { times.append(try TravelJSON.timeIn(x, name)) }
            let t = i["to"] as? [String: Any] ?? [:]
            let callsName: String = t["calls"] as? String ?? "unknown"
            let calls = try XCTUnwrap(TC.RideFrame.Calls(rawValue: callsName), name + ": to.calls")
            let key: String = t["key"] as? String ?? ""
            let to = TC.RideFrame.To(name: key, short: key, spoken: key, key: key, calls: calls,
                                     index: TravelJSON.int(t["index"]), planned: key,
                                     offPlan: t["offPlan"] as? Bool ?? false, cutAt: nil)
            let got = TC.Ride.bind(times, vehicleKey: i["vehicleKey"] as? String ?? "",
                                   plannedTripId: i["plannedTripId"] as? String ?? "",
                                   vehicleKnown: try TravelJSON.bool(i["vehicleKnown"], name + ": vehicleKnown"),
                                   isPlanned: try TravelJSON.bool(i["isPlanned"], name + ": isPlanned"), to: to,
                                   legToKey: i["legToKey"] as? String ?? "")
            let want = c["want"] as? [String: Any] ?? [:]
            let wantUsed: [Int] = (want["used"] as? [Any] ?? []).compactMap { TravelJSON.int($0) }
            XCTAssertEqual(got.used, wantUsed, name + ": used")
            let wantDropped: [String] = (want["dropped"] as? [[String: Any]] ?? []).map { d in
                String(TravelJSON.int(d["i"]) ?? -1) + ":" + (d["kind"] as? String ?? "")
            }
            XCTAssertEqual(got.dropped.map { String($0.0) + ":" + $0.1.rawValue }, wantDropped, name + ": dropped")
        }
    }

    /// Rule 7 (INV-08, ride-11): leg | vehicle | target, without the route version.
    func test_trustKey() throws {
        for c in try cases("trustKey") {
            let name = c["name"] as? String ?? ""
            let i = c["in"] as? [String: Any] ?? [:]
            let got: String = TC.Ride.trustKey(legNo: TravelJSON.int(i["legNo"]) ?? 0,
                                               vehicleKey: i["vehicleKey"] as? String ?? "",
                                               toKey: i["toKey"] as? String ?? "")
            let want = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(got, want["key"] as? String, name)
        }
    }

    /// Rule 8 (INV-07, match-12, match-16c): the lock and dock titles and the kicker.
    func test_titles() throws {
        for c in try cases("titles") {
            let name = c["name"] as? String ?? ""
            let i = c["in"] as? [String: Any] ?? [:]
            let veh = i["vehicle"] as? [String: Any] ?? [:]
            let t = i["to"] as? [String: Any] ?? [:]
            let callsName: String = t["calls"] as? String ?? "unknown"
            let calls = try XCTUnwrap(TC.RideFrame.Calls(rawValue: callsName), name + ": to.calls")
            let short: String = t["short"] as? String ?? ""
            let legToShort: String = i["legToShort"] as? String ?? short
            let to = TC.RideFrame.To(name: short, short: short, spoken: short, key: short, calls: calls, index: nil,
                                     planned: legToShort, offPlan: t["offPlan"] as? Bool ?? false, cutAt: nil)
            let got = TC.Ride.titles(title: veh["title"] as? String ?? "", headsign: veh["headsign"] as? String ?? "",
                                     how: veh["how"] as? String ?? "auto", known: true, to: to, legToShort: legToShort,
                                     stayOnTo: i["stayOnTo"] as? String, choosing: TravelJSON.int(i["choosing"]) ?? 1,
                                     isTrain: i["isTrain"] as? Bool ?? false)
            let want = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(got.lock, want["lockTitle"] as? String, name + ": lockTitle")
            XCTAssertEqual(got.dock, want["dockTitle"] as? String, name + ": dockTitle")
            XCTAssertEqual(got.kicker, want["kicker"] as? String, name + ": kicker")
        }
    }

    private func cases(_ section: String) throws -> [[String: Any]] {
        try XCTUnwrap(v[section] as? [[String: Any]], "section " + section)
    }
}
