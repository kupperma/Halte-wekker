import XCTest

/// (0.42.18) The Next leave widget and the Leave now notification: which ride, when to leave, the words. Against
/// docs/leave-busy-vectors.json (the vectors Android checks too).
final class LeaveCoreTests: XCTestCase {
    private var v: [String: Any] = [:]
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let utc: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        f.timeZone = TimeZone(identifier: "UTC")
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "leave-busy-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/leave-busy-vectors.json")
        let d = try Data(contentsOf: url)
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
        v = try XCTUnwrap(all["leave"] as? [String: Any])
    }

    private func at(_ m: Double) -> Date { now.addingTimeInterval(m * 60) }
    private func num(_ x: Any?) -> Double? { (x as? NSNumber)?.doubleValue }
    private func hm(_ d: Date) -> String { utc.string(from: d) }

    private func option(_ o: [String: Any]) -> LeaveCore.Option {
        LeaveCore.Option(line: o["line"] as? String ?? "", train: o["train"] as? Bool ?? false, from: o["from"] as? String ?? "",
                         departure: at(num(o["dep"]) ?? 0), scheduled: at(num(o["sched"]) ?? num(o["dep"]) ?? 0),
                         arrival: at(num(o["arr"]) ?? 0), live: o["live"] as? Bool ?? false,
                         cancelled: o["cancelled"] as? Bool ?? false, walk: Int(num(o["walk"]) ?? 0))
    }

    private func list(_ k: String) -> [[String: Any]] { (v[k] as? [[String: Any]]) ?? [] }

    func test_pick_vectors() {
        let cases = list("pick")
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let name = c["name"] as? String ?? "?"
            let opts: [LeaveCore.Option] = ((c["options"] as? [[String: Any]]) ?? []).map(option)
            let b = Int(num(c["buffer"]) ?? 1)
            let by: Date? = num(c["beThere"]).map(at)
            let got = LeaveCore.pick(opts, now: now, buffer: b, beThere: by)
            if let k = num(c["expect"]) {
                XCTAssertEqual(got, opts[Int(k)], name)
                if let g = got, let l = num(c["leaveAt"]) {
                    XCTAssertEqual(LeaveCore.leaveAt(g, buffer: b), at(l), name)
                }
            } else {
                XCTAssertNil(got, name)
            }
        }
    }

    func test_push_vectors() {
        for c in list("push") {
            let got = LeaveCore.pushAt(departure: at(num(c["dep"]) ?? 0), walk: Int(num(c["walk"]) ?? 0), buffer: Int(num(c["buffer"]) ?? 0))
            XCTAssertEqual(got, at(num(c["expect"]) ?? 0))
        }
    }

    func test_toSchool_vectors() {
        for c in list("toSchool") {
            let got = LeaveCore.toSchool(minute: Int(num(c["minute"]) ?? 0), switchAt: Int(num(c["switchAt"]) ?? 0))
            XCTAssertEqual(got, c["expect"] as? Bool)
        }
    }

    func test_leaveText_vectors() {
        for c in list("leaveText") {
            let o = option(["line": "305", "dep": c["dep"] ?? 0, "arr": 60, "walk": c["walk"] ?? 0])
            let got = LeaveCore.leaveText(o, now: now, buffer: Int(num(c["buffer"]) ?? 0), hhmm: hm)
            XCTAssertEqual(got, c["expect"] as? String)
        }
    }

    func test_delayText_vectors() {
        for c in list("delayText") {
            let o = option(["line": "305", "dep": c["dep"] ?? 0, "sched": c["sched"] ?? 0, "arr": 60,
                            "live": c["live"] ?? false, "cancelled": c["cancelled"] ?? false])
            XCTAssertEqual(LeaveCore.delayText(o), c["expect"] as? String)
        }
    }

    func test_words_vectors() {
        for c in list("pushWords") {
            let o = option((c["option"] as? [String: Any]) ?? [:])
            let w = LeaveCore.pushWords(o, hhmm: hm)
            XCTAssertEqual(w.title, c["title"] as? String)
            XCTAssertEqual(w.body, c["body"] as? String)
        }
        for c in list("cancelledWords") {
            let o = option((c["option"] as? [String: Any]) ?? [:])
            let n: LeaveCore.Option? = (c["next"] as? [String: Any]).map(option)
            let w = LeaveCore.cancelledWords(o, next: n, buffer: Int(num(c["buffer"]) ?? 0), hhmm: hm)
            XCTAssertEqual(w.title, c["title"] as? String)
            XCTAssertEqual(w.body, c["body"] as? String)
        }
    }

    func test_moved_aMinuteOrMore() {
        XCTAssertTrue(LeaveCore.moved(nil, now))
        XCTAssertFalse(LeaveCore.moved(now, now.addingTimeInterval(59)))
        XCTAssertTrue(LeaveCore.moved(now, now.addingTimeInterval(60)))
        XCTAssertTrue(LeaveCore.moved(now, now.addingTimeInterval(-90)))
    }

    func test_after_andChanges() {
        let a = option(["line": "305", "dep": 10, "arr": 40, "walk": 5])
        let b = option(["line": "305", "dep": 25, "arr": 55, "walk": 5])
        let x = option(["line": "306", "dep": 18, "arr": 48, "walk": 5, "cancelled": true])
        XCTAssertEqual(LeaveCore.after(a, in: [b, x, a]), b)
        XCTAssertNil(LeaveCore.after(b, in: [a, b]))
        let ch = LeaveCore.changes([a, b, x], now: now, buffer: 1, until: at(60))
        XCTAssertEqual(ch, [now, at(5), at(20)])
    }

    func test_parsePlan_firstRideAndArrival() throws {
        let json = """
        {"itineraries": [
          {"startTime": "2027-01-15T08:05:00Z", "endTime": "2027-01-15T09:10:00Z", "legs": [
            {"mode": "WALK", "startTime": "2027-01-15T08:05:00Z", "endTime": "2027-01-15T08:07:00Z"},
            {"mode": "BUS", "routeShortName": "305", "startTime": "2027-01-15T08:12:00Z", "scheduledStartTime": "2027-01-15T08:10:00Z",
             "endTime": "2027-01-15T08:40:00Z", "realTime": true, "tripId": "t1", "from": {"name": "Veghel, Busstation"}},
            {"mode": "REGIONAL_RAIL", "routeShortName": "Intercity", "startTime": "2027-01-15T08:50:00Z", "endTime": "2027-01-15T09:08:00Z",
             "from": {"name": "'s-Hertogenbosch"}}
          ]},
          {"startTime": "2027-01-15T07:50:00Z", "endTime": "2027-01-15T09:00:00Z", "legs": [
            {"mode": "RAIL", "routeShortName": "Sprinter", "startTime": "2027-01-15T07:55:00Z", "endTime": "2027-01-15T08:58:00Z",
             "cancelled": true, "from": {"name": "Veghel"}}
          ]}
        ]}
        """
        let opts = LeaveCore.parsePlan(Data(json.utf8), walk: 6)
        XCTAssertEqual(opts.count, 2)
        let first = try XCTUnwrap(opts.first)
        XCTAssertEqual(first.line, "SPR")
        XCTAssertTrue(first.train)
        XCTAssertTrue(first.cancelled)
        let bus = opts[1]
        XCTAssertEqual(bus.line, "305")
        XCTAssertFalse(bus.train)
        XCTAssertEqual(bus.delay, 2)
        XCTAssertEqual(bus.walk, 6)
        XCTAssertEqual(bus.from, "Veghel, Busstation")
        XCTAssertEqual(bus.tripId, "t1")
        XCTAssertEqual(hm(bus.arrival), "09:08")
        XCTAssertTrue(LeaveCore.parsePlan(Data("nope".utf8), walk: 5).isEmpty)
        // (0.42.19) from an address: the planner's walk (08:05 to the bus at 08:12); to one: the way's end
        let door = LeaveCore.parsePlan(Data(json.utf8), walk: nil, toDoor: true)
        XCTAssertEqual(door[1].walk, 7)
        XCTAssertEqual(hm(door[1].arrival), "09:10")
        XCTAssertEqual(LeaveCore.walkMinutes(start: nil, departure: now), 0)
    }

    func test_buffer_clamped() {
        XCTAssertEqual(LeaveCore.buffer(-1), 0)
        XCTAssertEqual(LeaveCore.buffer(3), 3)
        XCTAssertEqual(LeaveCore.buffer(99), LeaveCore.maxBuffer)
    }
}
