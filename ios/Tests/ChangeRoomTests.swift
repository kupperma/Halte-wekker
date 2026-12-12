import XCTest

final class ChangeRoomTests: XCTestCase {
    private let t0 = Fx.t0

    func test_roomByGrade() {
        XCTAssertEqual(ChangeRoom.needed(afterGrade: "C"), 6)
        XCTAssertEqual(ChangeRoom.needed(afterGrade: "B"), 4)
        for g in ["S", "A", nil] as [String?] { XCTAssertEqual(ChangeRoom.needed(afterGrade: g), 2) }
        XCTAssertEqual(ChangeRoom.extra(afterGrade: "C"), 4)
        XCTAssertEqual(ChangeRoom.extra(afterGrade: "B"), 2)
        XCTAssertEqual(ChangeRoom.extra(afterGrade: "A"), 0)
    }

    /// The same ranks as the board's speed rank (`Ratings.grade`), without remembering anything.
    func test_speedGrade() {
        // the fastest seen on the stretch: 20 min
        XCTAssertEqual(ChangeRoom.speedGrade(minutes: 21, scheduled: 20, best: 20, cancelled: false), "S")      // 1 min slower
        XCTAssertEqual(ChangeRoom.speedGrade(minutes: 23, scheduled: 20, best: 20, cancelled: false), "A")      // 3 min
        XCTAssertEqual(ChangeRoom.speedGrade(minutes: 25.5, scheduled: 22, best: 20, cancelled: false), "B")    // 27% longer
        XCTAssertEqual(ChangeRoom.speedGrade(minutes: 27, scheduled: 22, best: 20, cancelled: false), "C")      // 35% longer
        XCTAssertEqual(ChangeRoom.speedGrade(minutes: 60, scheduled: 55, best: 50, cancelled: false), "B")      // 10 min, 20% longer
        // its own timetable is a new fastest: ranked against that (as `grade` would after remembering it)
        XCTAssertEqual(ChangeRoom.speedGrade(minutes: 18, scheduled: 18, best: 20, cancelled: false), "S")
        XCTAssertEqual(ChangeRoom.speedGrade(minutes: 25, scheduled: 18, best: nil, cancelled: false), "C")
        // nothing seen yet and no timetable: its own time is the fastest
        XCTAssertEqual(ChangeRoom.speedGrade(minutes: 25, scheduled: 0, best: nil, cancelled: false), "S")
        XCTAssertNil(ChangeRoom.speedGrade(minutes: 25, scheduled: 20, best: 20, cancelled: true))
        XCTAssertNil(ChangeRoom.speedGrade(minutes: 0, scheduled: 20, best: 20, cancelled: false))
    }

    /// The miss chance as it was (before slow buses got more room), for comparing.
    private func old(slack: Double, typical: Double, already: Double, soon: Bool, learned: [Double]) -> Double {
        if slack < 0 { return 0.95 }
        var p = min(0.95, exp(-(slack + 1) / typical))
        if learned.count >= 4 && !soon {
            let late = learned.filter { $0 > already + slack + 0.5 }.count
            let seen = min(0.95, (Double(late) + 0.5) / (Double(learned.count) + 1))
            let w = Double(learned.count) / Double(learned.count + 4)
            p = w * seen + (1 - w) * p
        }
        return p
    }

    /// The same slack after an S bus and after a C bus: the C one is likelier to be missed (a B one in between), and an
    /// S or A bus is exactly as before.
    func test_slowFeederRiskier() {
        let learned: [Double] = [0, 1, 2.5, 4, 1.5, 6, 0.5, 3]
        for (slack, typical, soon, l) in [(5.0, 2.0, false, [Double]()), (5.0, 3.5, false, learned), (3.0, 0.8, true, learned),
                                           (8.0, 2.6, false, learned), (0.0, 2.0, false, [Double]())] {
            let s = ChangeRoom.missChance(slack: slack, typical: typical, already: 0, soon: soon, learned: l,
                                          extra: ChangeRoom.extra(afterGrade: "S"))
            let b = ChangeRoom.missChance(slack: slack, typical: typical, already: 0, soon: soon, learned: l,
                                          extra: ChangeRoom.extra(afterGrade: "B"))
            let c = ChangeRoom.missChance(slack: slack, typical: typical, already: 0, soon: soon, learned: l,
                                          extra: ChangeRoom.extra(afterGrade: "C"))
            XCTAssertEqual(s, old(slack: slack, typical: typical, already: 0, soon: soon, learned: l), accuracy: 1e-12)
            XCTAssertGreaterThan(c, s, "slack \(slack)")
            XCTAssertGreaterThanOrEqual(c, b)
            XCTAssertGreaterThanOrEqual(b, s)
        }
        // what it costs, a train missed (20 min): 5 minutes after an S bus is safe enough, after a C bus it isn't
        let sCost = ChangeRoom.missChance(slack: 5, typical: 2.6, already: 0, soon: false, learned: []) * 20
        let cCost = ChangeRoom.missChance(slack: 5, typical: 2.6, already: 0, soon: false, learned: [], extra: 4) * 20
        XCTAssertLessThan(sCost, 3.5)
        XCTAssertGreaterThan(cCost, 3.5)
        // no room at all is as before: 95%
        XCTAssertEqual(ChangeRoom.missChance(slack: -1, typical: 2, already: 0, soon: false, learned: [], extra: 4), 0.95)
        XCTAssertLessThanOrEqual(ChangeRoom.missChance(slack: 1, typical: 2, already: 0, soon: false, learned: [], extra: 4), 0.95)
    }

    private struct Bus { let leaves: Date; let atStation: Date; let grade: String? }

    /// The planner's bus before the train: the latest that's at the station the room its rank needs before the train.
    func test_plannerPicksEarlierBusForC() {
        let train = t0 + 36 * 60                                   // 08:36
        let early = Bus(leaves: t0, atStation: t0 + 20 * 60, grade: "S")            // there 08:20
        func pick(_ late: Bus) -> Bus? {
            ChangeRoom.inTime([early, late], trainLeaves: train, end: { $0.atStation }, departure: { $0.leaves }, grade: { $0.grade }).first
        }
        let lateS = Bus(leaves: t0 + 10 * 60, atStation: t0 + 33 * 60, grade: "S")   // there 08:33: 3 min
        let lateC = Bus(leaves: t0 + 10 * 60, atStation: t0 + 33 * 60, grade: "C")
        let lateB = Bus(leaves: t0 + 10 * 60, atStation: t0 + 33 * 60, grade: "B")
        XCTAssertEqual(pick(lateS)?.leaves, lateS.leaves)           // 2 min is enough after an S bus
        XCTAssertEqual(pick(lateC)?.leaves, early.leaves)           // a C bus needs 6: the earlier one
        XCTAssertEqual(pick(lateB)?.leaves, early.leaves)           // a B bus needs 4
        let roomyC = Bus(leaves: t0 + 8 * 60, atStation: t0 + 30 * 60, grade: "C")   // there 08:30: 6 min
        XCTAssertEqual(pick(roomyC)?.leaves, roomyC.leaves)
        let atTwo = Bus(leaves: t0 + 10 * 60, atStation: t0 + 34 * 60, grade: "A")    // exactly 2 min
        XCTAssertEqual(pick(atTwo)?.leaves, atTwo.leaves)
        XCTAssertTrue(ChangeRoom.inTime([lateC], trainLeaves: train, end: { $0.atStation }, departure: { $0.leaves }, grade: { $0.grade }).isEmpty)
    }

    func test_warnOnRide() {
        XCTAssertTrue(ChangeRoom.warnOnRide(grade: "C", roomMinutes: 5.9))
        XCTAssertTrue(ChangeRoom.warnOnRide(grade: "C", roomMinutes: -2))
        XCTAssertFalse(ChangeRoom.warnOnRide(grade: "C", roomMinutes: 6))
        XCTAssertFalse(ChangeRoom.warnOnRide(grade: "B", roomMinutes: 3))
        XCTAssertFalse(ChangeRoom.warnOnRide(grade: nil, roomMinutes: 1))
        XCTAssertFalse(ChangeRoom.warnOnRide(grade: "C", roomMinutes: .nan))
    }

    /// `Risk.miss`'s room: a C bus before the change gets 4 minutes more, a train none (whatever its rank).
    func test_feederRoom() {
        XCTAssertEqual(ChangeRoom.feederExtra(isTrain: false, grade: "C"), 4)
        XCTAssertEqual(ChangeRoom.feederExtra(isTrain: false, grade: "B"), 2)
        XCTAssertEqual(ChangeRoom.feederExtra(isTrain: false, grade: "S"), 0)
        XCTAssertEqual(ChangeRoom.feederExtra(isTrain: true, grade: "C"), 0)
        XCTAssertEqual(ChangeRoom.feederNeeded(isTrain: true, grade: "C"), 2)
        let plain = ChangeRoom.missChance(slack: 5, typical: 2.6, already: 0, soon: false, learned: [])
        XCTAssertEqual(ChangeRoom.missChance(slack: 5, typical: 2.6, already: 0, soon: false, learned: [],
                                             extra: ChangeRoom.feederExtra(isTrain: true, grade: "C")), plain)
        XCTAssertGreaterThan(ChangeRoom.missChance(slack: 5, typical: 2.6, already: 0, soon: false, learned: [],
                                                   extra: ChangeRoom.feederExtra(isTrain: false, grade: "C")), plain)
    }

    /// "N min to change": plain red under 2; after a slow bus red under the room it needs, saying why.
    func test_changeNote() {
        XCTAssertTrue(ChangeRoom.changeNote(minutes: 1, walk: 0, isTrain: false, grade: "C") == (true, nil))
        XCTAssertTrue(ChangeRoom.changeNote(minutes: 1, walk: 0, isTrain: false, grade: "S") == (true, nil))
        XCTAssertTrue(ChangeRoom.changeNote(minutes: 5, walk: 0, isTrain: false, grade: "C") == (true, "slow bus, needs 6"))
        XCTAssertTrue(ChangeRoom.changeNote(minutes: 5, walk: 2, isTrain: false, grade: "B") == (true, "slow bus, needs 4"))
        XCTAssertTrue(ChangeRoom.changeNote(minutes: 6, walk: 1, isTrain: false, grade: "B") == (false, nil))
        XCTAssertTrue(ChangeRoom.changeNote(minutes: 6, walk: 0, isTrain: false, grade: "C") == (false, nil))
        XCTAssertTrue(ChangeRoom.changeNote(minutes: 3, walk: 0, isTrain: true, grade: "C") == (false, nil))
        XCTAssertTrue(ChangeRoom.changeNote(minutes: 3, walk: 2, isTrain: false, grade: nil) == (true, nil))
    }

    /// A ride that started by itself (not in the planner's list): ranked by its own timetable.
    func test_ownTimetableGrade() {
        XCTAssertEqual(ChangeRoom.ownTimetableGrade(liveMinutes: 21, scheduledMinutes: 20), "S")
        XCTAssertEqual(ChangeRoom.ownTimetableGrade(liveMinutes: 27, scheduledMinutes: 20), "C")
        XCTAssertNil(ChangeRoom.ownTimetableGrade(liveMinutes: 0, scheduledMinutes: 20))
    }

    // MARK: the slow-bus push (travel S3a review)

    private func push(missed: Bool, room: Double, fresh: Bool, later: String = "") -> SlowBusPush.Words? {
        SlowBusPush.words(missed: missed, room: room, fresh: fresh, then: "Intercity", at: "Breda", depText: "15:52",
                          vehicle: "Bus 5", grade: "C", later: later)
    }

    /// The evening bus 5 into the station runs 4 min late and the IC leaves before you're there: the core calls it
    /// missed (gone more than a minute before you're there). Before the review fix no push came at all; now "You'll
    /// likely miss", without the missed ride's time, with the ride offered instead.
    func test_slowBusPush_missedStillTold() {
        let w = push(missed: true, room: -4, fresh: true, later: " The next Intercity leaves 16:22.")
        XCTAssertEqual(w?.title, "You’ll likely miss the Intercity at Breda")
        XCTAssertEqual(w?.body, "This Bus 5 is slow (C-rank) and gets there after the Intercity leaves. The next Intercity leaves 16:22.")
        XCTAssertFalse(w?.body.contains("15:52") ?? true, "a missed ride's time is never shown")
        // with walk 0 too (the room is the departure against the arrival only)
        XCTAssertNotNil(push(missed: true, room: -1.5, fresh: true))
    }

    /// Never "Tight change" for a missed ride (change-4), and no push without fresh data of the bus you're on.
    func test_slowBusPush_missedNeverTight() {
        XCTAssertNil(push(missed: true, room: -4, fresh: false))
        XCTAssertNil(push(missed: true, room: -0.5, fresh: true))
        XCTAssertNil(push(missed: true, room: 2, fresh: true))
    }

    /// A ride to come: as before (0.42.3): "likely miss" more than a minute short with fresh data, with its time; else
    /// "Tight change" with its time and the minutes.
    func test_slowBusPush_toCome() {
        let miss = push(missed: false, room: -2, fresh: true, later: " The next Intercity leaves 16:22.")
        XCTAssertEqual(miss?.title, "You’ll likely miss the Intercity at Breda")
        XCTAssertEqual(miss?.body, "This Bus 5 is slow (C-rank) and gets there after the Intercity at 15:52 leaves. The next Intercity leaves 16:22.")
        let tight = push(missed: false, room: 3.4, fresh: true)
        XCTAssertEqual(tight?.title, "Tight change at Breda")
        XCTAssertEqual(tight?.body, "This Bus 5 is slow (C-rank): 3 min to the Intercity at 15:52. Be at the doors and go straight across.")
        XCTAssertEqual(push(missed: false, room: -2, fresh: false)?.title, "Tight change at Breda")
        XCTAssertEqual(push(missed: false, room: -2, fresh: false)?.body.contains(": 0 min to the Intercity at 15:52"), true)
    }
}
