import XCTest

/// (improve wave 1) The rules of the wave, with local cases. The shared ones are checked against
/// docs/improve1-vectors.json too (the vectors Android's Improve1Test checks), once that file is in the test target.
final class Improve1Tests: XCTestCase {

    // MARK: A1 a leg begun at a change has its backup again

    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    /// The re-armed `beforeStopOn` (`setBackup(backupMinutes)` before `beginLeg`) is what brings the German time ring back
    /// on a re-planned leg: with the backup on it is armed before the arrival, with it off (what `legDone` left) none.
    func test_a1_replannedLegGetsItsGermanRing() {
        func ring(on: Bool) -> Date? {
            RingRule.beforeStop(german: true, sleeping: true, quietLeg: false, hasLeg: true, backupHold: false, on: on,
                                arrival: t0.addingTimeInterval(1500), planned: nil, plannedDeparture: nil, legStart: t0,
                                isTrain: true, wakeMetres: 5000, now: t0.addingTimeInterval(60))
        }
        let on = ring(on: true)
        XCTAssertNotNil(on)
        XCTAssertLessThan(on ?? .distantFuture, t0.addingTimeInterval(1500))
        XCTAssertNil(ring(on: false))
        // the default backup setting (never set: 3 min after the arrival) is on, so `setBackup(backupMinutes)` re-arms it
        XCTAssertNotEqual(RingRule.backup(stored: RingRule.backupAtArrival), .off)
        XCTAssertNotEqual(RingRule.backup(stored: nil), .off)
    }

    // MARK: A2 keep an armed before-arrival time inside the last 30 s

    func test_a2_keepBeforeLocal() {
        // far: train with 2 km wake, lead 120 s
        XCTAssertEqual(RingRule.keepBefore(arrival: 1000, isTrain: true, wakeMetres: 2000, now: 0, enabled: true, armed: false), 880)
        // inside 30 s, not armed: none
        XCTAssertNil(RingRule.keepBefore(arrival: 1000, isTrain: true, wakeMetres: 2000, now: 860, enabled: true, armed: false))
        // inside 30 s, armed: kept at arrival − lead
        XCTAssertEqual(RingRule.keepBefore(arrival: 1000, isTrain: true, wakeMetres: 2000, now: 860, enabled: true, armed: true), 880)
        // the arrival moved earlier while armed: now + 1
        XCTAssertEqual(RingRule.keepBefore(arrival: 950, isTrain: true, wakeMetres: 2000, now: 860, enabled: true, armed: true), 861)
        // off, or no arrival: none, armed or not
        XCTAssertNil(RingRule.keepBefore(arrival: 1000, isTrain: true, wakeMetres: 2000, now: 860, enabled: false, armed: true))
        XCTAssertNil(RingRule.keepBefore(arrival: nil, isTrain: true, wakeMetres: 2000, now: 860, enabled: true, armed: true))
        // a bus with 3 km: lead 300 s, far and inside
        XCTAssertEqual(RingRule.keepBefore(arrival: 1000, isTrain: false, wakeMetres: 3000, now: 0, enabled: true, armed: false), 700)
        XCTAssertEqual(RingRule.keepBefore(arrival: 1000, isTrain: false, wakeMetres: 3000, now: 690, enabled: true, armed: true), 700)
        // exactly now + 30: not armed, none (the 30 s are "more than")
        XCTAssertNil(RingRule.keepBefore(arrival: 1000, isTrain: true, wakeMetres: 2000, now: 850, enabled: true, armed: false))
    }

    /// `beforeStop`'s armed tail is now `keepBefore`: the same answers as before.
    func test_a2_beforeStopKeepsArmed() {
        func ring(now: Double, armed: Double?, arrival: Double = 1500) -> Date? {
            RingRule.beforeStop(german: true, sleeping: true, quietLeg: false, hasLeg: true, backupHold: false, on: true,
                                arrival: t0.addingTimeInterval(arrival), planned: nil, plannedDeparture: nil, legStart: t0,
                                isTrain: true, wakeMetres: 5000, now: t0.addingTimeInterval(now), armed: armed.map { t0.addingTimeInterval($0) })
        }
        XCTAssertNil(ring(now: 1290, armed: nil))
        XCTAssertEqual(ring(now: 1290, armed: 1300), t0.addingTimeInterval(1300))
        XCTAssertEqual(ring(now: 1290, armed: 1300, arrival: 1400), t0.addingTimeInterval(1291))
    }

    // MARK: A3 the underground change's Start next leg

    private func due(german: Bool = true, hasNext: Bool = true, state: String = "awake", since: Double? = 1000,
                     lastFix: Double? = nil, now: Double = 1200, told: Bool = false, ringPending: Bool = false) -> Bool {
        NextLegNudge.due(german: german, hasNext: hasNext, state: state, since: since, lastFix: lastFix, now: now, told: told,
                         ringPending: ringPending)
    }

    func test_a3_dueLocal() {
        XCTAssertTrue(due(), "German, awake, past the wait, no fix")
        XCTAssertFalse(due(lastFix: 1140), "a fix 60 s ago")
        XCTAssertTrue(due(lastFix: 1080), "the last fix 120 s ago")
        XCTAssertFalse(due(german: false), "a Dutch change")
        XCTAssertFalse(due(told: true), "once per leg")
        XCTAssertFalse(due(hasNext: false), "the last leg")
        XCTAssertFalse(due(state: "other"), "ringing, asleep")
        XCTAssertFalse(due(since: nil), "no time known")
        XCTAssertTrue(due(state: "transfer"), "at the change")
        XCTAssertTrue(due(now: 1120), "exactly 120 s")
        XCTAssertFalse(due(now: 1119))
        XCTAssertFalse(due(ringPending: true), "a ring by time still to come")
    }

    func test_a3_sinceLocal() {
        XCTAssertEqual(NextLegNudge.since(state: "awake", arrival: 1000, ended: nil, nextDeparture: 1100), 1100)
        XCTAssertEqual(NextLegNudge.since(state: "awake", arrival: 1000, ended: nil, nextDeparture: 900), 1000)
        XCTAssertEqual(NextLegNudge.since(state: "awake", arrival: 1000, ended: nil, nextDeparture: nil), 1000)
        XCTAssertEqual(NextLegNudge.since(state: "transfer", arrival: 1000, ended: 1050, nextDeparture: 1100), 1100)
        XCTAssertEqual(NextLegNudge.since(state: "transfer", arrival: nil, ended: 1050, nextDeparture: 900), 1050)
        XCTAssertNil(NextLegNudge.since(state: "awake", arrival: nil, ended: 1050, nextDeparture: 1100))
        XCTAssertNil(NextLegNudge.since(state: "other", arrival: 1000, ended: 1050, nextDeparture: 1100))
    }

    func test_a3_actsLocal() {
        func acts(leg: Int = 2, trip: Double = 5000, state: String = "awake", hasNext: Bool = true, pending: Bool = false) -> Bool {
            NextLegNudge.acts(nudgeLeg: 2, nudgeTrip: 5000, currentLeg: leg, currentTrip: trip, state: state, hasNext: hasNext,
                              ringPending: pending)
        }
        XCTAssertTrue(acts())
        XCTAssertTrue(acts(state: "transfer"))
        XCTAssertFalse(acts(leg: 3), "another leg")
        XCTAssertFalse(acts(trip: 6000), "another trip")
        XCTAssertFalse(acts(state: "other"))
        XCTAssertFalse(acts(hasNext: false))
        XCTAssertFalse(acts(pending: true))
    }

    func test_a3_wordsLocal() {
        let w = NextLegNudge.words(line: "U8", stop: "Stop A")
        XCTAssertFalse(w.title.isEmpty)
        XCTAssertTrue(w.body.contains("U8"))
        XCTAssertEqual(w.action, "Start next leg")
        XCTAssertTrue(NextLegNudge.words(line: "", stop: "Stop A").body.contains("the next ride"))
    }

    // MARK: A4 honest words on the quiet short-leg notice

    func test_a4_shortWordsLocal() {
        XCTAssertEqual(ShortLeg.words(stop: "Stop A").body, "Stop A is next. A short ride: this is your reminder, no alarm.")
        XCTAssertEqual(ShortLeg.words(stop: "Stop A", ringsByTime: false).body, ShortLeg.words(stop: "Stop A").body)
        let w = ShortLeg.words(stop: "", ringsByTime: true)
        XCTAssertEqual(w.title, "Get off at the next stop")
        XCTAssertTrue(w.body.hasPrefix("Your stop is next."))
        XCTAssertFalse(w.body.contains("no alarm"))
    }

    // MARK: C2 trip end, Android's composition mirrored (not wired)

    private func look(legAt: Int = 0, firstLeg: Int = 0, vehicle: Bool = false, asleep: Bool = true, awake: Bool = false,
                      standing: Double? = 0, toStart: Double? = 100, toFirstStop: Double? = 900, accuracy: Double = 20,
                      toStop: Double? = 20_000, offRoad: Double? = nil, now: Double = 4000) -> TripEnd.Look {
        TripEnd.Look(legAt: legAt, firstLeg: firstLeg, vehicleFound: vehicle, asleep: asleep, awake: awake, legStart: 0,
                     departure: 0, standingSince: standing, listed: [], toStart: toStart, toFirstStop: toFirstStop,
                     accuracy: accuracy, metresToStop: toStop, wakeMetres: 2000, offRoad: offRoad, now: now)
    }

    func test_c2_decideLocal() {
        XCTAssertEqual(TripEnd.decide(look(legAt: 1)), TripEnd.whyChange, "a change leg asleep, an hour on")
        XCTAssertEqual(TripEnd.decide(look()), TripEnd.whyFirst, "the first leg not boarded, far from its first stop")
        XCTAssertNil(TripEnd.decide(look(toFirstStop: 150)), "standing at its first stop")
        XCTAssertNil(TripEnd.decide(look(toFirstStop: 210, accuracy: 20)), "within 200 m once the accuracy is taken off")
        XCTAssertNil(TripEnd.decide(look(asleep: false, awake: true, standing: 2000, toStart: 3000, toFirstStop: 50)),
                     "after the alarm, near the leg's first stop but far from the trip's start")
        XCTAssertEqual(TripEnd.decide(look(asleep: false, awake: true, standing: 2000, toStart: 400, toFirstStop: 50)),
                       TripEnd.whyAlarm, "after the alarm, near the trip's start, 20 min still")
        XCTAssertNil(TripEnd.decide(look(asleep: false, awake: true, standing: 2000, toStart: 3000, offRoad: 100)),
                     "on the leg's road")
        XCTAssertNil(TripEnd.decide(look(vehicle: true)), "a vehicle found")
        XCTAssertEqual(TripEnd.where(legAt: 2, firstLeg: 1, vehicleFound: false, asleep: true, awake: false), .change)
        XCTAssertEqual(TripEnd.where(legAt: 1, firstLeg: 1, vehicleFound: false, asleep: true, awake: false), .first)
        XCTAssertNil(TripEnd.where(legAt: 1, firstLeg: 1, vehicleFound: false, asleep: false, awake: false))
    }
}
