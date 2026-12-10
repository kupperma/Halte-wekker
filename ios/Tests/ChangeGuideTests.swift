import XCTest

/// 0.39: the change ahead, guided: platforms, the walk, the minutes, a miss and the one you make instead.
final class ChangeGuideTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ m: Double) -> Date { t0.addingTimeInterval(m * 60) }
    private func hhmm(_ d: Date) -> String { "+\(Int(d.timeIntervalSince(t0) / 60))" }
    private func train(_ id: String, _ m: Double, _ p: String?, walk: Int = 0) -> ChangeGuide.Ride {
        ChangeGuide.Ride(tripId: id, line: "IC", isTrain: true, departure: at(m), platform: p, walk: walk)
    }

    func test_platformWords() {
        XCTAssertEqual(ChangeGuide.platforms(arrive: "5", next: train("a", 0, "7")), "Platform 5 → 7")
        XCTAssertEqual(ChangeGuide.platforms(arrive: "5", next: train("a", 0, "5")), "Same platform (5)")
        XCTAssertEqual(ChangeGuide.platforms(arrive: nil, next: train("a", 0, "7")), "To platform 7")
        XCTAssertEqual(ChangeGuide.platforms(arrive: "5", next: train("a", 0, nil)), "Arrive at platform 5")
        XCTAssertEqual(ChangeGuide.platforms(arrive: " ", next: train("a", 0, "")), nil)
        let bus = ChangeGuide.Ride(tripId: "b", line: "306", isTrain: false, departure: at(0), platform: "B")
        XCTAssertEqual(ChangeGuide.platforms(arrive: "3b", next: bus), "Platform 3b → bus 306")
        XCTAssertNil(ChangeGuide.platforms(arrive: nil, next: bus))
    }

    func test_needIsTheWalkOrYourOwnChangeTime() {
        XCTAssertEqual(ChangeGuide.need(walk: 3, learned: nil), 3)
        XCTAssertEqual(ChangeGuide.need(walk: 3, learned: 4), 4)
        XCTAssertEqual(ChangeGuide.need(walk: 3, learned: 9), 5, "your change time counts 2 min over the walk at most")
        XCTAssertEqual(ChangeGuide.need(walk: 0, learned: nil), ChangeGuide.least, "never under a minute")
        XCTAssertEqual(ChangeGuide.need(walk: 4, learned: 2), 4)
    }

    func test_plentyOfRoom() {
        let g = ChangeGuide.guide(arrive: at(0), arrivePlatform: "5", fromTrain: true, grade: nil, next: train("p", 7, "7", walk: 3),
                                  later: [], learned: nil, now: at(-10), hhmm: hhmm)
        XCTAssertFalse(g.missed)
        XCTAssertFalse(g.tight)
        XCTAssertEqual(g.minutes, 7)
        XCTAssertEqual(g.countdown, "7 min to change")
        XCTAssertEqual(g.lockLine, "Platform 5 → 7 · 3 min walk")
        XCTAssertNil(g.missText)
        XCTAssertNil(g.planned)
        XCTAssertEqual(g.target.tripId, "p")
    }

    func test_aLateRideMissesItAndSaysWhatInstead() {
        // the train is late: in at +10, the 08:12 (+9) gone; the next one at +12 is too tight for a 3 min walk, +25 is made
        let later = [train("q", 12, "6", walk: 3), train("r", 25, "4", walk: 3), train("p", 9, "7", walk: 3)]
        let g = ChangeGuide.guide(arrive: at(10), arrivePlatform: "5", fromTrain: true, grade: nil, next: train("p", 9, "7", walk: 3),
                                  later: later, learned: 4, now: at(-5), hhmm: hhmm)
        XCTAssertTrue(g.missed)
        XCTAssertTrue(g.tight)
        XCTAssertEqual(g.target.tripId, "r")
        XCTAssertEqual(g.planned?.tripId, "p")
        XCTAssertEqual(g.minutes, 15)
        XCTAssertEqual(g.missText, "You’ll miss the +9 IC · next +25")
        XCTAssertEqual(g.lockLine, "Platform 5 → 4 · 3 min walk")
    }

    func test_yourOwnChangeTimeDecidesAMiss() {
        let next = train("p", 3, "7", walk: 3)
        let later = [train("q", 20, "6", walk: 3)]
        let walkOnly = ChangeGuide.guide(arrive: at(0), arrivePlatform: nil, fromTrain: true, grade: nil, next: next, later: later,
                                         learned: nil, now: at(-3), hhmm: hhmm)
        XCTAssertFalse(walkOnly.missed, "3 min for a 3 min walk")
        let slow = ChangeGuide.guide(arrive: at(0), arrivePlatform: nil, fromTrain: true, grade: nil, next: next, later: later,
                                     learned: 5, now: at(-3), hhmm: hhmm)
        XCTAssertTrue(slow.missed, "you need 5 min to change, it leaves 3 min after you're in")
        // (0.42.3) a minute short or less is tight, not missed
        let close = ChangeGuide.guide(arrive: at(0), arrivePlatform: nil, fromTrain: true, grade: nil, next: train("p", 3, "7", walk: 2),
                                      later: later, learned: 4, now: at(-3), hhmm: hhmm)
        XCTAssertFalse(close.missed)
        XCTAssertEqual(close.call, .tight)
        XCTAssertTrue(close.tight)
        XCTAssertNil(close.missText)
    }

    func test_noLaterOneFound() {
        // (0.42.3) on the way with no ride instead from the change: tight, run; at the change, gone: "likely miss".
        // (night fix, change-4) one that leaves before you're there is missed, not "Tight change · Run"
        let g = ChangeGuide.guide(arrive: at(10), arrivePlatform: nil, fromTrain: true, grade: nil, next: train("p", 8, "7"),
                                  later: [], learned: nil, now: at(0), hhmm: hhmm)
        XCTAssertTrue(g.missed)
        XCTAssertEqual(g.call, .missed)
        XCTAssertEqual(g.target.tripId, "p")
        XCTAssertEqual(g.minutes, -2)
        XCTAssertEqual(g.countdown, "It leaves before you’re there")
        XCTAssertNil(g.note)
        XCTAssertTrue(g.tight)
        XCTAssertEqual(g.missText, "You’ll likely miss the +8 IC")
        // still a chance (it leaves a minute after you're in, with a 3 min walk): tight, run
        let run = ChangeGuide.guide(arrive: at(10), arrivePlatform: nil, fromTrain: true, grade: nil, next: train("p", 11, "7", walk: 3),
                                    later: [], learned: nil, now: at(0), hhmm: hhmm)
        XCTAssertFalse(run.missed)
        XCTAssertEqual(run.call, .tight)
        XCTAssertEqual(run.note, "1 min to change — run")
        XCTAssertNil(run.missText)
        let gone = ChangeGuide.guide(arrive: at(0), arrivePlatform: nil, fromTrain: true, grade: nil, next: train("p", 8, "7"),
                                     later: [], learned: nil, now: at(12), hhmm: hhmm, atChange: true)
        XCTAssertTrue(gone.missed)
        XCTAssertEqual(gone.missText, "You’ll likely miss the +8 IC")
    }

    func test_atTheChangeItCountsFromNow() {
        // got off at +0, now +3: the one at +7 leaves in 4
        let g = ChangeGuide.guide(arrive: at(0), arrivePlatform: "5", fromTrain: true, grade: nil, next: train("p", 7, "7", walk: 2),
                                  later: [], learned: nil, now: at(3), hhmm: hhmm)
        XCTAssertEqual(g.countdown, "4 min to change")
        XCTAssertFalse(g.missed)
    }

    func test_aBusInsteadIsNamed() {
        let bus = ChangeGuide.Ride(tripId: "b2", line: "306", isTrain: false, departure: at(20), platform: "B", walk: 4)
        let next = ChangeGuide.Ride(tripId: "b1", line: "306", isTrain: false, departure: at(5), platform: "B", walk: 4)
        let g = ChangeGuide.guide(arrive: at(3), arrivePlatform: "3", fromTrain: true, grade: nil, next: next, later: [bus],
                                  learned: nil, now: at(0), hhmm: hhmm)
        XCTAssertEqual(g.missText, "You’ll miss the +5 bus 306 · next +20")
        XCTAssertEqual(g.platforms, "Platform 3 → bus 306")
    }

    func test_aSlowBusWantsMoreRoomButStillMakesIt() {
        // 5 min for a 1 min walk after a C bus: tight (it wants 6), not missed
        let g = ChangeGuide.guide(arrive: at(0), arrivePlatform: nil, fromTrain: false, grade: "C", next: train("p", 5, "3", walk: 1),
                                  later: [], learned: nil, now: at(-8), hhmm: hhmm)
        XCTAssertTrue(g.tight)
        XCTAssertFalse(g.missed)
    }

    func test_pickPlanByTripElseByTime() {
        let i = train("r", 25, "4")
        XCTAssertEqual(ChangeGuide.pickPlan([("x", at(20)), ("r", at(25))], instead: i), 1)
        XCTAssertEqual(ChangeGuide.pickPlan([("x", at(20)), ("y", at(25.5))], instead: i), 1)
        XCTAssertNil(ChangeGuide.pickPlan([("x", at(20)), ("y", at(30))], instead: i))
    }

    /// (0.54.25) 9 December, the 158 into 's-Hertogenbosch for the 09:41 IC (platform A → 7, 4 min walk): the change
    /// row goes by the same time as the card. On time (in 09:33): 8 min; the bus's 09:35: 6 min; a time of 09:44:
    /// "You’ll miss the 09:41 IC · next 10:11", never "8 min to change"; 09:37:30: a tight change.
    func test_field158_theChangeGoesByTheSameTime() {
        let ic = train("ic-0941", 41, "7", walk: 4), next = train("ic-1011", 71, "7", walk: 4)
        func g(_ arrive: Double) -> ChangeGuide.Guide {
            ChangeGuide.guide(arrive: at(arrive), arrivePlatform: "A", fromTrain: false, grade: nil, next: ic, later: [next],
                              learned: nil, now: at(-10), hhmm: hhmm)
        }
        XCTAssertEqual(g(33).countdown, "8 min to change")
        XCTAssertFalse(g(33).tight)
        XCTAssertEqual(g(35).countdown, "6 min to change")
        let late = g(44)
        XCTAssertTrue(late.missed)
        XCTAssertTrue(late.tight, "orange, no calm change icon")
        XCTAssertEqual(late.missText, "You’ll miss the +41 IC · next +71")
        XCTAssertEqual(late.target.tripId, "ic-1011")
        XCTAssertNotEqual(late.countdown, "8 min to change")
        let tight = g(37.5)
        XCTAssertEqual(tight.countdown, "Tight change")
        XCTAssertEqual(tight.note, "3 min to change — run")
        XCTAssertTrue(tight.tight)
    }

    /// (0.54.26) 9 December, the IC to Breda (there 10:10, +10 here), bus 1 at 10:13 (+13), the trip's end 10:17 (+17): the
    /// change row by the leg's own time says what the big number says; by the trip's end it would be a miss.
    func test_fieldIC_theChangeByTheLegsOwnTime() {
        let bus1 = ChangeGuide.Ride(tripId: "bus1-1013", line: "1", isTrain: false, departure: at(13), platform: nil, walk: 1)
        let later = ChangeGuide.Ride(tripId: "bus1-1028", line: "1", isTrain: false, departure: at(28), platform: nil, walk: 1)
        func g(_ arrive: Double) -> ChangeGuide.Guide {
            ChangeGuide.guide(arrive: at(arrive), arrivePlatform: "8", fromTrain: true, grade: nil, next: bus1, later: [later],
                              learned: nil, now: at(-24), hhmm: hhmm)
        }
        XCTAssertEqual(g(10).countdown, "3 min to change")
        XCTAssertFalse(g(10).missed)
        XCTAssertTrue(g(17).missed, "by the trip’s end (10:17) it would be a miss: the change goes by the leg’s own time")
    }

    func test_tightUnderThreeMinutes() {
        XCTAssertEqual(ChangeGuide.countdownWords(.fine, minutes: 2).countdown, "Tight change")
        XCTAssertEqual(ChangeGuide.countdownWords(.fine, minutes: 2).note, "2 min to change")
        XCTAssertEqual(ChangeGuide.countdownWords(.fine, minutes: 3).countdown, "3 min to change")
        XCTAssertEqual(ChangeGuide.countdownWords(.fine, minutes: -1).countdown, "It leaves before you’re there")
        XCTAssertEqual(ChangeGuide.countdownWords(.tight, minutes: 4).note, "4 min to change — run")
        XCTAssertEqual(ChangeGuide.countdownWords(.tight, minutes: 0).note, "Run")
    }
}
