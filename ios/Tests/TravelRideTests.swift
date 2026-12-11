import XCTest

/// The ride's unit vectors (SPEC 4.3, VECTORS-PLAN 3.2): docs/travel/tc-ride-vectors.json, shared with Android's
/// TravelCoreTest. One test per section; a section without a test, or a test without a section, fails.
final class TravelRideTests: XCTestCase {
    private static let sections: Set<String> = ["boardIndex", "target", "bind", "trustKey", "titles", "arrival", "nextStop",
                                                "wayOn", "kind", "source"]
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

    /// Rule 2 and 4: the vehicle's own calls (owner, at least 2), cut after an NS "ends early" call of the same vehicle
    /// after the board call (S1c), and the stop it really calls at after the board.
    func test_target() throws {
        let cs = try cases("target")
        XCTAssertGreaterThanOrEqual(cs.count, 21)
        for c in cs {
            let name = c["name"] as? String ?? ""
            let i = c["in"] as? [String: Any] ?? [:]
            let vKey: String = i["vehicleKey"] as? String ?? ""
            let legTo: TC.StopRef = TravelJSON.stopRef(i["to"] as? [String: Any] ?? [:])
            var own: [TC.RideIn.Call]?
            if let calls = try TravelJSON.calls(i["calls"], name), calls.owner == vKey, calls.list.count >= 2 {
                own = calls.list
            }
            let board: Int = TravelJSON.int(i["board"]) ?? 0
            let cutAt: TC.RideIn.CutAt? = TravelJSON.cutAt(i["cutAt"])
            let cut: Int = TC.Ride.cutIndex(calls: own, cutAt: cutAt, vehicleKey: vKey, board: board)
            var list: [TC.RideIn.Call]? = own
            if cut >= 0, let o = own { list = Array(o[...cut]) }
            let got: TC.RideFrame.To = TC.Ride.target(calls: list, to: legTo, board: board,
                                                      offPlan: TravelJSON.offPlan(i["offPlan"]),
                                                      cutAt: cut >= 0 ? cutAt?.name : nil)
            let want = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(got.calls.rawValue, want["calls"] as? String, name + ": calls")
            XCTAssertEqual(got.index, TravelJSON.int(want["index"]), name + ": index")
            XCTAssertEqual(got.offPlan, want["offPlan"] as? Bool, name + ": offPlan")
            XCTAssertEqual(got.key, want["key"] as? String, name + ": key")
            XCTAssertEqual(got.cutAt, want["cutAt"] as? String, name + ": cutAt")
        }
    }

    /// S1c (rule 8, INV-07, match-12): the vehicle's own kind (route type 714 or the NS flag: a replacement bus; else the
    /// route type, the mode words, its isTrain, the leg's kind), its title by that kind, and the kicker word while
    /// candidates are weighed.
    func test_kind() throws {
        let cs = try cases("kind")
        XCTAssertGreaterThanOrEqual(cs.count, 15)
        for c in cs {
            let name = c["name"] as? String ?? ""
            let i = c["in"] as? [String: Any] ?? [:]
            let leg = i["leg"] as? [String: Any] ?? [:]
            let v = i["vehicle"] as? [String: Any] ?? [:]
            let legKind = try XCTUnwrap(TC.Kind(rawValue: leg["kind"] as? String ?? ""), name + ": leg kind")
            let kind: TC.Kind = TC.Ride.kind(legKind: legKind, mode: v["mode"] as? String, routeType: TravelJSON.int(v["routeType"]),
                                             busInstead: v["busInstead"] as? Bool ?? false, isTrain: v["isTrain"] as? Bool)
            let line: String = v["line"] as? String ?? leg["line"] as? String ?? ""
            let title: String = TC.Ride.plannedTitle(line: line, kind: kind)
            let to = TC.RideFrame.To(name: "Stop B", short: "Stop B", spoken: "Stop B", key: "stop:b", calls: .unknown,
                                     index: nil, planned: "Stop B", offPlan: false)
            let t = TC.Ride.titles(title: title, headsign: "", how: "gps", known: true, to: to, legToShort: "Stop B",
                                   stayOnTo: nil, choosing: TravelJSON.int(i["choosing"]) ?? 1, isTrain: kind == .train)
            let want = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(kind.rawValue, want["kind"] as? String, name + ": kind")
            XCTAssertEqual(title, want["title"] as? String, name + ": title")
            XCTAssertEqual(t.kicker, want["kicker"] as? String, name + ": kicker")
        }
    }

    /// S1c (rule 11): the source of the vehicle's own times: the overlay (`irail` when IRail.overlay patched the answer),
    /// else its feed; none without an answer.
    func test_source() throws {
        let cs = try cases("source")
        XCTAssertGreaterThanOrEqual(cs.count, 5)
        for c in cs {
            let name = c["name"] as? String ?? ""
            let a = (c["in"] as? [String: Any])?["answer"] as? [String: Any]
            var got: TC.TimeIn.Feed?
            if let x = a {
                let feed: TC.TimeIn.Feed? = (x["feed"] as? String).flatMap(TC.TimeIn.Feed.init(rawValue:))
                let overlay: TC.TimeIn.Feed? = (x["overlay"] as? String).flatMap(TC.TimeIn.Feed.init(rawValue:))
                got = TC.Ride.source(feed: feed, overlay: overlay)
            }
            let want = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(got?.rawValue, want["source"] as? String, name)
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
                                     offPlan: t["offPlan"] as? Bool ?? false)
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
                                     planned: legToShort, offPlan: t["offPlan"] as? Bool ?? false)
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

    /// Rules 1-6, 10 through `TC.step` (a fresh state, no Trust history): the arrival (a `TimeView` or none), the metres,
    /// whether the change shows and the not-calling words; no violation.
    func test_arrival() throws {
        for c in try cases("arrival") {
            let name = c["name"] as? String ?? ""
            let f: TC.RideFrame? = try frame(c, name)
            let want = c["want"] as? [String: Any] ?? [:]
            let got: String? = f?.arrival.map { TravelJSON.canonical(TravelJSON.timeView($0)) }
            let wantArrival: String? = (want["arrival"] as? [String: Any]).map { TravelJSON.canonical($0) }
            XCTAssertEqual(got, wantArrival, name + ": arrival")
            XCTAssertEqual(f?.metres, TravelJSON.int(want["metres"]), name + ": metres")
            XCTAssertEqual(f?.showChange ?? false, want["showChange"] as? Bool ?? false, name + ": showChange")
            XCTAssertEqual(f?.words, want["words"] as? String, name + ": words")
        }
    }

    /// Rule 9 (S1b only): not calling, its own next call; else the host's next stop when it is the vehicle's.
    func test_nextStop() throws {
        for c in try cases("nextStop") {
            let name = c["name"] as? String ?? ""
            let f: TC.RideFrame? = try frame(c, name)
            let want = c["want"] as? [String: Any] ?? [:]
            let got: String? = f?.nextStop.map { n in
                var o: [String: Any] = ["name": n.name]
                if let at = n.at { o["at"] = at }
                return TravelJSON.canonical(o)
            }
            XCTAssertEqual(got, (want["nextStop"] as? [String: Any]).map { TravelJSON.canonical($0) }, name)
        }
    }

    /// Rule 13 (S1u, U3): the way on adopted (or not) on one snapshot: the pure rule, and the effects of that snapshot
    /// through `TC.step` (one `adoptWayOn` with its call and id, one `ride edit · wayOn → ` line, no notice yet: the
    /// host has not moved the leg).
    func test_wayOn() throws {
        let cs = try cases("wayOn")
        XCTAssertGreaterThanOrEqual(cs.count, 18)
        for c in cs {
            let name = c["name"] as? String ?? ""
            let r: TC.RideIn = try TravelJSON.rideIn(try XCTUnwrap(c["in"] as? [String: Any], name + ": in"), name)
            let want = c["want"] as? [String: Any] ?? [:]
            let adopt: Bool = try XCTUnwrap(want["adopt"] as? Bool, name + ": adopt")
            XCTAssertEqual(TC.Ride.wayOn(r), TravelJSON.int(want["callIndex"]), name + ": callIndex")
            var s = TC.State()
            let step: TC.Step = TC.step(&s, .ride(r))
            XCTAssertEqual(step.violations, [], name + ": violations")
            var taken: [(id: String, legNo: Int, vehicleKey: String, stopKey: String, callIndex: Int)] = []
            var notices = 0
            for e in step.effects {
                switch e {
                case .adoptWayOn(let id, let legNo, let vehicleKey, let stopKey, _, let callIndex):
                    taken.append((id, legNo, vehicleKey, stopKey, callIndex))
                case .notice:
                    notices += 1
                default:
                    break
                }
            }
            XCTAssertEqual(!taken.isEmpty, adopt, name + ": adopt")
            if adopt, let w = r.wayOn, let v = r.vehicle {
                XCTAssertEqual(taken.count, 1, name)
                XCTAssertEqual(taken.first?.callIndex, TravelJSON.int(want["callIndex"]), name)
                XCTAssertEqual(taken.first?.stopKey, w.key, name)
                XCTAssertEqual(taken.first?.legNo, r.legNo, name)
                XCTAssertEqual(taken.first?.vehicleKey, v.tripId, name)
                XCTAssertEqual(taken.first?.id, TC.Ride.wayOnId(legNo: r.legNo, vehicleKey: v.tripId, stopKey: w.key), name)
                let lines: [String] = step.effects.compactMap { e in
                    if case .log(_, let line) = e, line.hasPrefix("ride edit · wayOn → ") { return line }
                    return nil
                }
                XCTAssertEqual(lines.count, 1, name + ": one ride edit line")
            }
            XCTAssertEqual(notices, 0, name + ": no notice before the host moved the leg")
        }
    }

    /// One case's `in` (a whole `RideIn`) through a fresh core.
    private func frame(_ c: [String: Any], _ name: String) throws -> TC.RideFrame? {
        let r: TC.RideIn = try TravelJSON.rideIn(try XCTUnwrap(c["in"] as? [String: Any], name + ": in"), name)
        var s = TC.State()
        let step: TC.Step = TC.step(&s, .ride(r))
        XCTAssertEqual(step.violations, [], name + ": violations")
        return step.frame.ride
    }

    private func cases(_ section: String) throws -> [[String: Any]] {
        try XCTUnwrap(v[section] as? [[String: Any]], "section " + section)
    }
}
