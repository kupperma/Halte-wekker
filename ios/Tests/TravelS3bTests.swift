import XCTest

/// S3b (SPEC 4.7, 4.8, 5): the one verdict (`TC.Reach`, docs/travel/tc-reach-vectors.json), the change call on it
/// (tc-change-vectors.json `aboutS3b`: call, instead, choices, showChange, fresh, outcome), INV-14 amended and INV-15..18
/// (tc-inv-vectors.json `aboutS3b`), shared with Android's TravelCoreTest; the engine's hold and outcome; and the host's
/// pure parts (the guide's call for the core's, the choices that keep yours, the tab's words, the outcome rule).
final class TravelS3bTests: XCTestCase {
    private static func file(_ name: String) throws -> [String: Any] {
        try TravelFiles.object(name)
    }

    private static func cases(_ v: [String: Any], _ section: String) throws -> [[String: Any]] {
        try XCTUnwrap(v[section] as? [[String: Any]], "section " + section)
    }

    private static func canon(_ o: [String: Any]?) -> String {
        o.map { TravelJSON.canonical($0) } ?? "null"
    }

    private static func want(_ c: [String: Any]) -> String {
        guard let w = c["want"], !(w is NSNull) else { return "null" }
        return TravelJSON.canonical(w)
    }

    // MARK: sections

    func test_sections() throws {
        let reach = try Self.file("tc-reach-vectors.json")
        // (S6a) best and atStop join verdict (TravelS6aTests); (S6b) leaveAt (TravelS6bTests)
        XCTAssertEqual(Set(reach.filter { $0.value is [Any] }.keys), ["verdict", "best", "atStop", "leaveAt"])
        let change = try Self.file("tc-change-vectors.json")
        for s in ["call", "instead", "choices", "showChange", "fresh", "outcome"] {
            XCTAssertNotNil(change[s] as? [Any], "tc-change-vectors.json section " + s)
        }
        let inv = try Self.file("tc-inv-vectors.json")
        for s in ["INV-14b", "INV-15", "INV-16", "INV-17", "INV-18"] {
            XCTAssertNotNil(inv[s] as? [Any], "tc-inv-vectors.json section " + s)
        }
    }

    // MARK: TCReach (SPEC 4.7)

    func test_verdict() throws {
        let cs = try Self.cases(try Self.file("tc-reach-vectors.json"), "verdict")
        XCTAssertGreaterThanOrEqual(cs.count, 20)
        var seen: Set<String> = []
        for c in cs {
            let name: String = c["name"] as? String ?? ""
            let i = try XCTUnwrap(c["in"] as? [String: Any], name + ": in")
            var dep: TC.TimeView?
            if let d = i["dep"] as? [String: Any] {
                let src = try XCTUnwrap(TC.TimeView.Source(rawValue: d["source"] as? String ?? ""), name + ": source")
                let at: Int = try XCTUnwrap(TravelJSON.int(d["at"]), name + ": at")
                dep = TC.TimeView(at: at, scheduled: TravelJSON.int(d["scheduled"]), source: src, feed: nil, asOf: nil,
                                  ageS: nil, live: src == .live, stale: false, delayMin: nil, label: "")
            }
            var walk: TC.WalkIn?
            if let w = i["walk"] as? [String: Any] {
                walk = TC.WalkIn(speedMps: TravelJSON.num(w["speedMps"]), walks: TravelJSON.int(w["walks"]) ?? 0,
                                 plannerSpeedMps: TravelJSON.num(w["plannerSpeedMps"]) ?? 0)
            }
            let own: TC.Reach.Seen? = (i["seen"] as? String).flatMap { TC.Reach.Seen(rawValue: $0) }
            let t: Double = try XCTUnwrap(TravelJSON.num(i["t"]), name + ": t")
            let cancelled: Bool = i["cancelled"] as? Bool ?? false
            let toward: Bool = i["movingToward"] as? Bool ?? false
            let got: TC.Reach.Verdict = TC.Reach.verdict(t: t, dep: dep, cancelled: cancelled,
                                                         metres: TravelJSON.num(i["metresToStop"]), movingToward: toward,
                                                         walk: walk, seen: own)
            XCTAssertEqual(got.rawValue, c["want"] as? String, name)
            seen.insert(got.rawValue)
        }
        XCTAssertEqual(seen, ["cancelled", "left", "mayBeLate", "tooLate", "canRun", "toCome"], "every verdict has a case")
    }

    // MARK: TCChange S3b (SPEC 4.8)

    /// `Change.called` without the engine's hold (the unit vectors' `want`).
    private func callSection(_ section: String, min: Int) throws {
        let cs = try Self.cases(try Self.file("tc-change-vectors.json"), section)
        XCTAssertGreaterThanOrEqual(cs.count, min, section)
        for c in cs {
            let name: String = section + "/" + (c["name"] as? String ?? "")
            let i = try XCTUnwrap(c["in"] as? [String: Any], name + ": in")
            let t: Double = try XCTUnwrap(TravelJSON.num(i["t"]), name + ": t")
            let r = try XCTUnwrap(i["ride"] as? [String: Any], name + ": ride")
            let co = try XCTUnwrap(i["change"] as? [String: Any], name + ": change")
            let ci: TC.ChangeIn = try TravelJSON.changeIn(co, name, t: t)
            let notCalling: Bool = r["notCalling"] as? Bool ?? false
            let arrivalLive: Bool = r["arrivalLive"] as? Bool ?? false
            let side: TC.Change.RideSide? = TravelJSON.int(r["legNo"]).map { n in
                TC.Change.RideSide(legNo: n, notCalling: notCalling, arrivalLive: arrivalLive)
            }
            let got: TC.ChangeFrame? = TC.Change.called(t, ci, side: side).frame
            XCTAssertEqual(Self.canon(got.map(TravelJSON.change)), Self.want(c), name)
        }
    }

    func test_call() throws { try callSection("call", min: 20) }
    func test_instead() throws { try callSection("instead", min: 4) }
    func test_choices() throws { try callSection("choices", min: 5) }
    func test_showChange() throws { try callSection("showChange", min: 3) }
    func test_fresh() throws { try callSection("fresh", min: 4) }

    /// change-22, logs-11: leg k+1 under way, and its outcome (made, tookAnother, missed) with the boarded key.
    func test_outcome() throws {
        let cs = try Self.cases(try Self.file("tc-change-vectors.json"), "outcome")
        XCTAssertGreaterThanOrEqual(cs.count, 8)
        for c in cs {
            let name: String = "outcome/" + (c["name"] as? String ?? "")
            let i = try XCTUnwrap(c["in"] as? [String: Any], name + ": in")
            let t: Double = try XCTUnwrap(TravelJSON.num(i["t"]), name + ": t")
            let r = try XCTUnwrap(i["ride"] as? [String: Any], name + ": ride")
            let co = try XCTUnwrap(i["change"] as? [String: Any], name + ": change")
            let ci: TC.ChangeIn = try TravelJSON.changeIn(co, name, t: t)
            let w = try XCTUnwrap(c["want"] as? [String: Any], name + ": want")
            let side = TC.Change.RideSide(legNo: TravelJSON.int(r["legNo"]) ?? 0, vehicleKey: r["vehicleKey"] as? String,
                                          how: r["how"] as? String ?? "none")
            let started: Bool = TC.Change.legStarted(side, toLeg: ci.nextLeg + 1, ci)
            XCTAssertEqual(started, w["started"] as? Bool, name + ": started")
            guard started else { continue }
            // (S5, LOW c) the boarded vehicle's own board call, when the case gives one (tc-change-vectors.json aboutS5)
            var board: (key: String, dep: Double)?
            if let b = r["board"] as? [String: Any] {
                board = (try XCTUnwrap(b["key"] as? String, name + ": board key"),
                         try XCTUnwrap(TravelJSON.num(b["dep"]), name + ": board dep"))
            }
            let o = TC.Change.outcome(t, ci, side, board: board)
            XCTAssertEqual(o.outcome, w["outcome"] as? String, name + ": outcome")
            XCTAssertEqual(o.boardedKey, w["boardedKey"] as? String, name + ": boarded")
        }
    }

    /// The words of a call that is not counted down (ref_core_s3b.py `words`): none for pending and tight.
    func test_callWords() throws {
        let c0 = try XCTUnwrap(try Self.cases(try Self.file("tc-change-vectors.json"), "call").first)
        let i = try XCTUnwrap(c0["in"] as? [String: Any])
        let t: Double = try XCTUnwrap(TravelJSON.num(i["t"]))
        let ci: TC.ChangeIn = try TravelJSON.changeIn(try XCTUnwrap(i["change"] as? [String: Any]), "words", t: t)
        var f: TC.ChangeFrame = try XCTUnwrap(TC.Change.called(t, ci, side: TC.Change.RideSide(legNo: 1)).frame)
        XCTAssertEqual(f.call, TC.Change.cancelled)
        let first: TC.ChangeFrame.Row = try XCTUnwrap(f.instead.first)
        let take: String = " · take " + first.name + " at " + TC.Num.hhmm(Double(first.dep.at), f.tz)
        XCTAssertEqual(TC.Change.words(f), "The " + f.ride.name + " is cancelled" + take)
        f.call = TC.Change.maybe
        XCTAssertEqual(TC.Change.words(f), "May have missed the " + f.ride.name + take)
        f.call = TC.Change.lookOut
        XCTAssertEqual(TC.Change.words(f), "The " + f.ride.name + " should be leaving now · look out for it")
        f.call = TC.Change.made
        f.instead = []
        XCTAssertEqual(TC.Change.words(f), "On the " + f.ride.name)
        f.call = TC.Change.tight
        XCTAssertNil(TC.Change.words(f))
        f.call = TC.Change.pending
        XCTAssertNil(TC.Change.words(f))
    }

    // MARK: INV-14 amended, INV-15..18

    private func changeInv(_ id: String, min: Int) throws {
        let cs = try Self.cases(try Self.file("tc-inv-vectors.json"), id)
        XCTAssertGreaterThanOrEqual(cs.count, min, id)
        var fired = false
        var clean = false
        for c in cs {
            let name: String = id + "/" + (c["name"] as? String ?? "")
            let frame: TC.Frame = try TravelJSON.frameIn(try XCTUnwrap(c["frame"] as? [String: Any], name + ": frame"), name)
            let got: TC.Inv.Checked = TC.Inv.checkChange(frame: frame)
            let w = try XCTUnwrap(c["want"] as? [String: Any], name + ": want")
            XCTAssertEqual(got.violations.map(\.inv), TravelFiles.strings(w["violations"]), name + ": violations")
            XCTAssertEqual(got.violations.map(\.detail), TravelFiles.strings(w["details"]), name + ": details")
            let rep = try XCTUnwrap(w["repaired"] as? [String: Any], name + ": repaired")
            XCTAssertEqual(Self.canon(got.frame.change.map(TravelJSON.change)),
                           Self.canon(rep["change"] as? [String: Any]), name + ": repaired change")
            if got.violations.isEmpty { clean = true } else { fired = true }
        }
        XCTAssertTrue(fired, id + " has a violating case")
        XCTAssertTrue(clean, id + " has a clean case")
    }

    func test_inv14b() throws { try changeInv("INV-14b", min: 4) }
    func test_inv15() throws { try changeInv("INV-15", min: 3) }
    func test_inv16() throws { try changeInv("INV-16", min: 4) }
    func test_inv17() throws { try changeInv("INV-17", min: 3) }
    func test_inv18() throws { try changeInv("INV-18", min: 3) }

    /// Each S3b invariant's guard word (SPEC 2.5: a repair only degrades).
    func test_guardWords() {
        XCTAssertEqual(TC.Inv.repairWords("INV-15"), "cancelled")
        XCTAssertEqual(TC.Inv.repairWords("INV-16"), "cleared")
        XCTAssertEqual(TC.Inv.repairWords("INV-17"), "made")
        XCTAssertEqual(TC.Inv.repairWords("INV-18"), "inserted")
    }

    // MARK: the engine

    private static let a: Double = 1_797_000_000
    private static let key: String = "T1|1797000780|stop:b"

    private static func ride(t: Double, legNo: Int = 0, vehicle: String = "T5a", line: String = "5") -> TC.RideIn {
        let first: Bool = legNo == 0
        let from = first ? TC.StopRef(name: "Stop A", key: "stop:a") : TC.StopRef(name: "Stop B", key: "stop:b")
        let to = first ? TC.StopRef(name: "Stop B", key: "stop:b") : TC.StopRef(name: "Stop C", key: "stop:c")
        let leg = TC.RideIn.Leg(from: from, to: to, kind: .bus, line: line, plannedTripId: vehicle,
                                plannedDep: first ? a : a + 780, plannedArr: first ? a + 562 : a + 1200)
        var r = TC.RideIn(t: t, tz: 3600, phase: .riding, legNo: legNo, legCount: 2, leg: leg, straightM: 2400,
                          routeVersion: 1)
        r.vehicle = TC.RideIn.Vehicle(tripId: vehicle, line: line, kind: .bus, headsign: "C", title: "Bus " + line, how: "gps")
        return r
    }

    /// The F10 shape: bus 1 with no live time and no own GPS at its timetable time (a + 780); you got off at a + 562,
    /// 50 m from its stop; bus 8 later.
    private static func f10(t: Double, metres: Double? = 50, moving: String? = nil) -> TC.ChangeIn {
        let sched: Double = a + 780
        var p = TC.ChangeIn.Ride(key: key, line: "1", kind: .bus, from: TC.ChangeIn.Stop(name: "Stop B", key: "stop:b"),
                                 depSched: sched, arrSched: sched + 420, callsAtLegEnd: true)
        p.trip = "T1"
        let o = TC.ChangeIn.Ride(key: "T8|1797001500|stop:b", line: "8", kind: .bus,
                                 from: TC.ChangeIn.Stop(name: "Stop B", key: "stop:b"), depSched: a + 1500,
                                 arrSched: a + 2100, callsAtLegEnd: true)
        var c = TC.ChangeIn(t: t, tz: 3600, nextLeg: 1, legCount: 2, arrive: TC.ChangeIn.Arrive(at: a + 562, off: true),
                            planned: p, options: [o], walkS: 60)
        c.you = TC.ChangeIn.You(metresToStop: metres, movingToward: false, movingWithKey: moving)
        c.walk = TC.WalkIn(plannerSpeedMps: 1.2)
        return c
    }

    private static func lines(_ st: TC.Step) -> [String] {
        st.effects.compactMap { (e: TC.Effect) -> String? in
            if case .log(_, let l) = e { return l }
            return nil
        }
    }

    private static func hasOutcome(_ st: TC.Step) -> Bool {
        st.effects.contains { (e: TC.Effect) -> Bool in
            if case .outcome = e { return true }
            return false
        }
    }

    /// F10 (DoD): look out until its time and 180 s; the choices hold bus 1 ("Yours"); once moving with it, made, never
    /// maybe; no violations.
    func test_engineF10() {
        var s = TC.State()
        let sched: Double = Self.a + 780
        _ = TC.step(&s, .ride(Self.ride(t: Self.a + 562)))
        let early: TC.Step = TC.step(&s, .change(Self.f10(t: sched - 120)))
        XCTAssertEqual(early.frame.change?.call, TC.Change.pending)
        XCTAssertEqual(early.frame.change?.choices?.first(where: { $0.yours })?.key, Self.key, "bus 1 is yours")
        let look: TC.Step = TC.step(&s, .change(Self.f10(t: sched + 60)))
        XCTAssertEqual(look.frame.change?.call, TC.Change.lookOut)
        XCTAssertEqual(look.violations, [])
        XCTAssertEqual(TC.step(&s, .clock(t: sched + 180, tz: 3600)).frame.change?.call, TC.Change.lookOut)
        let maybe: TC.Step = TC.step(&s, .clock(t: sched + 200, tz: 3600))
        XCTAssertEqual(maybe.frame.change?.call, TC.Change.maybe)
        XCTAssertEqual(maybe.frame.change?.choices?.first(where: { $0.yours })?.key, Self.key, "may be late: still yours")
        let made: TC.Step = TC.step(&s, .change(Self.f10(t: sched + 210, moving: Self.key)))
        XCTAssertEqual(made.frame.change?.call, TC.Change.made)
        XCTAssertEqual(made.frame.change?.aboard, true)
        XCTAssertEqual(made.frame.change?.choices, [])
        XCTAssertEqual(made.frame.change?.instead, [])
        XCTAssertEqual(made.violations, [])
        XCTAssertTrue(Self.lines(made).contains { $0.hasPrefix("ride change · 1→2 bus 1 ") && $0.hasSuffix(" · maybe → made") })
    }

    /// A fresh miss on the way is "maybe" for a minute first (the engine's hold, one per ride), then missed.
    func test_engineHoldsAMissAMinute() {
        var s = TC.State()
        let off: Double = Self.a + 900
        _ = TC.step(&s, .ride(Self.ride(t: Self.a + 600)))
        var c: TC.ChangeIn = Self.f10(t: Self.a + 600)
        c.arrive = TC.ChangeIn.Arrive(at: off, off: false, gpsAgeS: 10)
        c.walkS = 240
        c.you = TC.ChangeIn.You()
        c.planned?.depSched = off + 60
        c.planned?.depTimes = [TC.TimeIn(owner: Self.key, stopKey: "stop:b", at: off + 60, scheduled: off + 60, kind: .dep,
                                         source: .ovapi, asOf: Self.a + 600)]
        let first: TC.Step = TC.step(&s, .change(c))
        XCTAssertEqual(first.frame.change?.fresh, true)
        XCTAssertEqual(first.frame.change?.call, TC.Change.maybe, "held")
        XCTAssertEqual(TC.step(&s, .clock(t: Self.a + 659, tz: 3600)).frame.change?.call, TC.Change.maybe)
        let told: TC.Step = TC.step(&s, .clock(t: Self.a + 660, tz: 3600))
        XCTAssertEqual(told.frame.change?.call, TC.Change.missed)
        XCTAssertEqual(told.frame.change?.reason, TC.Change.onTheWay)
    }

    /// change-22, logs-11: once leg 2 runs on bus 1, the outcome is told once (an effect and a log line) and the change
    /// is over: no change section on the new leg.
    func test_engineOutcome() {
        var s = TC.State()
        _ = TC.step(&s, .ride(Self.ride(t: Self.a + 562)))
        _ = TC.step(&s, .change(Self.f10(t: Self.a + 700)))
        let on: TC.Step = TC.step(&s, .ride(Self.ride(t: Self.a + 800, legNo: 1, vehicle: "T1", line: "1")))
        let told: TC.Effect = .outcome(toLeg: 2, outcome: TC.Change.made, plannedKey: Self.key, boardedKey: Self.key)
        XCTAssertTrue(on.effects.contains(told))
        XCTAssertTrue(Self.lines(on).contains("ride change · outcome made · 1→2 bus 1"))
        XCTAssertNil(on.frame.change)
        XCTAssertNil(s.change.last)
        let again: TC.Step = TC.step(&s, .ride(Self.ride(t: Self.a + 830, legNo: 1, vehicle: "T1", line: "1")))
        XCTAssertFalse(Self.hasOutcome(again), "told once")
    }

    // MARK: the host's pure parts

    /// The guide follows the core's call (held by the core): pending and made fine, cancelled missed.
    func test_guideCallFromTheCore() {
        XCTAssertEqual(MissCall.core(TC.Change.pending), .fine)
        XCTAssertEqual(MissCall.core(TC.Change.made), .fine)
        XCTAssertEqual(MissCall.core(TC.Change.tight), .tight)
        XCTAssertEqual(MissCall.core(TC.Change.lookOut), .lookOut)
        XCTAssertEqual(MissCall.core(TC.Change.maybe), .maybe)
        XCTAssertEqual(MissCall.core(TC.Change.missed), .missed)
        XCTAssertEqual(MissCall.core(TC.Change.cancelled), .missed)
        XCTAssertNil(MissCall.core("fine"))
    }

    private static func option(_ id: String, dep: Double, arr: Double, cancelled: Bool = false) -> ChangeChoices.Option {
        ChangeChoices.Option(tripId: id, line: id, letter: "", stop: "Stop B", departure: dep, scheduled: dep, live: false,
                             cancelled: cancelled, arrival: arr, walk: 120)
    }

    /// change-5, logs-9: the board keeps yours while the core keeps it in its choices, where it gets there; never a
    /// cancelled one; nothing past the window.
    func test_choicesKeepYours() {
        let now: Double = Self.a
        let opts: [ChangeChoices.Option] = [Self.option("1", dep: now + 60, arr: now + 600),
                                            Self.option("8", dep: now + 300, arr: now + 900),
                                            Self.option("5", dep: now + 400, arr: now + 700),
                                            Self.option("far", dep: now + 11_000, arr: now + 11_600)]
        let ahead: Double = Double(TC.Change.windowAhead)
        let plain = ChangeChoices.keepingYours(opts, now: now, ahead: ahead, yoursKey: "1", keep: false)
        XCTAssertEqual(plain.map(\.tripId), ["5", "8"])
        let kept = ChangeChoices.keepingYours(opts, now: now, ahead: ahead, yoursKey: "1", keep: true)
        XCTAssertEqual(kept.map(\.tripId), ["1", "5", "8"])
        var gone: [ChangeChoices.Option] = opts
        gone[0] = Self.option("1", dep: now + 60, arr: now + 600, cancelled: true)
        let none = ChangeChoices.keepingYours(gone, now: now, ahead: ahead, yoursKey: "1", keep: true)
        XCTAssertEqual(none.map(\.tripId), ["5", "8"])
    }

    /// change-22, logs-11: the change odds count made and missed only (`noteBoarding` and the engine share the rule).
    func test_outcomeByKeys() {
        func o(_ b: String?, switched: Bool = false, byHand: Bool = false, dep: Int? = 1000) -> String? {
            TC.Change.outcome(plannedKey: "T1", boardedKey: b, switched: switched, byHand: byHand, boardedDep: dep,
                              plannedDep: 1000)
        }
        XCTAssertEqual(o("T1"), TC.Change.made)
        XCTAssertEqual(o("T1", byHand: true), TC.Change.made)
        XCTAssertEqual(o("T8", dep: 1060), TC.Change.made, "within a minute of the planned one")
        XCTAssertEqual(o("T8", dep: 1061), TC.Change.missed)
        XCTAssertEqual(o("T8", byHand: true), TC.Change.tookAnother)
        XCTAssertEqual(o("T1", switched: true), TC.Change.tookAnother)
        XCTAssertNil(o("T8", dep: nil))
        XCTAssertNil(o(nil))
    }

    /// The next ride's tab words for a call that isn't counted down (parity with Android).
    func test_nextTabWords() {
        var l = RideTabs.LegIn(train: false, line: "1", name: "Bus 1", from: "Stop B", to: "Stop C")
        let words: [(String, RideTabs.Tone)] = [(RideTabs.missedWord, .warn), (RideTabs.maybeWord, .warn),
                                                (RideTabs.lookOutWord, .warn), (RideTabs.madeWord, .ok)]
        for (word, tone) in words {
            l.shown = RideTabs.Shown(delay: nil, label: word)
            let s = RideTabs.state(l, index: 1, current: 0)
            XCTAssertEqual(s.text, word)
            XCTAssertEqual(s.tone, tone, word)
        }
        l.shown = RideTabs.Shown(delay: 0, label: "on time")
        XCTAssertEqual(RideTabs.state(l, index: 1, current: 0).text, "on time")
    }

    // MARK: the S3b review

    private static func date(_ t: Double) -> Date { Date(timeIntervalSince1970: t) }

    private static func clock(_ d: Date) -> String { TC.Num.hhmm(d.timeIntervalSince1970, 3600) }

    private static func bus(_ id: String, _ line: String, _ t: Double, walk: Int = 1) -> ChangeGuide.Ride {
        ChangeGuide.Ride(tripId: id, line: line, isTrain: false, departure: date(t), walk: walk)
    }

    /// Review (high, change-8, logs-7): F10, you board bus 1 three and a half minutes after its time while the leg has not
    /// moved on: the core calls made. The guide said "It leaves before you’re there" in orange (its countdown ran on the
    /// ride you were on); now it says the core's words, with no minutes, no orange, no Switch.
    func test_madeGuideHasNoCountdown() throws {
        var s = TC.State()
        let sched: Double = Self.a + 780
        _ = TC.step(&s, .ride(Self.ride(t: Self.a + 562)))
        let st: TC.Step = TC.step(&s, .change(Self.f10(t: sched + 210, moving: Self.key)))
        let c: TC.ChangeFrame = try XCTUnwrap(st.frame.change)
        XCTAssertEqual(c.call, TC.Change.made)
        XCTAssertEqual(c.canSwitch, false)
        let bus1: ChangeGuide.Ride = Self.bus(Self.key, "1", sched)
        let now: Date = Self.date(sched + 210)
        let before = ChangeGuide.guide(arrive: Self.date(Self.a + 562), arrivePlatform: nil, fromTrain: false, grade: nil,
                                       next: bus1, later: [], learned: nil, now: now, hhmm: Self.clock, atChange: true,
                                       call: MissCall.core(c.call), framed: true)
        XCTAssertEqual(before.countdown, "It leaves before you’re there", "the old path: a countdown on the ride you're on")
        XCTAssertTrue(before.tight)
        let said: String = try XCTUnwrap(TC.Change.words(c))
        let g: ChangeGuide.Guide = ChangeGuide.made(next: bus1, words: said)
        XCTAssertEqual(g.countdown, "On the bus 1")
        XCTAssertFalse(g.countdown.contains("leaves before"))
        XCTAssertFalse(g.countdown.contains("min"))
        XCTAssertFalse(g.tight)
        XCTAssertFalse(g.missed)
        XCTAssertNil(g.missText)
        XCTAssertNil(g.note)
        XCTAssertEqual(g.call, .fine)
        XCTAssertEqual(g.target.tripId, Self.key, "the screens' guide stays on the frame's ride (frameGuide)")
        XCTAssertFalse(ChangeGuide.switchable(g, coreSwitch: c.canSwitch))
    }

    /// Review (medium, change-7): at the change bus 1 has no live time and its time has passed by more than 3 min, you
    /// 180 m from its stop: the core calls maybe with bus 8 instead and offers the Switch (the lock screen names bus 8).
    /// The ride screen now says the same words and offers the Switch onto bus 8, without calling the miss told.
    func test_maybeOffersTheSwitch() throws {
        let sched: Double = Self.a + 780
        let t: Double = sched + 200
        let c: TC.ChangeFrame = try XCTUnwrap(TC.Change.called(t, Self.f10(t: t, metres: 180),
                                                               side: TC.Change.RideSide(legNo: 1)).frame)
        XCTAssertEqual(c.call, TC.Change.maybe)
        XCTAssertEqual(c.canSwitch, true)
        let first: TC.ChangeFrame.Row = try XCTUnwrap(c.instead.first)
        XCTAssertEqual(first.line, "8")
        let words: String = try XCTUnwrap(TC.Change.words(c))
        XCTAssertEqual(words, "May have missed the bus 1 · take bus 8 at " + Self.clock(Self.date(Double(first.dep.at))))
        let bus1: ChangeGuide.Ride = Self.bus(Self.key, "1", sched)
        let bus8: ChangeGuide.Ride = Self.bus(first.key, "8", Double(first.dep.at))
        let g = ChangeGuide.guide(arrive: Self.date(Self.a + 562), arrivePlatform: nil, fromTrain: false, grade: nil, next: bus1,
                                  later: [bus8], learned: nil, now: Self.date(t), hhmm: Self.clock, atChange: true,
                                  call: MissCall.core(c.call), framed: true)
        XCTAssertEqual(g.countdown, "May have left")
        XCTAssertFalse(ChangeGuide.switchable(g, coreSwitch: c.canSwitch), "before: no ride instead, no Switch")
        let m: ChangeGuide.Guide = ChangeGuide.maybe(g, planned: bus1, instead: bus8, canSwitch: c.canSwitch == true, words: words)
        XCTAssertEqual(m.target.tripId, first.key, "the Switch goes to the core's first ride instead")
        XCTAssertEqual(m.planned?.tripId, Self.key)
        XCTAssertEqual(m.missText, words, "the lock screen's words")
        XCTAssertEqual(m.countdown, "May have left")
        XCTAssertEqual(m.note, "Look out for it")
        XCTAssertEqual(m.call, .maybe)
        XCTAssertFalse(m.missed, "maybe is not a told miss")
        XCTAssertTrue(ChangeGuide.switchable(m, coreSwitch: c.canSwitch))
        XCTAssertEqual(ChangeGuide.maybe(g, planned: bus1, instead: bus8, canSwitch: false, words: words), g, "no core Switch")
        XCTAssertEqual(ChangeGuide.maybe(g, planned: bus1, instead: nil, canSwitch: true, words: words), g, "no ride instead")
    }

    /// Review (medium, change-22): you tapped Switch onto bus 8 (the route now plans bus 8 for leg 2) and board it. The
    /// core was not told, so its outcome said made; now the snapshot says it was chosen and the outcome is took another,
    /// as `noteBoarding` logs it. Without a Switch the same boarding is made.
    func test_switchThenBoardTookAnother() throws {
        let k8: String = "T8|1797001500|stop:b"
        var c: TC.ChangeIn = Self.f10(t: Self.a + 900)
        var p8 = TC.ChangeIn.Ride(key: k8, line: "8", kind: .bus, from: TC.ChangeIn.Stop(name: "Stop B", key: "stop:b"),
                                  depSched: Self.a + 1500, arrSched: Self.a + 2100, callsAtLegEnd: true)
        var copy: TC.ChangeIn.Ride = p8
        p8.trip = "T8"
        copy.depTimes = [TC.TimeIn(owner: k8, stopKey: "stop:b", at: Self.a + 1500, scheduled: Self.a + 1500, kind: .dep,
                                   source: .transitous, asOf: nil)]
        c.planned = p8
        c.options = [copy]
        let sw: TC.ChangeIn = TravelSnap.switched(c, switchedLeg: 1, switchedKey: k8)
        XCTAssertEqual(sw.switchedTo, k8)
        XCTAssertEqual(sw.options.map(\.key), [], "the planned ride keeps its own times and GPS read")
        func board(_ ci: TC.ChangeIn) -> TC.Step {
            var s = TC.State()
            _ = TC.step(&s, .ride(Self.ride(t: Self.a + 562)))
            _ = TC.step(&s, .change(ci))
            return TC.step(&s, .ride(Self.ride(t: Self.a + 1510, legNo: 1, vehicle: "T8", line: "8")))
        }
        let took: TC.Step = board(sw)
        XCTAssertTrue(took.effects.contains(.outcome(toLeg: 2, outcome: TC.Change.tookAnother, plannedKey: k8, boardedKey: k8)))
        XCTAssertTrue(Self.lines(took).contains("ride change · outcome tookAnother · 1→2 bus 8"))
        XCTAssertFalse(Self.lines(took).contains { $0.hasPrefix("ride change · outcome made") })
        let made: TC.Step = board(c)
        XCTAssertTrue(made.effects.contains(.outcome(toLeg: 2, outcome: TC.Change.made, plannedKey: k8, boardedKey: k8)))
        // only the Switch's own leg and ride; a pick at the change (Faster) is sent as switchedTo already
        XCTAssertEqual(TravelSnap.switched(c, switchedLeg: 2, switchedKey: k8), c)
        XCTAssertEqual(TravelSnap.switched(c, switchedLeg: 1, switchedKey: Self.key), c)
        XCTAssertEqual(TravelSnap.switched(c, switchedLeg: nil, switchedKey: nil), c)
        var picked: TC.ChangeIn = c
        picked.switchedTo = "T5|1797001200|stop:b"
        XCTAssertEqual(TravelSnap.switched(picked, switchedLeg: 1, switchedKey: k8), picked)
    }

    /// Review (high, change-6..8 words): a ride you reach too late, or one that left, exists: it is never "No X soon".
    /// The probe: you are in at +60 s (fresh), bus 9 leaves at +150 s, the walk is 4 min: missed on the way.
    func test_missedWordsByReason() throws {
        let t: Double = Self.a
        let k9: String = "T9|1797000150|stop:b"
        let p9 = TC.ChangeIn.Ride(key: k9, line: "9", kind: .bus, from: TC.ChangeIn.Stop(name: "Stop B", key: "stop:b"),
                                  depSched: t + 150,
                                  depTimes: [TC.TimeIn(owner: k9, stopKey: "stop:b", at: t + 150, scheduled: t + 150, kind: .dep,
                                                       source: .ovapi, asOf: t - 30)],
                                  arrSched: t + 900, callsAtLegEnd: true)
        let o8 = TC.ChangeIn.Ride(key: "T8|1797000600|stop:b", line: "8", kind: .bus,
                                  from: TC.ChangeIn.Stop(name: "Stop B", key: "stop:b"), depSched: t + 600,
                                  arrSched: t + 1300, callsAtLegEnd: true)
        let c = TC.ChangeIn(t: t, tz: 3600, nextLeg: 1, legCount: 2, arrive: TC.ChangeIn.Arrive(at: t + 60, off: false, gpsAgeS: 10),
                            planned: p9, options: [o8], walkS: 240)
        var f: TC.ChangeFrame = try XCTUnwrap(TC.Change.called(t, c, side: TC.Change.RideSide(legNo: 1)).frame)
        XCTAssertEqual(f.call, TC.Change.missed)
        XCTAssertEqual(f.reason, TC.Change.onTheWay)
        let take: String = " · take bus 8 at " + Self.clock(Self.date(t + 600))
        XCTAssertEqual(TC.Change.words(f), "You’ll miss the bus 9" + take)
        f.reason = TC.Change.left
        XCTAssertEqual(TC.Change.words(f), "Missed the bus 9" + take)
        XCTAssertTrue(ChangeGuide.coreGone(f))
        f.reason = TC.Change.gone
        XCTAssertEqual(TC.Change.words(f), "Missed the bus 9" + take)
        XCTAssertTrue(ChangeGuide.coreGone(f))
        f.reason = TC.Change.outside
        XCTAssertEqual(TC.Change.words(f), "No bus 9 soon" + take, "only another day's ride is 'not soon'")
        XCTAssertFalse(ChangeGuide.coreGone(f))
        f.ride.dep?.at = f.anchor - 600
        XCTAssertEqual(TC.Change.words(f), "Missed the bus 9" + take)
        f.instead = []
        f.reason = TC.Change.onTheWay
        XCTAssertEqual(TC.Change.words(f), "You’ll miss the bus 9")
        XCTAssertFalse(ChangeGuide.coreGone(f))
        // the ride screen's guide says a ride that left the same way: "Missed the …", never "You’ll miss the …"
        let p: ChangeGuide.Ride = Self.bus(k9, "9", t + 150)
        let i: ChangeGuide.Ride = Self.bus("T8", "8", t + 600)
        let at: (Date) -> String = { d in "t+\(Int(d.timeIntervalSince1970 - t))" }
        XCTAssertEqual(ChangeGuide.missWords(planned: p, instead: i, hhmm: at, gone: true),
                       "Missed the t+150 bus 9 · next: bus 8 at t+600")
        XCTAssertEqual(ChangeGuide.missWords(planned: p, instead: nil, hhmm: at, gone: true), "Missed the t+150 bus 9")
        XCTAssertEqual(ChangeGuide.missWords(planned: p, instead: i, hhmm: at),
                       "You’ll miss the t+150 bus 9 · next: bus 8 at t+600")
    }
}
