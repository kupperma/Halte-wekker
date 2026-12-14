import XCTest

/// Travel step S8b (SPEC 6 S8b, 4.14): TCFeed against docs/travel/tc-feed-vectors.json (shared with Android's FeedTest):
/// delay propagation (live-2), the fed door end (live-4, INV-34), NS's board time with its own age (live-13, INV-35),
/// each answer's flags (live-19) and the positions keep (live-16); INV-34 and INV-35 against tc-inv-vectors.json; the
/// Plan page flag (tc-plan-vectors.json `page`, LOW lastMainAsk); and the host's S8b paths. The scenarios
/// (tc-scenarios-s8b.json with s8b-relaunch) run in TravelScenarioTests.
final class TravelS8bTests: XCTestCase {
    private static func file(_ name: String) throws -> [String: Any] {
        try TravelFiles.object(name)
    }

    private static func cases(_ section: String, in name: String = "tc-feed-vectors.json") throws -> [[String: Any]] {
        try XCTUnwrap(try file(name)[section] as? [[String: Any]], "section " + section)
    }

    private static func canon(_ o: Any?) -> String {
        guard let x = o, !(x is NSNull) else { return "null" }
        return TravelJSON.canonical(x)
    }

    private static func hostBody(_ text: String, _ decl: String) throws -> String {
        let r = try XCTUnwrap(try SourceScan.bodyRange(text, decl), decl)
        return SourceScan.code(SourceScan.slice(text, r), keepStrings: true)
    }

    func test_sections() throws {
        let v = try Self.file("tc-feed-vectors.json")
        XCTAssertEqual(Set(v.filter { $0.value is [Any] }.keys), ["propagate", "fedEnd", "nsMerge", "nsLays", "flags", "positionsKeep"])
        XCTAssertTrue((v["about"] as? String ?? "").contains("nearest earlier update"))
        let inv = try Self.file("tc-inv-vectors.json")
        XCTAssertNotNil(inv["INV-34"] as? [Any], "tc-inv-vectors.json section INV-34")
        XCTAssertNotNil(inv["INV-35"] as? [Any], "tc-inv-vectors.json section INV-35")
        XCTAssertNotNil(try Self.file("tc-scenarios-s8b.json")["scenarios"] as? [Any], "tc-scenarios-s8b.json")
        XCTAssertTrue(TC.Inv.all.contains("INV-34") && TC.Inv.all.contains("INV-35"))
        XCTAssertEqual(TC.Inv.repairWords("INV-34"), "recomputed")
        XCTAssertEqual(TC.Inv.repairWords("INV-35"), "downgraded")
        XCTAssertEqual(TC.Feed.posKeep, 120)
    }

    // MARK: tc-feed-vectors.json

    private static func event(_ o: Any?) -> TC.Feed.Event? {
        guard let d = o as? [String: Any] else { return nil }
        return TC.Feed.Event(time: TravelJSON.num(d["time"]), delay: TravelJSON.num(d["delay"]))
    }

    private static func update(_ o: [String: Any], _ name: String) throws -> TC.Feed.Update {
        TC.Feed.Update(seq: TravelJSON.int(o["seq"]), stopKey: try XCTUnwrap(o["stopKey"] as? String, name + ": stopKey"),
                       arr: event(o["arr"]), dep: event(o["dep"]), skipped: o["skipped"] as? Bool ?? false)
    }

    private static func kind(_ o: Any?, _ name: String) throws -> TC.TimeIn.Kind {
        let k: String = o as? String ?? "dep"
        return try XCTUnwrap(TC.TimeIn.Kind(rawValue: k), name + ": kind " + k)
    }

    /// propagate: in {updates, cancelled?, stopKey, seq?, scheduled, kind} -> want {at, how} (live-2).
    func test_propagate() throws {
        let cs = try Self.cases("propagate")
        XCTAssertGreaterThanOrEqual(cs.count, 12)
        var hows = Set<String>()
        for c in cs {
            let name: String = "propagate/" + (c["name"] as? String ?? "")
            let i = try XCTUnwrap(c["in"] as? [String: Any], name)
            let w = try XCTUnwrap(c["want"] as? [String: Any], name)
            let ups: [TC.Feed.Update] = try (i["updates"] as? [[String: Any]] ?? []).map { try Self.update($0, name) }
            let got: TC.Feed.Propagated = TC.Feed.propagate(ups, cancelled: i["cancelled"] as? Bool ?? false,
                                                            stopKey: try XCTUnwrap(i["stopKey"] as? String, name),
                                                            seq: TravelJSON.int(i["seq"]),
                                                            scheduled: try XCTUnwrap(TravelJSON.num(i["scheduled"]), name),
                                                            kind: try Self.kind(i["kind"], name))
            XCTAssertEqual(got.at, TravelJSON.num(w["at"]), name + ": at")
            XCTAssertEqual(got.how, w["how"] as? String, name + ": how")
            hows.insert(got.how)
        }
        XCTAssertEqual(hows, ["own", "earlier", "none"])
    }

    private static func rides(_ o: Any?, _ name: String) throws -> [TC.TripSnap.Ride] {
        let list: [[String: Any]] = o as? [[String: Any]] ?? []
        guard let first = list.first else { return [] }
        let snap: [String: Any] = ["key": "k", "rides": list, "start": first["at"] ?? 0]
        return try TravelJSON.snapIn(snap, name).rides
    }

    /// fedEnd: in {rides, end, departure} -> want {destAt, source, lateS} (live-4, INV-34).
    func test_fedEnd() throws {
        let cs = try Self.cases("fedEnd")
        XCTAssertGreaterThanOrEqual(cs.count, 7)
        for c in cs {
            let name: String = "fedEnd/" + (c["name"] as? String ?? "")
            let i = try XCTUnwrap(c["in"] as? [String: Any], name)
            let dep: TC.TimeView? = try (i["departure"] as? [String: Any]).map { try TravelJSON.timeViewIn($0, name) }
            let got = TC.Feed.fedEnd(rides: try Self.rides(i["rides"], name), end: try XCTUnwrap(TravelJSON.int(i["end"]), name),
                                     departure: dep)
            XCTAssertEqual(Self.canon(TravelJSON.fed(got)), Self.canon(c["want"]), name)
        }
    }

    /// nsMerge: in {owner, stopKey?, scheduled, kind, board} -> want {time, cancelled} (live-13).
    func test_nsMerge() throws {
        let cs = try Self.cases("nsMerge")
        XCTAssertGreaterThanOrEqual(cs.count, 3)
        for c in cs {
            let name: String = "nsMerge/" + (c["name"] as? String ?? "")
            let i = try XCTUnwrap(c["in"] as? [String: Any], name)
            let w = try XCTUnwrap(c["want"] as? [String: Any], name)
            let b = try XCTUnwrap(i["board"] as? [String: Any], name + ": board")
            let board = TC.Feed.NsBoard(planned: try XCTUnwrap(TravelJSON.num(b["planned"]), name), actual: TravelJSON.num(b["actual"]),
                                        cancelled: b["cancelled"] as? Bool ?? false,
                                        asOf: try XCTUnwrap(TravelJSON.num(b["asOf"]), name))
            let got = TC.Feed.nsMerge(owner: try XCTUnwrap(i["owner"] as? String, name), stopKey: i["stopKey"] as? String,
                                      board: board, kind: try Self.kind(i["kind"], name))
            XCTAssertEqual(got.cancelled, w["cancelled"] as? Bool, name + ": cancelled")
            XCTAssertEqual(got.time, try TravelJSON.timeIn(try XCTUnwrap(w["time"] as? [String: Any], name), name), name + ": time")
            XCTAssertEqual(got.time.source, .ns)
            XCTAssertEqual(got.time.asOf, board.asOf, name + ": the board's own asOf")
        }
    }

    /// nsLays: in {boardAsOf?, wayLive, answered?, t} -> want {lays} (live-13: the host's NS board merge in Plan,
    /// `NSLiveMerge.apply`; Android's PlanFix the same rule).
    func test_nsLays() throws {
        let cs = try Self.cases("nsLays")
        XCTAssertGreaterThanOrEqual(cs.count, 6)
        for c in cs {
            let name: String = "nsLays/" + (c["name"] as? String ?? "")
            let i = try XCTUnwrap(c["in"] as? [String: Any], name)
            let w = try XCTUnwrap(c["want"] as? [String: Any], name)
            let got: Bool = TC.Feed.nsLays(boardAsOf: TravelJSON.num(i["boardAsOf"]), wayLive: i["wayLive"] as? Bool ?? false,
                                           answered: TravelJSON.num(i["answered"]), t: try XCTUnwrap(TravelJSON.num(i["t"]), name))
            XCTAssertEqual(got, try XCTUnwrap(w["lays"] as? Bool, name), name)
        }
    }

    /// flags: in {answers} -> want {cancelled, platformChanged} (live-19: the newest answer's, never sticky).
    func test_flags() throws {
        let cs = try Self.cases("flags")
        XCTAssertGreaterThanOrEqual(cs.count, 3)
        for c in cs {
            let name: String = "flags/" + (c["name"] as? String ?? "")
            let i = try XCTUnwrap(c["in"] as? [String: Any], name)
            let w = try XCTUnwrap(c["want"] as? [String: Any], name)
            let answers: [TC.Feed.FeedFlags] = try (i["answers"] as? [[String: Any]] ?? []).map { a in
                TC.Feed.FeedFlags(t: try XCTUnwrap(TravelJSON.num(a["t"]), name), cancelled: a["cancelled"] as? Bool ?? false,
                                  platformChanged: a["platformChanged"] as? Bool ?? false)
            }
            let got: TC.Feed.FeedFlags? = TC.Feed.flags(answers)
            XCTAssertEqual(got?.cancelled ?? false, w["cancelled"] as? Bool, name + ": cancelled")
            XCTAssertEqual(got?.platformChanged ?? false, w["platformChanged"] as? Bool, name + ": platformChanged")
        }
    }

    /// positionsKeep: in {old, oldAt?, new, now} -> want {keep} (live-16; Android LiveFeeds.keep).
    func test_positionsKeep() throws {
        let cs = try Self.cases("positionsKeep")
        XCTAssertGreaterThanOrEqual(cs.count, 4)
        for c in cs {
            let name: String = "positionsKeep/" + (c["name"] as? String ?? "")
            let i = try XCTUnwrap(c["in"] as? [String: Any], name)
            let w = try XCTUnwrap(c["want"] as? [String: Any], name)
            let got: Bool = TC.Feed.keepFixes(old: TravelJSON.int(i["old"]) ?? 0, oldAt: TravelJSON.num(i["oldAt"]),
                                              new: TravelJSON.int(i["new"]), now: try XCTUnwrap(TravelJSON.num(i["now"]), name))
            XCTAssertEqual(got, w["keep"] as? Bool, name)
        }
    }

    // MARK: INV-34, INV-35 (tc-inv-vectors.json aboutS8b)

    private static func triples(_ vs: [TC.Violation]) -> [[String]] {
        vs.map { [$0.inv, $0.key, $0.detail] }
    }

    private static func wantTriples(_ o: Any?) -> [[String]] {
        (o as? [[String: Any]] ?? []).map { v in
            [v["inv"] as? String ?? "", v["key"] as? String ?? "", v["detail"] as? String ?? ""]
        }
    }

    /// INV-34 {rides, dock {tripKey, end, departure}, fed}: the violations, and `fed` recomputed when any is found.
    func test_inv34() throws {
        let cs = try XCTUnwrap(try Self.file("tc-inv-vectors.json")["INV-34"] as? [[String: Any]], "INV-34")
        XCTAssertGreaterThanOrEqual(cs.count, 4)
        var fired = false
        var clean = false
        for c in cs {
            let name: String = "INV-34/" + (c["name"] as? String ?? "")
            let i = try XCTUnwrap(c["in"] as? [String: Any], name)
            let w = try XCTUnwrap(c["want"] as? [String: Any], name)
            let rides: [TC.TripSnap.Ride] = try Self.rides(i["rides"], name)
            let d = try XCTUnwrap(i["dock"] as? [String: Any], name + ": dock")
            let key: String = try XCTUnwrap(d["tripKey"] as? String, name + ": tripKey")
            let dep: TC.TimeView? = try (d["departure"] as? [String: Any]).map { try TravelJSON.timeViewIn($0, name) }
            let dock = TC.DockFrame(state: "watching", tripKey: key, end: TravelJSON.int(d["end"]), departure: dep)
            let snap = TC.TripSnap(key: key, rides: rides, start: rides.first?.at ?? 0, end: TravelJSON.int(d["end"]))
            let fed: TC.Feed.FedFrame? = try TravelJSON.fedIn(i["fed"], name)
            let found: [TC.Violation] = TC.Feed.check34(snap, dock, fed)
            XCTAssertEqual(Self.triples(found), Self.wantTriples(w["violations"]), name + ": violations")
            let rep: TC.Feed.FedFrame? = found.isEmpty ? fed : TC.Feed.fedOf(snap, dock)
            XCTAssertEqual(Self.canon(rep.map(TravelJSON.fed)), Self.canon(w["fed"]), name + ": fed")
            XCTAssertEqual(TC.Feed.check34(snap, dock, TC.Feed.fedOf(snap, dock)), [], name + ": recomputed clean")
            if found.isEmpty { clean = true } else { fired = true }
        }
        XCTAssertTrue(fired && clean, "INV-34 has a violating and a clean case")
    }

    // MARK: the fed end with a fed dock answer (iOS host: the answer's `at` is the fed departure)

    /// A scenario through `TC.step` (the events as in tc-scenarios-s8b.json) and its frames by event time.
    private static func runFed(_ json: String, _ name: String) throws -> [Double: [String: Any]] {
        let data: Data = try XCTUnwrap(json.data(using: .utf8))
        let sc = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any], name)
        let ev = TravelScenarioRunner.events(sc, name)
        XCTAssertEqual(ev.failures, [], name)
        let run = TravelScenarioRunner.run(ev.list, name)
        XCTAssertEqual(run.failures, [], name)
        var out: [Double: [String: Any]] = [:]
        for r in run.results {
            XCTAssertEqual(r.violations, [], name + " t \(r.t)")
            out[r.t] = r.frame
        }
        return out
    }

    private static func fedAt(_ frames: [Double: [String: Any]], _ t: Double) -> String {
        canon(frames[t]?["fed"])
    }

    private static let twoRides: String = #"""
        [{"trip": "T5a", "line": "5", "kind": "bus", "from": "S1", "dep": 1797003600, "arr": 1797004500},
         {"trip": "TIC1", "line": "IC", "kind": "train", "from": "S9", "dep": 1797004980, "arr": 1797008400}]
        """#
    private static let fedTwoRides: String = #"""
        [{"trip": "T5a", "line": "5", "kind": "bus", "from": "S1", "dep": 1797003600, "at": 1797004200, "arr": 1797004500},
         {"trip": "TIC1", "line": "IC", "kind": "train", "from": "S9", "dep": 1797004980, "arr": 1797008400}]
        """#

    private static func look(_ at: Int, asOf: Int, metres: Int) -> String {
        "{\"fixes\": [{\"metres\": \(metres), \"acc\": 15, \"age\": 5}], \"walkBefore\": 6, \"stop\": \"Stop S1\", "
            + "\"what\": \"bus 5\", \"walk\": {\"walks\": 0, \"plannerSpeedMps\": 1.25}, \"times\": [{\"owner\": \"T5a\", "
            + "\"stopKey\": \"stop:s1\", \"at\": \(at), \"scheduled\": 1797003600, \"kind\": \"dep\", \"source\": \"ovapi\", "
            + "\"asOf\": \(asOf), \"origin\": \"fetched\"}]}"
    }

    /// (live-4, INV-34; review blocker) The iOS host's dock answer carries the fed departure in the snapshot (`at`,
    /// `DoorTrip.fedFirst`, `Ride.tripIn`) and, for more rides, the planned end. The bus 10 min late misses the train:
    /// the door end moves by the 10 min and says live, before and after the answer (never the planned end labelled
    /// live); 5 min late keeps the change: the end as planned, plan.
    func test_fedEndFedDockAnswer() throws {
        let take: String = "{\"t\": 1797001800, \"user\": {\"take\": {\"rides\": " + Self.twoRides
            + ", \"start\": 1797003240, \"end\": 1797008700}, \"tz\": 3600}}"
        let look1: String = "{\"t\": 1797002700, \"dock\": {\"tz\": 3600, \"look\": " + Self.look(1797004200, asOf: 1797002690, metres: 800) + "}}"
        let answer: String = "{\"t\": 1797002760, \"dock\": {\"tz\": 3600, \"trips\": [{\"rides\": " + Self.fedTwoRides
            + ", \"start\": 1797003840, \"end\": 1797008700}], \"best\": 0, \"look\": "
            + Self.look(1797004200, asOf: 1797002750, metres: 700) + "}}"
        let late5: String = "{\"t\": 1797002820, \"dock\": {\"tz\": 3600, \"look\": " + Self.look(1797003900, asOf: 1797002810, metres: 650) + "}}"
        let events: String = [take, look1, answer, late5].joined(separator: ", ")
        let json: String = "{\"id\": \"fed-dock-answer\", \"events\": [" + events + "]}"
        let frames = try Self.runFed(json, "fedDockAnswer")
        let gone: String = Self.canon(["destAt": 1797009300, "source": "live", "lateS": 600] as [String: Any])
        XCTAssertEqual(Self.fedAt(frames, 1797002700), gone, "the look before the answer")
        XCTAssertEqual(Self.fedAt(frames, 1797002760), gone, "the fed answer: the change is still gone, the end still moves")
        let kept: String = Self.canon(["destAt": 1797008700, "source": "plan", "lateS": 300] as [String: Any])
        XCTAssertEqual(Self.fedAt(frames, 1797002820), kept, "5 min late: the change is made, the end as planned")
    }

    /// (live-4) One ride: the host's fed answer moves the snapshot's end with its `at` (`DoorTrip.fedFirst`), so the
    /// door end is never moved twice; a later look moves it by its own lateness against that `at`.
    func test_fedEndOneRideFedAnswer() throws {
        let ride: String = #"[{"trip": "T5a", "line": "5", "kind": "bus", "from": "S1", "dep": 1797003600, "arr": 1797004500}]"#
        let fedRide: String = #"[{"trip": "T5a", "line": "5", "kind": "bus", "from": "S1", "dep": 1797003600, "at": 1797003900, "arr": 1797004500}]"#
        let take: String = "{\"t\": 1797001800, \"user\": {\"take\": {\"rides\": " + ride
            + ", \"start\": 1797003240, \"end\": 1797004800}, \"tz\": 3600}}"
        let answer: String = "{\"t\": 1797002700, \"dock\": {\"tz\": 3600, \"trips\": [{\"rides\": " + fedRide
            + ", \"start\": 1797003540, \"end\": 1797005100}], \"best\": 0, \"look\": "
            + Self.look(1797003900, asOf: 1797002690, metres: 800) + "}}"
        let later: String = "{\"t\": 1797002760, \"dock\": {\"tz\": 3600, \"look\": " + Self.look(1797004000, asOf: 1797002750, metres: 700) + "}}"
        let events: String = [take, answer, later].joined(separator: ", ")
        let json: String = "{\"id\": \"fed-one-ride\", \"events\": [" + events + "]}"
        let frames = try Self.runFed(json, "fedOneRide")
        XCTAssertEqual(Self.fedAt(frames, 1797002700), Self.canon(["destAt": 1797005100, "source": "live", "lateS": 0] as [String: Any]),
                       "the answer's end already moved: not twice")
        XCTAssertEqual(Self.fedAt(frames, 1797002760), Self.canon(["destAt": 1797005200, "source": "live", "lateS": 100] as [String: Any]))
    }

    /// (live-4) `fedEnd` directly: more rides read the lateness against the timetable departure, one ride against `at`.
    func test_fedEndLatenessBase() throws {
        let dep: TC.TimeView = try TravelJSON.timeViewIn(["at": 1797004200, "scheduled": 1797003600, "source": "live", "live": true], "dep")
        let bus = TC.TripSnap.Ride(trip: "T5a", line: "5", from: "S1", dep: 1797003600, at: 1797004200, kind: "bus", arr: 1797004500)
        let train = TC.TripSnap.Ride(trip: "TIC1", line: "IC", from: "S9", dep: 1797004980, at: 1797004980, kind: "train", arr: 1797008400)
        let two = TC.Feed.fedEnd(rides: [bus, train], end: 1797008700, departure: dep)
        XCTAssertEqual(two, TC.Feed.FedFrame(destAt: 1797009300, source: "live", lateS: 600))
        let one = TC.Feed.fedEnd(rides: [bus], end: 1797005100, departure: dep)
        XCTAssertEqual(one, TC.Feed.FedFrame(destAt: 1797005100, source: "live", lateS: 0), "one ride: against `at`")
        let lastLive: TC.TimeView = try TravelJSON.timeViewIn(["at": 1797003900, "scheduled": 1797003600, "source": "lastLive"], "dep")
        let kept = TC.Feed.fedEnd(rides: [bus, train], end: 1797008700, departure: lastLive)
        XCTAssertEqual(kept, TC.Feed.FedFrame(destAt: 1797008700, source: "plan", lateS: 300))
    }

    /// INV-35 {t, departure}: the detail (no key here), and the departure downgraded when broken.
    func test_inv35() throws {
        let cs = try XCTUnwrap(try Self.file("tc-inv-vectors.json")["INV-35"] as? [[String: Any]], "INV-35")
        XCTAssertGreaterThanOrEqual(cs.count, 4)
        var fired = false
        var clean = false
        for c in cs {
            let name: String = "INV-35/" + (c["name"] as? String ?? "")
            let i = try XCTUnwrap(c["in"] as? [String: Any], name)
            let w = try XCTUnwrap(c["want"] as? [String: Any], name)
            let t: Int = try XCTUnwrap(TravelJSON.int(i["t"]), name)
            let dep: TC.TimeView = try TravelJSON.timeViewIn(try XCTUnwrap(i["departure"] as? [String: Any], name), name)
            let bad: String? = TC.Feed.check35(dep, t: t)
            let want: [String] = (w["violations"] as? [[String: Any]] ?? []).map { $0["detail"] as? String ?? "" }
            XCTAssertEqual(bad.map { [$0] } ?? [], want, name + ": violations")
            let got: TC.TimeView = bad == nil ? dep : TC.Feed.downgrade(dep, t: t)
            XCTAssertEqual(Self.canon(TravelJSON.timeView(got)), Self.canon(w["departure"]), name + ": departure")
            if bad != nil {
                XCTAssertNil(TC.Feed.check35(TC.Feed.downgrade(dep, t: t), t: t), name + ": downgraded clean")
                fired = true
            } else {
                clean = true
            }
        }
        XCTAssertTrue(fired && clean, "INV-35 has a violating and a clean case")
    }

    /// INV-35 through `TC.Time.view` with the host's fractional times: the view's age (whole of t - asOf) can be one
    /// second off the frame's whole t less the whole asOf; that rounding is no break (a live time is never downgraded
    /// for it), while an age stamped now on an old board still is.
    func test_inv35Rounding() {
        let t: Double = 1_797_003_000.6
        let x = TC.TimeIn(owner: "TIC1", stopKey: "station:s9", at: 1_797_003_840, scheduled: 1_797_003_600, kind: .dep,
                          source: .ns, asOf: 1_797_002_900.3)
        let v: TC.TimeView? = TC.Time.view([x], t: t, isTrain: true)
        XCTAssertEqual(v?.source, .live)
        XCTAssertEqual(v?.ageS, 100)
        let whole: Int = TC.Num.whole(t)
        XCTAssertEqual(whole - (v?.asOf ?? 0), 101, "the frame's t less the view's asOf")
        XCTAssertNil(TC.Feed.check35(v, t: whole))
        var stamped = v
        stamped?.ageS = 0
        XCTAssertEqual(TC.Feed.check35(stamped, t: whole), "age 0, want 101")
    }

    // MARK: the Plan page (tc-plan-vectors.json `page`, LOW lastMainAsk)

    /// page: the events through a fresh state; per step `frame.plan` and the violations. A later page never sets
    /// lastAsk nor changes failed.
    func test_page() throws {
        let cs = try Self.cases("page", in: "tc-plan-vectors.json")
        XCTAssertGreaterThanOrEqual(cs.count, 4)
        for c in cs {
            let name: String = "page/" + (c["name"] as? String ?? "")
            let i = try XCTUnwrap(c["in"] as? [String: Any], name)
            let ev = TravelScenarioRunner.events(i, name)
            XCTAssertEqual(ev.failures, [], name + ": events")
            let r = TravelScenarioRunner.run(ev.list, name)
            XCTAssertEqual(r.failures, [], name + ": run")
            let steps = try XCTUnwrap((c["want"] as? [String: Any])?["steps"] as? [[String: Any]], name + ": steps")
            XCTAssertEqual(r.results.count, steps.count, name + ": steps")
            for (k, (got, want)) in zip(r.results, steps).enumerated() {
                let at: String = name + " step \(k)"
                XCTAssertEqual(TC.Num.whole(got.t), TravelJSON.int(want["t"]), at + ": t")
                XCTAssertEqual(Self.canon(got.frame["plan"]), Self.canon(want["plan"]), at + ": plan")
                XCTAssertEqual(got.violations, TravelFiles.strings(want["violations"]), at + ": violations")
            }
        }
    }

    // MARK: the host

    /// (live-4, INV-34) The door end the dock surfaces show: the core's `frame.fed.destAt` for the docked trip only, else
    /// the trip's own end (Android's `DockLooks.end`, DockBoardTest.fedEndOnTheDock).
    func test_dockEnd() {
        let fed = TC.Feed.FedFrame(destAt: 1_797_005_100, source: "live", lateS: 300)
        let key: String = "T5a|1797003600|S1"
        XCTAssertEqual(DockLook.end(trip: key, end: 1_797_004_800, dockKey: key, fed: fed), 1_797_005_100)
        XCTAssertEqual(DockLook.end(trip: key, end: 1_797_004_800, dockKey: "other", fed: fed), 1_797_004_800, "another trip docked")
        XCTAssertEqual(DockLook.end(trip: key, end: 1_797_004_800, dockKey: nil, fed: fed), 1_797_004_800, "nothing docked")
        XCTAssertEqual(DockLook.end(trip: key, end: 1_797_004_800, dockKey: key, fed: nil), 1_797_004_800, "no fed frame")
    }

    /// The host's S8b paths, pinned: the dock's OVapi departure through `TripUpdates.predicted` (an earlier stop's delay
    /// said in the log) while the ride's arrival (an alarm input) reads only its own stop; the frame's OVapi copy with
    /// the feed's own time; NS's board laid only with its own age; each answer's flags; the docked trip's door end from
    /// `frame.fed`; the Plan page.
    func test_hostPaths() throws {
        let store: String = try TravelFiles.source("ios/App/TripUpdatesStore.swift")
        let deps: String = try Self.hostBody(store, #"func departures\("#)
        XCTAssertTrue(deps.contains("TripUpdates.predicted(parsed.trips[t], stopKey: s, scheduled: sched)"))
        XCTAssertTrue(deps.contains("(an earlier stop's)"))
        let fedArr: String = try Self.hostBody(store, #"func fedArrivals\("#)
        XCTAssertTrue(fedArr.contains("TripUpdates.arrival(") && fedArr.contains("asOf: asOf"))
        XCTAssertFalse(fedArr.contains("fetchIfDue"), "no fetch of its own")
        let tu: String = try TravelFiles.source("ios/App/TripUpdates.swift")
        let arrival: String = try Self.hostBody(tu, #"static func arrival\("#)
        XCTAssertFalse(arrival.contains("TC.Feed.propagate"), "the alarm's reading stays its own stop's (A0)")
        let tm: String = try TravelFiles.source("ios/App/TripManager.swift")
        let times: String = try Self.hostBody(tm, #"func travelTimes\("#)
        XCTAssertTrue(times.contains("asOf: f.fed.asOf.timeIntervalSince1970"))
        let fix: String = try TravelFiles.source("ios/App/PlanFix.swift")
        let merge: String = try Self.hostBody(fix, #"static func apply\("#)
        XCTAssertTrue(merge.contains("TC.Feed.nsLays(") && merge.contains("asOf: at"))
        XCTAssertFalse(merge.contains("asOf: now"))
        let ns: String = try TravelFiles.source("ios/App/NS.swift")
        XCTAssertTrue(ns.contains("TC.Feed.flags([heard])"))
        XCTAssertFalse(ns.contains("if m.cancelled { i.cancelled = true }"))
        let door: String = try Self.hostBody(tm, #"func doorEnd\(of t: DoorTrip\)"#)
        XCTAssertTrue(door.contains("DockLook.end(trip: t.key, end: t.end.timeIntervalSince1970, dockKey: f.dock?.tripKey, fed: f.fed)"))
        // (live-4) the Go hero's "Home at" is the same door end as the trip line's, never the trip's own end
        let goNew: String = try TravelFiles.source("ios/App/GoNew.swift")
        let hero: String = try Self.hostBody(goNew, #"private func heroCard\("#)
        XCTAssertTrue(hero.contains("let doorEnd: Date = trip.doorEnd(of: t)"))
        XCTAssertTrue(hero.contains("Fmt.hhmm(doorEnd)") && hero.contains("Fmt.mins(doorEnd.timeIntervalSinceNow)"))
        XCTAssertFalse(hero.contains("Fmt.hhmm(t.end)") || hero.contains("t.end.timeIntervalSinceNow"), "the hero's end is the door end")
        // (known-K8) the Go map has the whole trip: "Starts here" only at its first stop, never by a minute's window
        let go: String = try TravelFiles.source("ios/App/Go.swift")
        let reason: String = try Self.hostBody(go, #"private func liveReason\(_ now: Date\)"#)
        XCTAssertTrue(reason.contains("let here: Bool = m == 0") && reason.contains("startsHere: here"))
        XCTAssertFalse(reason.contains("< 60"), "no time window on the Go map")
        let plan: String = SourceScan.code(try TravelFiles.source("ios/App/PlanTrip.swift"))
        XCTAssertEqual(plan.components(separatedBy: "answer: true, page: true)").count - 1, 2)
    }
}
