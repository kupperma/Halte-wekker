import XCTest

/// S6a host checks on iOS (SPEC 6 S6a): what the host hands the core around the dock, read from the app's sources and
/// run through `TC.step` (the test target never imports the app).
final class TravelS6aHostTests: XCTestCase {
    /// (S5 carry-over, plan-9, INV-22, INV-24) By train hands the core one trip, once: the door trip the planner made on
    /// the tapped train, when it docks (`PlannedDockStore.dockIfReady`: GoStore's `syncDock` with how `.byTrain`, or, for
    /// a train later than GoStore watches, one `byTrain` event). The tap itself (`take`) no longer tells the core: that
    /// was a second handoff with the train row's key, two `ride plan · by train` lines and the itinerary version + 2.
    func test_byTrainOneHandoff() throws {
        let src: String = SourceScan.code(try TravelFiles.source("ios/App/PlanByTrain.swift"), keepStrings: true)
        let take = try XCTUnwrap(try SourceScan.bodyRange(src, "func take\\(_ t: DoorTrip"), "take's body")
        XCTAssertNil(try SourceScan.finds("byTrain:", SourceScan.slice(src, take)), "take sends no byTrain")
        XCTAssertNil(try SourceScan.finds("TravelHost", SourceScan.slice(src, take)), "take tells the core nothing")
        let dock = try XCTUnwrap(try SourceScan.bodyRange(src, "func dockIfReady\\("), "dockIfReady's body")
        let body: String = SourceScan.slice(src, dock)
        XCTAssertNotNil(try SourceScan.finds("how: \\.byTrain", body), "GoStore docks it by train")
        XCTAssertNotNil(try SourceScan.finds("byTrain: door\\.tripIn", body), "a later train: the door trip, once")
        let sends: Int = try NSRegularExpression(pattern: "UserIn\\([^)]*byTrain:")
            .numberOfMatches(in: src, range: NSRange(src.startIndex..., in: src))
        XCTAssertEqual(sends, 1, "one byTrain event in the file")
        // and the core writes one line and one version for it
        var s = TC.State()
        let door = TC.DoorTripIn(rides: [TC.DoorTripIn.Ride(trip: "T306a", line: "306", from: "S1", dep: 1_797_000_600),
                                         TC.DoorTripIn.Ride(trip: "T-IC-A", line: "IC", from: "S2", dep: 1_797_002_400)])
        let r: TC.Step = TC.step(&s, .user(TC.UserIn(t: 1_797_000_000, byTrain: door, tz: 3600)))
        let lines: [String] = r.effects.compactMap { e in
            if case .log(_, let l) = e, l.hasPrefix("ride plan ·") { return l }
            return nil
        }
        XCTAssertEqual(lines.count, 1, "\(lines)")
        XCTAssertTrue(lines.first?.hasPrefix("ride plan · by train ") ?? false, "\(lines)")
        XCTAssertEqual(r.frame.itinerary?.version, 1)
        XCTAssertEqual(r.frame.dock?.tripKey, TC.Keys.tripKey(door))
    }

    // MARK: S6a review fixes (iOS host): what Fastest trip and the screens do with the dock machine

    private let dep: Double = 1_797_001_200

    private func trip(_ id: String = "T6a", dep: Double? = nil) -> TC.DoorTripIn {
        let d: Double = dep ?? self.dep
        return TC.DoorTripIn(rides: [TC.DoorTripIn.Ride(trip: id, line: "6", from: "stop:s", dep: d)], start: d - 300,
                             end: d + 1200)
    }

    private func taken(at t: Double) -> TC.State {
        var s = TC.State()
        _ = TC.step(&s, .user(TC.UserIn(t: t, take: trip(), tz: 3600)))
        return s
    }

    private func look(_ fixes: [TC.DockLookIn.Fix], toward: Bool = false, canWalk: Bool = false,
                      watching: Bool = true) -> TC.DockLookIn {
        TC.DockLookIn(fixes: fixes, movingToward: toward, watching: watching, canWalk: canWalk)
    }

    private func fix(_ metres: Double, acc: Double = 15, age: Double = 5) -> TC.DockLookIn.Fix {
        TC.DockLookIn.Fix(metres: metres, acc: acc, age: age)
    }

    private func goSource() throws -> String {
        SourceScan.code(try TravelFiles.source("ios/App/Go.swift"))
    }

    /// (review blocker, K10) The evening bus with no live time, you walking toward its stop, 250 m away 90 s past its
    /// time: Reach can still get you there by its time + 300 s at a brisk walk, so the machine says may be late (on the
    /// way: Walk to, not at the stop, the ring on the leave time). Fastest trip keeps it (`DockLook.stays`), where the old
    /// rule (`DueLeft` within 200 m, below 2.5 m/s) dropped it, docked the next bus and told "has left" two minutes on.
    /// (400 m at +90 s is out of reach by the spec's 1.7 m/s x 1.3: 306 s > 210 s, so Reach says left there by design.)
    func test_k10LateNoLiveStaysDocked() throws {
        var s = taken(at: dep - 900)
        _ = TC.step(&s, .dock(TC.DockIn(t: dep - 60, tz: 3600, answer: false, look: look([fix(600)], canWalk: true))))
        let r: TC.Step = TC.step(&s, .dock(TC.DockIn(t: dep + 90, tz: 3600, answer: false,
                                                     look: look([fix(250)], toward: true, canWalk: true))))
        let d = try XCTUnwrap(r.frame.dock)
        XCTAssertEqual(d.verdict, "mayBeLate")
        XCTAssertEqual(d.state, "mayBeLate")
        XCTAssertEqual(d.atStop, false, "250 m: not at the stop")
        XCTAssertEqual(d.primary, "walk", "on the way: Walk to, never I'm on the 6")
        XCTAssertEqual(d.ring?.target, Int(dep - 300), "the ring on the leave time, not the departure")
        XCTAssertEqual(r.violations, [])
        let key: String = TC.Keys.tripKey(trip())
        let v: String? = DockLook.verdict(dockKey: d.tripKey, verdict: d.verdict, trip: key)
        XCTAssertEqual(v, "mayBeLate")
        XCTAssertTrue(DockLook.stays(v, otherwise: false), "Fastest trip keeps it (chosen or its pick)")
        XCTAssertTrue(DockLook.makes(v, otherwise: false))
        XCTAssertNil(DockLook.verdict(dockKey: d.tripKey, verdict: d.verdict, trip: "another"), "another trip: no verdict")
        // the old rule at the same place and time: left (it dropped the trip)
        var old = DueLeft.Input(scheduled: dep, now: dep + 90)
        old.metres = 250
        XCTAssertEqual(DueLeft.verdict(old), .left)
        // the screens: watching (not at the stop), its title may be late, its words where to go
        XCTAssertEqual(DockLook.shown(state: d.state, atStop: d.atStop ?? false), .watching)
        XCTAssertEqual(DockLook.lateSub(stop: "Stop A", arrive: "home", time: "END", next: "NEXT", atStop: false),
                       "Go to Stop A · home END · else NEXT")
        XCTAssertEqual(DockLook.lateSub(stop: "Stop A", arrive: "home", time: "END", next: nil, atStop: true),
                       "At Stop A · home END")
        XCTAssertEqual(DockLook.lateNote(due: "DUE", what: "bus 6", atStop: false, alt: nil),
                       "Due at DUE and not seen leaving: it may be running late. Go to the stop for this bus 6.")
        // and at sched + 300 it has left (gone, Take next): the machine, not the host, says so
        let g: TC.Step = TC.step(&s, .dock(TC.DockIn(t: dep + 301, tz: 3600, answer: false,
                                                     look: look([fix(40)], toward: true, canWalk: true))))
        XCTAssertEqual(g.frame.dock?.verdict, "left")
        XCTAssertFalse(DockLook.stays(g.frame.dock?.verdict, otherwise: true))
        // GoStore: the chosen trip, the late one missing from an answer and the brisk-walk one read the machine first
        let src: String = try goSource()
        let apply: String = try XCTUnwrap(try SourceScan.body(src, "private func apply\\("), "apply's body")
        XCTAssertNotNil(try SourceScan.finds("chosenToCome = DockLook\\.stays\\(machineVerdict\\(k\\)", apply))
        XCTAssertNotNil(try SourceScan.finds("DockLook\\.stays\\(machineVerdict\\(cur0\\)", apply))
        XCTAssertNotNil(try SourceScan.finds("DockLook\\.makes\\(machineVerdict\\(cur\\)", apply))
        XCTAssertNil(try SourceScan.finds("currentSpeed", apply), "no speed rule in apply (only before the first look)")
        XCTAssertNil(try SourceScan.finds("nearMetres", apply), "no 200 m rule in apply (only before the first look)")
        XCTAssertNil(try SourceScan.finds("overdue|hurry", src), "no own late or hurry flag in GoStore")
    }

    /// (review high, F9) Standing still at the stop gives no new fix through the GPS's distance filter: the last fix is
    /// held as where you are now (`DockLook.held`), so the machine keeps you at the stop and a bus with no live time is
    /// "may be late" up to its time + 300 s. Without it the fix ages out after 120 s: not at the stop, and gone at +61 s.
    func test_standingStillKeepsAtStop() throws {
        let taken0: Double = dep - 240                 // the last fix: at the stop, 4 min early
        func step(_ s: inout TC.State, _ t: Double, held: Bool) -> TC.Step {
            let age: Double = t - taken0
            var fixes: [TC.DockLookIn.Fix] = [fix(60, acc: 10, age: age)]
            if held, let h = DockLook.held(metres: 60, acc: 10, age: age, filter: 10) { fixes.append(h) }
            return TC.step(&s, .dock(TC.DockIn(t: t, tz: 3600, answer: false, look: look(fixes))))
        }
        var a = taken(at: dep - 900)
        var b = taken(at: dep - 900)
        for t in stride(from: taken0 + 5, through: dep + 120, by: 60) {
            let ra: TC.Step = step(&a, t, held: true)
            XCTAssertEqual(ra.frame.dock?.atStop, true, "held: at the stop at \(Int(t - dep))")
            XCTAssertNotEqual(ra.frame.dock?.state, "gone", "held: never gone at \(Int(t - dep))")
            XCTAssertEqual(ra.violations, [])
            _ = step(&b, t, held: false)
        }
        let ra: TC.Step = step(&a, dep + 120, held: true)
        XCTAssertEqual(ra.frame.dock?.state, "mayBeLate")
        XCTAssertEqual(ra.frame.dock?.metres, 60)
        XCTAssertEqual(ra.frame.dock?.primary, "board", "at the stop in its due window: On the 6 now?")
        let rb: TC.Step = step(&b, dep + 120, held: false)
        XCTAssertEqual(rb.frame.dock?.atStop, false, "without it: the fix aged out")
        XCTAssertEqual(rb.frame.dock?.state, "gone", "without it: gone while you stand at the stop")
        // held only while the GPS has run with a filter since that fix, for a finite fix, at most heldFor old
        XCTAssertEqual(DockLook.held(metres: 60, acc: 10, age: 300, filter: 10), TC.DockLookIn.Fix(metres: 60, acc: 20, age: 0))
        XCTAssertNil(DockLook.held(metres: 60, acc: 10, age: 300, filter: nil), "GPS off or its plan changed since")
        XCTAssertNil(DockLook.held(metres: .nan, acc: 10, age: 300, filter: 10))
        XCTAssertNil(DockLook.held(metres: 60, acc: 10, age: DockLook.heldFor + 1, filter: 10))
        XCTAssertNil(DockLook.held(metres: 60, acc: 10, age: 0, filter: 10), "a fix of now needs no hold")
        // the host: its look adds the held fix from the GPS's own filter since that fix (no new GPS ask, no timer)
        let src: String = try goSource()
        let lk: String = try XCTUnwrap(try SourceScan.body(src, "private func lookIn\\("), "lookIn's body")
        XCTAssertNotNil(try SourceScan.finds("DockLook\\.held\\(", lk))
        XCTAssertNotNil(try SourceScan.finds("gpsFilter\\(since: g\\.timestamp\\)", lk))
        XCTAssertNil(try SourceScan.finds("requestLocation|startUpdatingLocation|Timer", lk))
    }

    /// (review medium) The watch stopped by itself (missed, too long, arrived): the dock machine gets its last look with
    /// the watch off and says ended; the screens read it only while the watch runs, so they show ended and Watch again.
    func test_stoppedWatchShowsEnded() throws {
        var s = taken(at: dep - 900)
        var r: TC.Step = TC.step(&s, .dock(TC.DockIn(t: dep - 120, tz: 3600, answer: false, look: look([fix(60)]))))
        XCTAssertEqual(r.frame.dock?.state, "atStop")
        r = TC.step(&s, .dock(TC.DockIn(t: dep - 110, tz: 3600, answer: false, look: look([fix(60)], watching: false))))
        let d = try XCTUnwrap(r.frame.dock)
        XCTAssertEqual(d.state, "ended")
        XCTAssertEqual(d.primary, "watchAgain")
        XCTAssertEqual(DockLook.shown(state: d.state, atStop: d.atStop ?? false), .ended)
        r = TC.step(&s, .clock(t: dep + 400, tz: 3600))
        XCTAssertEqual(r.frame.dock?.state, "ended", "the frozen look no longer runs on to gone")
        let src: String = try goSource()
        let stop: String = try XCTUnwrap(try SourceScan.body(src, "private func stopWatching\\("), "stopWatching's body")
        XCTAssertNotNil(try SourceScan.finds("sendLook\\(now:", stop), "stopWatching sends the last look")
        let read: String = SourceScan.code(try TravelFiles.source("ios/App/DockRead.swift"))
        let frame: String = try XCTUnwrap(try SourceScan.body(read, "static func frame\\("), "DockRead.frame's body")
        XCTAssertNotNil(try SourceScan.finds("go\\.watching, !go\\.arrived", frame), "the screens read it only while it watches")
    }

    /// (review medium) Before the machine has looked at the docked trip (just after a relaunch, a new trip, a switch) the
    /// dock and the chosen page never say gone by the clock alone (INV-25); a switch sends a look at once.
    func test_noGoneBeforeFirstLook() throws {
        var i = TripDock.Input(docked: true, leave: dep - 300, departure: dep, now: dep + 90)
        XCTAssertEqual(TripDock.state(i), .gone, "the clock alone says gone at +90 s")
        XCTAssertEqual(DockLook.beforeLook(TripDock.state(i)), .watching)
        i.ended = true
        XCTAssertEqual(DockLook.beforeLook(TripDock.state(i)), .ended, "a stopped watch stays ended")
        let src: String = try goSource()
        let sync: String = try XCTUnwrap(try SourceScan.body(src, "private func syncDock\\("), "syncDock's body")
        XCTAssertNotNil(try SourceScan.finds("sendLook\\(now: now\\)", sync), "a new docked key is looked at at once")
        for f in ["ios/App/TripDockBar.swift", "ios/App/ChosenTripView.swift"] {
            XCTAssertNotNil(try SourceScan.finds("DockLook\\.beforeLook\\(", SourceScan.code(try TravelFiles.source(f))), f)
        }
    }

    /// (review blocker, INV-26) May be late is at the stop only with the at-stop bit, on every screen: the dock's state,
    /// ring, words and button, the chosen page's "You're here", the Go card's "I'm on it" and its "You're here".
    func test_mayBeLateAwayIsNotAtStop() throws {
        XCTAssertEqual(DockLook.shown(state: "mayBeLate", atStop: false), .watching)
        XCTAssertEqual(DockLook.shown(state: "mayBeLate", atStop: true), .atStop)
        XCTAssertEqual(DockLook.shown(state: "needsLocation", atStop: false), .watching)
        XCTAssertEqual(DockLook.shown(state: "planned", atStop: false), .picked)
        XCTAssertEqual(DockLook.shown(state: "gone", atStop: false), .gone)
        XCTAssertEqual(DockLook.shown(state: "ended", atStop: true), .ended)
        // the Go card reads the machine (its at-stop, may be late and hurry), not its own rules
        let goNew: String = SourceScan.code(try TravelFiles.source("ios/App/GoNew.swift"))
        XCTAssertNotNil(try SourceScan.finds("atStop: atStop\\(t\\)", goNew), "the Go to card's You're here")
        XCTAssertNil(try SourceScan.finds("StopLabel\\.isHere|go\\.overdue|go\\.hurry", goNew))
        let atStop: String = try XCTUnwrap(try SourceScan.body(goNew, "private func atStop\\("), "GoNew.atStop")
        XCTAssertNotNil(try SourceScan.finds("machine\\(t\\)\\?\\.atStop", atStop))
        let card: String = SourceScan.code(try TravelFiles.source("ios/App/GoToCard.swift"))
        XCTAssertNotNil(try SourceScan.finds("isHere: Bool \\{ atStop \\?\\?", card))
    }

    /// (review low, Android parity) A fix with a non-finite distance, accuracy or age is no fix (it was 0 m: at the stop).
    func test_nonFiniteFixIsNoFix() {
        XCTAssertNil(TC.DockReach.best([fix(.nan)]))
        XCTAssertNil(TC.DockReach.best([fix(40, acc: .infinity)]))
        XCTAssertNil(TC.DockReach.best([fix(40, age: .nan)]))
        let b = TC.DockReach.best([fix(.nan, age: 1), fix(500, age: 10)])
        XCTAssertEqual(b?.index, 1)
        XCTAssertEqual(b?.rough, false)
    }
}
