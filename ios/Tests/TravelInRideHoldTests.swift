import XCTest

/// S2b fix (review blocker): the core makes one start per decision, so once it has started a key (a start by hand, rule
/// 10's start of the next leg's planned ride with no vehicle) its next look on that key decides "start" again with no
/// second `startRide`. The in-ride host (TripManager's detect loop, its timetable look, the held next leg, the next leg
/// found on board) used to start only on a `startRide` effect, so after "I'm on it" or "Start next leg" with no vehicle
/// yet it never took the bus or train its detect look found (no live vehicle, the map and Live Activity not following
/// it, the matcher polling all leg). `GatePick.rideStart` counts the start the frame holds for the look, as Android's
/// `RideService.runRide`. Each case runs the real events through `TC.step` and reads what the host reads.
/// Also the review's medium and lows: rule 7's `nearStop` as Android has it, `byHand` on an infinite distance and the
/// pick before the hand in one event, the in-ride loud ask's words, and the map's starts through the gate.
final class TravelInRideHoldTests: XCTestCase {
    private typealias C = TC.LookIn.Candidate

    /// The planned 305 (keys are placeholders).
    private let planned = "305-0001"

    /// The detect look's row for a match by its live times (`StartLook.candidate`: on your road, not near a stop).
    private func live(_ key: String, line: String = "305", cost: Double = 12, planned: Bool = false) -> C {
        C(key: key, line: line, kind: .bus, evidence: .live, costS: cost, onYourRoad: true, planned: planned,
          callsAtTarget: .yes, source: "transitous")
    }

    /// `rideLook`'s planned row by its timetable (the timetable look, rule 10).
    private func timetable(_ key: String, line: String = "305") -> C {
        C(key: key, line: line, kind: .bus, evidence: .timetable, onYourRoad: true, planned: true, callsAtTarget: .yes,
          source: "transitous")
    }

    /// An in-ride look as `TripManager.rideLook` builds it: ready, the in-ride rule's pick, at bus speed.
    private func rideLook(_ t: Double, _ cs: [C], place: String = "detect", pick: String?, allowed: Bool = false) -> TC.LookIn {
        TC.LookIn(t: t, place: place, movingMps: 9, movingS: 60, ready: true, timetableAllowed: allowed, candidates: cs,
                  pick: pick)
    }

    /// What the host read before the fix: the first `startRide` effect only ("" being the frame's key).
    private func effectOnly(_ r: TC.Step) -> String? {
        for e in r.effects {
            if case .startRide(let k, _, _) = e { return k.isEmpty ? r.frame.start?.key : k }
        }
        return nil
    }

    private func starts(_ r: TC.Step) -> [String] {
        r.effects.compactMap { e in
            if case .startRide(let k, _, _) = e { return k }
            return nil
        }
    }

    // MARK: the blocker

    /// (a) Morning at the stop: Go's board look sees the planned 305 (not ready yet), you tap "I'm on it" (near the
    /// stop, so it starts at once); the leg begins with no vehicle, and the ride's detect look finds that 305.
    func test_handStartThenDetectTakesTheVehicle() throws {
        var s = TC.State()
        _ = TC.step(&s, .look(TC.LookIn(t: 0, place: "board", candidates: [live(planned, planned: true)])))
        let hand = TC.UserIn.Hand(key: planned, line: "305", near: false, metresToStop: 40)
        let h = TC.step(&s, .user(TC.UserIn(t: 5, hand: hand)))
        XCTAssertEqual(starts(h), [planned], "the tap starts the trip")
        XCTAssertEqual(h.violations, [])
        let l = rideLook(20, [live(planned, planned: true), live("306-0002", line: "306", cost: 40)], pick: planned)
        let r = TC.step(&s, .look(l))
        XCTAssertEqual(r.violations, [])
        // the core keeps one start per decision (test_handIsThePick): no second effect
        XCTAssertTrue(starts(r).isEmpty)
        XCTAssertNil(effectOnly(r), "the effect alone never named it: the detect loop sat there all leg")
        XCTAssertEqual(r.frame.start?.decision, .start)
        XCTAssertEqual(r.frame.start?.place, "detect")
        // the fix: the start the frame holds for this look is the ride's vehicle
        XCTAssertEqual(GatePick.rideStart(r.effects, frame: r.frame.start, look: l), planned)
        // the host tells the gate it took it; the next look holds it the same way
        XCTAssertEqual(TC.step(&s, .startResult(TC.StartResultIn(t: 21, key: planned))).violations, [])
        let l2 = rideLook(28, l.candidates, pick: planned)
        let r2 = TC.step(&s, .look(l2))
        XCTAssertEqual(GatePick.rideStart(r2.effects, frame: r2.frame.start, look: l2), planned)
    }

    /// (b) At a change: "Start next leg" by hand (`nextLegByHand`: near, a ride runs) with no vehicle yet; the next leg's
    /// detect look finds the planned bus by its live times, or only its timetable (the timetable look).
    func test_nextLegByHandThenDetect() {
        var s = TC.State()
        let h = TC.step(&s, .user(TC.UserIn(t: 0, hand: TC.UserIn.Hand(key: planned, line: "305", near: true))))
        XCTAssertEqual(starts(h), [planned])
        // the timetable look (`rideGate`, the planned row alone)
        let tl = rideLook(15, [timetable(planned)], pick: planned, allowed: true)
        let tr = TC.step(&s, .look(tl))
        XCTAssertEqual(tr.violations, [])
        XCTAssertNil(effectOnly(tr))
        XCTAssertEqual(GatePick.rideStart(tr.effects, frame: tr.frame.start, look: tl), planned)
        // the matcher's look with it by its live times
        let ml = rideLook(22, [live(planned, planned: true)], pick: planned)
        let mr = TC.step(&s, .look(ml))
        XCTAssertEqual(mr.violations, [])
        XCTAssertNil(effectOnly(mr))
        XCTAssertEqual(GatePick.rideStart(mr.effects, frame: mr.frame.start, look: ml), planned)
    }

    /// Rule 10: the next leg's planned ride by its timetable starts with no vehicle key (the next leg begins on the planned
    /// road); the next leg's detect look then sees it live: the latched evidence start holds it.
    func test_vehiclelessStartThenDetect() {
        var s = TC.State()
        let nl = rideLook(0, [timetable(planned)], place: "nextLeg", pick: planned, allowed: true)
        let n = TC.step(&s, .look(nl))
        XCTAssertEqual(starts(n), [""])
        XCTAssertEqual(GatePick.rideStart(n.effects, frame: n.frame.start, look: nl), planned, "\"\" is the planned ride")
        _ = TC.step(&s, .startResult(TC.StartResultIn(t: 1, key: planned)))
        let dl = rideLook(9, [live(planned, planned: true)], pick: planned)
        let d = TC.step(&s, .look(dl))
        XCTAssertEqual(d.violations, [])
        XCTAssertTrue(starts(d).isEmpty)
        XCTAssertNil(effectOnly(d))
        XCTAssertEqual(GatePick.rideStart(d.effects, frame: d.frame.start, look: dl), planned)
    }

    /// The held start counts only for this look: its place, a start (never an ask, a wait or a refusal), on one of its
    /// rows. A start the gate has not made before is its effect, as before.
    func test_heldStartOnlyForThisLook() {
        var st = TC.StartFrame(place: "detect", best: planned, level: 2, tie: [], looks: 1, decision: .start, key: planned,
                               why: "picked", ask: nil)
        let l = rideLook(0, [live(planned)], pick: planned)
        XCTAssertEqual(GatePick.heldStart(st, look: l), planned)
        XCTAssertNil(GatePick.heldStart(nil, look: l))
        XCTAssertNil(GatePick.heldStart(st, look: rideLook(0, [live(planned)], place: "nextLeg", pick: planned)), "another place")
        XCTAssertNil(GatePick.heldStart(st, look: rideLook(0, [live("306-0002", line: "306")], pick: nil)), "not a row")
        st.place = "hand"
        XCTAssertNil(GatePick.heldStart(st, look: l), "the hand step's own frame is no look's")
        st.place = "detect"
        for d in [TC.StartFrame.Decision.ask, .wait, .refuse] {
            st.decision = d
            XCTAssertNil(GatePick.heldStart(st, look: l), d.rawValue)
        }
        st.decision = .start
        st.key = ""
        XCTAssertNil(GatePick.heldStart(st, look: l))
        // an effect wins: a new start names its key ("" the frame's)
        st.key = planned
        let fx: [TC.Effect] = [.startRide(vehicleKey: "306-0002", why: "E2", allowLongWayRefusal: false)]
        XCTAssertEqual(GatePick.rideStart(fx, frame: st, look: l), "306-0002")
        let none: [TC.Effect] = [.startRide(vehicleKey: "", why: "next leg by its timetable", allowLongWayRefusal: false)]
        XCTAssertEqual(GatePick.rideStart(none, frame: st, look: l), planned)
        XCTAssertNil(GatePick.rideStart([], frame: nil, look: l))
    }

    /// The hold never starts what the gate did not decide: a tie asked ("Which one?") or nothing fitting names no start,
    /// and once the picked row is gone the pick ends (a fresh run decides again).
    func test_heldNeverOverridesTheGate() {
        var s = TC.State()
        _ = TC.step(&s, .user(TC.UserIn(t: 0, hand: TC.UserIn.Hand(key: planned, line: "305", near: true))))
        // nothing fits on this look: a wait, no start held
        let none = rideLook(7, [], pick: nil)
        let n = TC.step(&s, .look(none))
        XCTAssertEqual(n.frame.start?.decision, .wait)
        XCTAssertNil(GatePick.rideStart(n.effects, frame: n.frame.start, look: none))
        // two others tie, the picked one not among them: an ask, no start held
        let tie = rideLook(14, [live("157-0003", line: "157", cost: 10), live("158-0004", line: "158", cost: 12)], pick: nil)
        let t = TC.step(&s, .look(tie))
        XCTAssertEqual(t.frame.start?.decision, .ask)
        XCTAssertNil(GatePick.rideStart(t.effects, frame: t.frame.start, look: tie))
        XCTAssertNil(s.start.picked)
    }

    /// The host reads every in-ride start through the held start (`StartLook.startedRide(fx, look:)` →
    /// `GatePick.rideStart`): the detect loop, the timetable and planned-road looks (`rideGate`) and the next leg found on
    /// board; no effect-only read is left.
    func test_hostReadsTheHeldStart() throws {
        let tm = try TravelFiles.source("ios/App/TripManager.swift")
        for decl in ["private func startDetecting\\(", "private func rideGate\\(", "private func boardedPlannedNext\\("] {
            let body = try XCTUnwrap(try SourceScan.body(tm, decl), decl)
            XCTAssertNotNil(try SourceScan.finds("StartLook\\.startedRide\\(fx, look: look\\)", body), decl)
        }
        let code = SourceScan.code(tm)
        XCTAssertNil(try SourceScan.finds("StartLook\\.started\\(", code))
        XCTAssertNil(try SourceScan.finds("startedRide\\(fx\\)", code))
        let sl = try TravelFiles.source("ios/App/StartLook.swift")
        let ride = try XCTUnwrap(try SourceScan.body(sl, "static func startedRide\\("))
        XCTAssertNotNil(try SourceScan.finds("GatePick\\.rideStart\\(fx, frame: TravelHost\\.shared\\.frame\\.start, look: look\\)", ride))
    }

    // MARK: rule 7's nearStop (review medium): as Android's `StartLook.nearStop`

    func test_nearStop() {
        let own = C(key: "5-0005", line: "5", kind: .bus, evidence: .gps, costS: 4, gpsAgeS: 10, movesWithYou: true, onYourRoad: true)
        XCTAssertTrue(GatePick.nearStop(own, toStop: nil), "its own GPS with you: at your stop wherever the stop is")
        XCTAssertTrue(GatePick.nearStop(own, toStop: 2400))
        let byLive = live(planned)
        XCTAssertTrue(GatePick.nearStop(byLive, toStop: 300))
        XCTAssertTrue(GatePick.nearStop(byLive, toStop: 0))
        XCTAssertFalse(GatePick.nearStop(byLive, toStop: 300.5))
        XCTAssertFalse(GatePick.nearStop(byLive, toStop: 1000), "1 km out is not at the stop (it was, under 1500 m)")
        XCTAssertFalse(GatePick.nearStop(byLive, toStop: nil))
        XCTAssertFalse(GatePick.nearStop(byLive, toStop: .infinity))
        XCTAssertFalse(GatePick.nearStop(byLive, toStop: -1))
        var stale = own
        stale.movesWithYou = false
        XCTAssertFalse(GatePick.nearStop(stale, toStop: 2400), "a GPS position that does not move with you is not")
        XCTAssertEqual(BoardAsk.gateNearStop, 300)
        XCTAssertEqual(BoardAsk.stopNear, 1500, "the dock's asking radius stays")
    }

    /// The review's two looks: walking 1 km from the stop with the 305 fitting by its live times names no boarding
    /// vehicle; on bus 5 by its own GPS far past the first stop names it.
    func test_boardingVehicleByNearStop() throws {
        let walking = GatePick.withNearStop([live(planned, planned: true)], toStop: 1000)
        XCTAssertEqual(walking.map(\.nearStop), [false])
        XCTAssertNil(TC.Start.boardingVehicle(TC.LookIn(t: 0, place: "board", candidates: walking)))
        let atStop = GatePick.withNearStop([live(planned, planned: true)], toStop: 120)
        XCTAssertEqual(TC.Start.boardingVehicle(TC.LookIn(t: 0, place: "board", candidates: atStop))?.key, planned)
        let own = C(key: "5-0005", line: "5", kind: .bus, evidence: .gps, costS: 4, gpsAgeS: 10, movesWithYou: true, onYourRoad: true)
        let riding = GatePick.withNearStop([own], toStop: 2400)
        XCTAssertEqual(TC.Start.boardingVehicle(TC.LookIn(t: 0, place: "board", movingMps: 9, movingS: 60, candidates: riding)),
                       TC.Boarding(key: "5-0005", line: "5", kind: .bus, level: 3))
        // Go's looks set it this way (the stand look keeps "near": you stood with it at its stop)
        let go: String = SourceScan.code(try TravelFiles.source("ios/App/Go.swift"))
        XCTAssertNotNil(try SourceScan.finds("GatePick\\.withNearStop\\(", go))
        XCTAssertNotNil(try SourceScan.finds("g\\.nearStop = GatePick\\.nearStop\\(g, toStop: toStop\\)", go))
        XCTAssertNil(try SourceScan.finds("BoardAsk\\.stopNear", go))
    }

    // MARK: lows

    /// Rule 8 as Android reads it: an infinite distance is more than 1000 m; nil (not known) and NaN never ask.
    func test_byHandFarAsAndroid() {
        XCTAssertEqual(TC.Start.byHand(near: false, metresToStop: .infinity), .farStart)
        XCTAssertEqual(TC.Start.byHand(near: false, metresToStop: 50_000), .farStart)
        XCTAssertEqual(TC.Start.byHand(near: false, metresToStop: nil), .start)
        XCTAssertEqual(TC.Start.byHand(near: false, metresToStop: .nan), .start)
        XCTAssertEqual(TC.Start.byHand(near: true, metresToStop: .infinity), .start)
    }

    /// A pick and a hand in one event (no host sends both): the pick, as Android's engine; no far-start check on it.
    func test_pickBeforeHandInOneEvent() {
        var s = TC.State()
        let two: [C] = [live("a-0001", cost: 10), live("b-0002", line: "157", cost: 12)]
        _ = TC.step(&s, .look(rideLook(0, two, place: "board", pick: nil)))
        let far = TC.UserIn.Hand(key: "b-0002", line: "157", near: false, metresToStop: 5000)
        let r = TC.step(&s, .user(TC.UserIn(t: 2, pick: "a-0001", hand: far)))
        XCTAssertEqual(starts(r), ["a-0001"])
        XCTAssertEqual(r.frame.start?.why, "picked")
        XCTAssertEqual(r.violations, [])
        XCTAssertFalse(s.start.farAsked.contains("b-0002"))
    }

    /// An in-ride loud ask points at the ride's list, not the map (no map tap answers it); the home's and the region's
    /// keep the map.
    func test_inRideLoudAskWords() throws {
        let tm = try TravelFiles.source("ios/App/TripManager.swift")
        for decl in ["private func startDetecting\\(", "private func rideGate\\("] {
            let body = try XCTUnwrap(try SourceScan.body(tm, decl), decl)
            XCTAssertNotNil(try SourceScan.finds("StartLook\\.tellLoud\\([^\\n]*inRide: true\\)", body), decl)
            XCTAssertNil(try SourceScan.finds("StartLook\\.tellLoud\\([a-z]+, [a-z]+\\)", body), decl)
        }
        let sl = try TravelFiles.source("ios/App/StartLook.swift")
        let r = try XCTUnwrap(try SourceScan.bodyRange(sl, "static func loudTap\\("))
        let words = SourceScan.slice(SourceScan.code(sl, keepStrings: true), r)
        XCTAssertTrue(words.contains("inRide ? \"Tap the one you’re on.\" : \"Tap the one you’re on on the map.\""), words)
    }

    /// "I'm on this one" on a vehicle on the home map (its card, its sheet) goes through the gate's `byHand` as the dock's
    /// rows; a way on that cannot be planned tells the gate it did not start.
    func test_mapStartsThroughTheGate() throws {
        let hm = try TravelFiles.source("ios/App/HomeMap.swift")
        let hand = try XCTUnwrap(try SourceScan.body(hm, "private func handOn\\("))
        XCTAssertNotNil(try SourceScan.finds("StartLook\\.byHand\\(key: target\\.tripId", hand))
        for decl in ["private func cardStart\\(", "private func onIt\\("] {
            let body = try XCTUnwrap(try SourceScan.body(hm, decl), decl)
            let direct = try NSRegularExpression(pattern: "return \\{ HomeActions\\.")
            XCTAssertEqual(direct.numberOfMatches(in: body, range: NSRange(body.startIndex..., in: body)), 0, decl)
            XCTAssertNotNil(try SourceScan.finds("handOn\\(target\\)", body), decl)
        }
        let loops = try TravelFiles.source("ios/App/HomeLoops.swift")
        let onBoard = try XCTUnwrap(try SourceScan.body(loops, "static func startOnBoardByHand\\("))
        XCTAssertNotNil(try SourceScan.finds("\\.startResult\\(TC\\.StartResultIn\\(", onBoard))
    }
}
