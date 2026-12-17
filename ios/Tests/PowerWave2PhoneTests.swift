import XCTest

/// (0.56.2, power wave P3 "medium effort", PLAN wave 2) The iPhone's own P3 rules with their guards: the look after
/// leaving a station on rough GPS only on foot by Motion & Fitness (`RegionLookGPS`, 2.3), the first stop's rough wait
/// in the GPS plan (2.1), the lively bits that calm down (`CalmMotion`, 2.8) and the maps' pace (`MapPace`, 2.8). The
/// rules both apps share are checked against docs/ in PowerSaveTests and PowerWave2Tests. Made-up numbers only.
final class PowerWave2PhoneTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }
    private func fix(_ t: Double, accuracy: Double = 30, speed: Double = 0) -> Fix {
        Fix(t: at(t), p: GeoPoint(lat: 52.0, lon: 5.0), accuracy: accuracy, speed: speed, course: -1)
    }
    private func motion(_ k: MotionKind, _ c: MotionConfidence = .high) -> MotionNow {
        MotionNow(kind: k, confidence: c, since: at(0), at: at(0))
    }

    // MARK: RegionLookGPS (2.3)

    private typealias LookState = RegionLookGPS.State

    func test_regionLook_roughOnlyAfterThreeLooksOnFoot() {
        var s = LookState()
        s = RegionLookGPS.step(s, afoot: true, wakes: false)
        XCTAssertFalse(s.rough)
        s = RegionLookGPS.step(s, afoot: true, wakes: false)
        XCTAssertFalse(s.rough)
        s = RegionLookGPS.step(s, afoot: true, wakes: false)
        XCTAssertTrue(s.rough)
        XCTAssertEqual(s.done, 3)
        XCTAssertFalse(s.woke)
        XCTAssertEqual(RegionLookGPS.lookCount(s), 10)
        // a look that can't tell, or says anything but on foot, starts the count again
        var t = LookState()
        for afoot in [true, true, false, true, true] { t = RegionLookGPS.step(t, afoot: afoot, wakes: false) }
        XCTAssertFalse(t.rough)
        t = RegionLookGPS.step(t, afoot: true, wakes: false)
        XCTAssertTrue(t.rough)
        // something like a bus (or a bus found) on a look: the count starts again
        var u = LookState()
        for w in [false, false, true, false, false] { u = RegionLookGPS.step(u, afoot: true, wakes: w) }
        XCTAssertFalse(u.rough)
        XCTAssertFalse(u.woke)                       // never rough yet: no extra looks
    }

    /// Motion's word: only walking, running or cycling, sure of it, is on foot. Standing still (maybe at a stop),
    /// "automotive", unknown, low confidence or no Motion at all: the best.
    func test_regionLook_onFootByMotionOnly() {
        XCTAssertTrue(MotionRules.afoot(motion(.walking)))
        XCTAssertTrue(MotionRules.afoot(motion(.running, .medium)))
        XCTAssertTrue(MotionRules.afoot(motion(.cycling)))
        let others: [MotionNow?] = [motion(.stationary), motion(.automotive), motion(.unknown), motion(.walking, .low), nil]
        for m in others {
            XCTAssertFalse(MotionRules.afoot(m), "\(String(describing: m))")
        }
        XCTAssertTrue(RegionLookGPS.wakes(motion: motion(.automotive, .medium), fixes: [], now: at(100), suspect: false))
        XCTAssertTrue(RegionLookGPS.wakes(motion: motion(.walking), fixes: [], now: at(100), suspect: true))
        XCTAssertFalse(RegionLookGPS.wakes(motion: motion(.walking), fixes: [], now: at(100), suspect: false))
    }

    func test_regionLook_holdLeavesRoughAtOnce() {
        var rough = LookState()
        for _ in 0..<3 { rough = RegionLookGPS.step(rough, afoot: true, wakes: false) }
        XCTAssertEqual(RegionLookGPS.hold(rough, afoot: true, wakes: false), rough)
        // standing still (Motion: stationary), Motion unsure, or something like a bus: the best at once, 2 more looks
        for (afoot, wakes) in [(false, false), (true, true), (false, true)] {
            let h = RegionLookGPS.hold(rough, afoot: afoot, wakes: wakes)
            XCTAssertFalse(h.rough)
            XCTAssertTrue(h.woke)
            XCTAssertEqual(h.wokeAt, 3)
            XCTAssertEqual(RegionLookGPS.lookCount(h), 12)
            XCTAssertGreaterThan(RegionLookGPS.endAfter(h), RegionLookGPS.cutoff)
        }
        // not rough: nothing to leave
        XCTAssertEqual(RegionLookGPS.hold(LookState(), afoot: false, wakes: true), LookState())
        // a look that says not on foot while rough: the best, with the extra looks
        let next = RegionLookGPS.step(rough, afoot: false, wakes: false)
        XCTAssertFalse(next.rough)
        XCTAssertTrue(next.woke)
        XCTAssertEqual(RegionLookGPS.endAfter(LookState()), 10 * 60)
    }

    /// Woke late in the look: never fewer than 2 looks after it, 14 at most.
    func test_regionLook_twoLooksAfterWaking() {
        var s = LookState()
        for _ in 0..<11 { s = RegionLookGPS.step(s, afoot: true, wakes: false) }
        XCTAssertTrue(s.rough)
        XCTAssertEqual(RegionLookGPS.lookCount(s), 10)          // (the host's loop runs on while rough looks)
        s = RegionLookGPS.hold(s, afoot: false, wakes: false)
        XCTAssertEqual(RegionLookGPS.lookCount(s), 13)
        var late = s
        for _ in 0..<3 { late = RegionLookGPS.step(late, afoot: true, wakes: false) }
        late = RegionLookGPS.hold(late, afoot: true, wakes: true)
        XCTAssertEqual(RegionLookGPS.lookCount(late), RegionLookGPS.mostLooks)
        XCTAssertLessThanOrEqual(Double(RegionLookGPS.mostLooks) * MotionRules.regionLookUsual, RegionLookGPS.endAfter(late))
    }

    func test_regionLook_fastByOwnSpeedOnlyRecent() {
        let now = at(100)
        XCTAssertTrue(RegionLookGPS.fast([fix(90, speed: 2.5)], now: now))
        XCTAssertTrue(RegionLookGPS.fast([fix(41, speed: 9)], now: now))
        // older than the minute, an unknown speed (-1), or a fix of 200 m or worse: says nothing by its own speed
        XCTAssertFalse(RegionLookGPS.fast([fix(20, speed: 9)], now: now))
        XCTAssertFalse(RegionLookGPS.fast([fix(95, speed: -1)], now: now))
        XCTAssertFalse(RegionLookGPS.fast([fix(95, accuracy: 250, speed: 9)], now: now))
        XCTAssertFalse(RegionLookGPS.fast([fix(95, speed: -1), fix(20, speed: 30)], now: now))
        XCTAssertFalse(RegionLookGPS.fast([fix(80, speed: 0.4), fix(95, speed: 1.1)], now: now))
        XCTAssertEqual(RegionLookGPS.busSpeed, 2.5)
    }

    private func along(_ t: Double, metres: Double, accuracy: Double, speed: Double = -1) -> Fix {
        Fix(t: at(t), p: GeoPoint(lat: 52.0 + metres / 110_540.0, lon: 5.0), accuracy: accuracy, speed: speed, course: -1)
    }

    /// Rough fixes have no speed of their own; two of them far enough apart still say a bus (beyond both accuracies), and
    /// so does the matcher's own floor (the distance from the oldest of its fixes over the time).
    func test_regionLook_fastBetweenRoughFixes() {
        // 65 m fixes 40 s apart at 6 m/s: 240 m, less 130, over 40 s: 2.75 m/s
        XCTAssertTrue(RegionLookGPS.fast([along(50, metres: 0, accuracy: 65), along(90, metres: 240, accuracy: 65)], now: at(95)))
        // at a walk (1.4 m/s) they say nothing
        XCTAssertFalse(RegionLookGPS.fast([along(10, metres: 0, accuracy: 65), along(50, metres: 56, accuracy: 65),
                                           along(90, metres: 112, accuracy: 65)], now: at(95)))
        // the matcher's floor: 100 m fixes over 2 minutes, 400 m: 3.3 m/s
        XCTAssertTrue(RegionLookGPS.fast([along(0, metres: 0, accuracy: 100), along(60, metres: 150, accuracy: 100),
                                          along(120, metres: 400, accuracy: 100)], now: at(120)))
        // fixes of 150 m or worse never count between two
        XCTAssertFalse(RegionLookGPS.fast([along(50, metres: 0, accuracy: 160), along(90, metres: 900, accuracy: 160)], now: at(95)))
    }

    /// The look replayed second by second: GPS rough or the best by the rule, its fixes as iOS gives them (the best: a
    /// fix every 5 s, 10 m, its own speed; rough: a fix each 50 m you move, `roughAccuracy`, no speed of its own), looks
    /// 35 s apart (`step` after each), `hold` on each fix and each second Motion may have spoken. The trip starts on the
    /// second look in a row that has 20 s or more of the best GPS on the bus behind it (the matcher's 3 fixes over 20 s,
    /// the region's same best twice). Returns when it went rough, the first second of the best after boarding, and the
    /// look that started the trip (nil: none).
    private func replayLook(board: Double, roughAccuracy: Double, motionAt: (Double) -> MotionNow?,
                            walkUntil: Double? = nil) -> (roughFrom: Double?, bestAgain: Double?, startLook: Int?) {
        var s = LookState()
        var fixes: [Fix] = []
        var pos = 0.0, lastRoughPos = -1000.0, lastBestFix = -1000.0
        var roughFrom: Double?, bestAgain: Double?, bestSince: Double? = 0
        var onBest = 0
        var t = 0.0
        var look = 0
        while look < RegionLookGPS.lookCount(s), t < 20 * 60 {
            t += 1
            let speed: Double = t >= board ? 6 : (t <= (walkUntil ?? board) ? 1.4 : 0)
            pos += speed
            if s.rough {
                if pos - lastRoughPos >= 50 { fixes.append(along(t, metres: pos, accuracy: roughAccuracy)); lastRoughPos = pos }
            } else if t - lastBestFix >= 5 {
                fixes.append(along(t, metres: pos, accuracy: 10, speed: speed)); lastBestFix = t
            }
            let m = motionAt(t)
            let wasRough = s.rough
            s = RegionLookGPS.hold(s, afoot: MotionRules.afoot(m),
                                   wakes: RegionLookGPS.wakes(motion: m, fixes: fixes, now: at(t), suspect: false))
            if t.truncatingRemainder(dividingBy: MotionRules.regionLookUsual) == 0 {
                look += 1
                let bestBehind: Bool = !s.rough && (bestSince.map { t - $0 >= 20 } ?? false)
                let onBus: Bool = t - board >= 20
                onBest = bestBehind && onBus ? onBest + 1 : 0
                if onBest >= 2 { return (roughFrom, bestAgain, look) }
                s = RegionLookGPS.step(s, afoot: MotionRules.afoot(m),
                                       wakes: RegionLookGPS.wakes(motion: m, fixes: fixes, now: at(t), suspect: false) || (bestBehind && onBus))
            }
            if s.rough, !wasRough || roughFrom == nil { roughFrom = roughFrom ?? t; bestSince = nil; lastRoughPos = pos }
            if !s.rough, bestSince == nil { bestSince = t; if t >= board, bestAgain == nil { bestAgain = t } }
        }
        return (roughFrom, bestAgain, nil)
    }

    /// The review's case: you walk out (Motion walking) and board a city bus late in the look; Motion goes on saying
    /// walking for two minutes, the rough fixes have no speed (65 m Wi-Fi, or 100 m). Each bus the look started before
    /// P3 (the best all along: no Motion) it still starts, inside the look with its extra looks, and the best comes back
    /// within a minute of boarding.
    func test_regionLook_aBusAfterAWalkStillStartsTheTrip() {
        for acc in [65.0, 100.0] {
            var started = 0
            for board in stride(from: 150.0, through: 345.0, by: 15) {
                let before = replayLook(board: board, roughAccuracy: acc, motionAt: { _ in nil })
                XCTAssertNil(before.roughFrom)
                let r = replayLook(board: board, roughAccuracy: acc,
                                   motionAt: { t in t < board + 120 ? self.motion(.walking) : self.motion(.automotive) })
                XCTAssertEqual(r.roughFrom, 3 * MotionRules.regionLookUsual, "\(acc) \(board)")
                guard before.startLook != nil else { continue }
                started += 1
                XCTAssertNotNil(r.bestAgain, "\(acc) \(board)")
                XCTAssertLessThanOrEqual((r.bestAgain ?? .infinity) - board, 60, "\(acc) \(board)")
                XCTAssertNotNil(r.startLook, "the trip starts: \(acc) \(board)")
                XCTAssertLessThanOrEqual(r.startLook ?? 99, RegionLookGPS.mostLooks)
            }
            XCTAssertGreaterThanOrEqual(started, 8, "\(acc)")
        }
    }

    /// You walk out, then stand at the stop (Motion: stationary): the best at once, before any bus.
    func test_regionLook_standingAtTheStopIsTheBest() {
        let r = replayLook(board: 300, roughAccuracy: 65, motionAt: { t in
            t < 200 ? self.motion(.walking) : t < 300 ? self.motion(.stationary) : self.motion(.stationary, .medium)
        }, walkUntil: 200)
        XCTAssertEqual(r.roughFrom, 105)
        XCTAssertNotNil(r.startLook)
        // no Motion at all: the best all along (never rough), as before
        let none = replayLook(board: 200, roughAccuracy: 65, motionAt: { _ in nil })
        XCTAssertNil(none.roughFrom)
        XCTAssertNotNil(none.startLook)
    }

    func test_regionLook_gpsPolicy() {
        // rough: 100 m, a fix every 50 m; else the best, as before
        XCTAssertEqual(GPSPolicy.plan(phase: .idle, demo: false, going: false, lineWatch: false, regionLook: true, regionRough: true),
                       .coarse(50))
        XCTAssertEqual(GPSPolicy.plan(phase: .idle, demo: false, going: false, lineWatch: false, regionLook: true), .best(25))
        // only the look: never a trip, never Fastest trip, never a line watch
        XCTAssertEqual(GPSPolicy.plan(phase: .idle, demo: false, going: false, lineWatch: true, regionLook: false, regionRough: true),
                       .coarse(30))
        XCTAssertEqual(GPSPolicy.plan(phase: .idle, demo: false, going: true, lineWatch: false, regionLook: true, regionRough: true),
                       .best(10))
        for ph in [GPSPolicy.Phase.riding, .transfer] {
            XCTAssertEqual(GPSPolicy.plan(phase: ph, demo: false, going: false, lineWatch: false, regionLook: true, regionRough: true),
                           .best(25), "\(ph)")
        }
    }

    // MARK: WatchEnd, the iPhone's guards (2.2, P3 review)

    /// iOS sends no fix while you stand still: an older fix still says where you are while the GPS has run with a
    /// distance filter since it (its accuracy plus the filter); without one, an old fix is no usable fix (the watch goes on).
    func test_watchEnd_phoneAccuracy() {
        XCTAssertEqual(WatchEnd.phoneAccuracy(age: 30, accuracy: 20, filterSince: nil), 20)
        XCTAssertEqual(WatchEnd.phoneAccuracy(age: 120, accuracy: 20, filterSince: nil), 20)
        XCTAssertEqual(WatchEnd.phoneAccuracy(age: 121, accuracy: 20, filterSince: nil), -1)
        XCTAssertEqual(WatchEnd.phoneAccuracy(age: 1800, accuracy: 20, filterSince: 50), 70)
        XCTAssertEqual(WatchEnd.phoneAccuracy(age: 1800, accuracy: 20, filterSince: 0), -1)
        XCTAssertEqual(WatchEnd.phoneAccuracy(age: 30, accuracy: -1, filterSince: 50), -1)
        // a still, filtered GPS with a fix half an hour old, at home 2 km from every stop: it ends
        let acc = WatchEnd.phoneAccuracy(age: 1800, accuracy: 30, filterSince: 50)
        XCTAssertTrue(WatchEnd.away(left: true, sinceAnchor: 3600, nearestStop: 2000, accuracy: acc, calmFor: 1800, deadlineIn: nil))
        // 450 m from the nearest stop with that fix: 450 - 80 is not beyond 400, it goes on
        XCTAssertFalse(WatchEnd.away(left: true, sinceAnchor: 3600, nearestStop: 450, accuracy: acc, calmFor: 1800, deadlineIn: nil))
        // the same fix without a filter since it: no usable fix, it goes on
        let none = WatchEnd.phoneAccuracy(age: 1800, accuracy: 30, filterSince: nil)
        XCTAssertFalse(WatchEnd.away(left: true, sinceAnchor: 3600, nearestStop: 2000, accuracy: none, calmFor: 1800, deadlineIn: nil))
    }

    func test_watchEnd_phoneMay() {
        XCTAssertTrue(WatchEnd.phoneMay(lookingOff: false, online: true, answerAge: 40))
        XCTAssertTrue(WatchEnd.phoneMay(lookingOff: false, online: true, answerAge: 300))
        XCTAssertFalse(WatchEnd.phoneMay(lookingOff: false, online: true, answerAge: 301))      // an old answer
        XCTAssertFalse(WatchEnd.phoneMay(lookingOff: false, online: true, answerAge: nil))      // none, or a saved one
        XCTAssertFalse(WatchEnd.phoneMay(lookingOff: true, online: true, answerAge: 40))        // keep looking, screen off
        XCTAssertFalse(WatchEnd.phoneMay(lookingOff: false, online: false, answerAge: 40))      // offline
    }

    /// Walking to a farther stop after missing the bus: getting 100 m or more nearer to it in 2 to 5 minutes holds the
    /// watch; standing still somewhere does not.
    func test_watchEnd_nearer() {
        let now = at(1000)
        // walking at 1.4 m/s towards a stop 900 m off: 3 minutes ago it was 250 m further
        var walk: [(t: Date, metres: Double)] = []
        for k in stride(from: 360.0, through: 6, by: -6) { walk.append((t: at(1000 - k), metres: 900 + 1.4 * k)) }
        XCTAssertTrue(WatchEnd.nearer(walk, metres: 900, now: now))
        // standing at home: the same distance all along
        let still: [(t: Date, metres: Double)] = stride(from: 360.0, through: 6, by: -6).map { (t: at(1000 - $0), metres: 1200) }
        XCTAssertFalse(WatchEnd.nearer(still, metres: 1200, now: now))
        // walking away from the stops
        let away: [(t: Date, metres: Double)] = stride(from: 360.0, through: 6, by: -6).map { (t: at(1000 - $0), metres: 1200 - 1.4 * $0) }
        XCTAssertFalse(WatchEnd.nearer(away, metres: 1200, now: now))
        // 99 m nearer: not yet
        XCTAssertFalse(WatchEnd.nearer([(t: at(800), metres: 1299)], metres: 1200, now: now))
        XCTAssertTrue(WatchEnd.nearer([(t: at(800), metres: 1300)], metres: 1200, now: now))
        // nothing logged 2 to 5 minutes ago, or not known now: the watch goes on
        XCTAssertTrue(WatchEnd.nearer([(t: at(950), metres: 5000)], metres: 1200, now: now))
        XCTAssertTrue(WatchEnd.nearer([], metres: 1200, now: now))
        XCTAssertTrue(WatchEnd.nearer(still, metres: nil, now: now))
    }

    /// The ways on screen count among the watch's stops only near where the watch began: a way planned from wherever you
    /// went boards near you, and would keep every watch going.
    func test_watchEnd_keepsStartOnlyNearWhereItBegan() {
        XCTAssertTrue(WatchEnd.keepsStart(fromStart: 0, accuracy: 20))
        XCTAssertTrue(WatchEnd.keepsStart(fromStart: 400, accuracy: 20))
        XCTAssertFalse(WatchEnd.keepsStart(fromStart: 401, accuracy: 20))
        XCTAssertFalse(WatchEnd.keepsStart(fromStart: 3000, accuracy: 20))      // cycled away: its ways from there say nothing
        XCTAssertFalse(WatchEnd.keepsStart(fromStart: 100, accuracy: 250))
        XCTAssertFalse(WatchEnd.keepsStart(fromStart: nil, accuracy: 20))
        // 3 km from where it began, its fixed stops 3 km away, a way from here boarding 150 m off: it ends (that way is
        // not one of its stops)
        XCTAssertTrue(WatchEnd.away(left: true, sinceAnchor: 3600, nearestStop: 3000, accuracy: 20, calmFor: 900, deadlineIn: nil))
    }

    // MARK: CalmMotion (2.8)

    // MARK: the first stop's rough wait (2.1)

    func test_firstStop_gpsPolicy() {
        func plan(_ ph: GPSPolicy.Phase, demo: Bool = false, waitLow: Bool = false, rideReduced: Bool = false, low: Bool) -> GPSPolicy.Plan {
            GPSPolicy.plan(phase: ph, demo: demo, going: false, lineWatch: false, regionLook: false, waitLow: waitLow,
                           rideReduced: rideReduced, firstStopLow: low)
        }
        XCTAssertEqual(plan(.riding, low: true), .coarse(ChangeWait.filter))
        XCTAssertTrue(plan(.riding, low: true).background)
        XCTAssertEqual(plan(.riding, low: false), .best(25))
        XCTAssertEqual(plan(.riding, waitLow: true, low: true), .coarse(50))           // Motion's own wait as before
        XCTAssertEqual(plan(.transfer, low: true), .best(25))                          // only a leg's first stop
        XCTAssertEqual(plan(.idle, low: true), .off)
        XCTAssertEqual(plan(.riding, demo: true, low: true), .off)
    }

    func test_calmMotion_stopsAfterAFewSeconds() {
        XCTAssertTrue(CalmMotion.moving(reduceMotion: false, startedAgo: 0))
        XCTAssertTrue(CalmMotion.moving(reduceMotion: false, startedAgo: CalmMotion.loopFor - 0.1))
        XCTAssertFalse(CalmMotion.moving(reduceMotion: false, startedAgo: CalmMotion.loopFor))
        XCTAssertFalse(CalmMotion.moving(reduceMotion: false, startedAgo: 3600))
        XCTAssertFalse(CalmMotion.moving(reduceMotion: false, startedAgo: nil))
        XCTAssertFalse(CalmMotion.moving(reduceMotion: false, startedAgo: -1))
        XCTAssertTrue(CalmMotion.moving(reduceMotion: false, startedAgo: 2, limit: CalmMotion.bobFor))
        XCTAssertFalse(CalmMotion.moving(reduceMotion: false, startedAgo: 3, limit: CalmMotion.bobFor))
        // "a few seconds": never longer than 10
        for s in [CalmMotion.loopFor, CalmMotion.bobFor, CalmMotion.songFor] { XCTAssertLessThanOrEqual(s, 10) }
        XCTAssertGreaterThan(CalmMotion.barsInterval, 0.05)
        XCTAssertEqual(CalmMotion.nanos(1.5), 1_500_000_000)
        XCTAssertEqual(CalmMotion.nanos(-2), 0)
    }

    func test_calmMotion_reduceMotionNeverMoves() {
        XCTAssertFalse(CalmMotion.moves(reduceMotion: true))
        XCTAssertTrue(CalmMotion.moves(reduceMotion: false))
        XCTAssertFalse(CalmMotion.moving(reduceMotion: true, startedAgo: 0))
    }

    // MARK: WidgetPace, iPhone only (2.4): What to wear, and Near me's fix

    func test_widgetPace_wearRarerAtNightNeverPastSix() {
        XCTAssertEqual(WidgetPace.wear(minute: 600), 30 * 60)              // by day as before
        XCTAssertEqual(WidgetPace.wear(minute: 1379), 30 * 60)
        XCTAssertEqual(WidgetPace.wear(minute: 1380), 2 * 3600)            // night: 2 hours at most
        XCTAssertEqual(WidgetPace.wear(minute: 0), 2 * 3600)
        XCTAssertEqual(WidgetPace.wear(minute: 270), 90 * 60)              // at the night's end
        XCTAssertEqual(WidgetPace.wear(minute: 345), 30 * 60)              // never under the day's 30 minutes
        XCTAssertEqual(WidgetPace.wear(minute: 360), 30 * 60)
        for m in stride(from: 0, to: 24 * 60, by: 5) {
            let w: TimeInterval = WidgetPace.wear(minute: m)
            XCTAssertGreaterThanOrEqual(w, WidgetPace.wearEvery, "\(m)")
            XCTAssertLessThanOrEqual(w, WidgetPace.nightMost, "\(m)")
            guard WidgetPace.night(minute: m), w > WidgetPace.wearEvery else { continue }
            // a longer night reload never reaches past 06:00
            let from: Int = m < WidgetPace.nightTo ? m : m - 24 * 60
            XCTAssertLessThanOrEqual(from + Int(w / 60), WidgetPace.nightTo, "\(m)")
        }
    }

    func test_widgetPace_nearFixAge() {
        XCTAssertEqual(WidgetPace.nearFixAge(minute: 600), 10 * 60)        // by day as before
        XCTAssertEqual(WidgetPace.nearFixAge(minute: 360), 10 * 60)
        XCTAssertEqual(WidgetPace.nearFixAge(minute: 0), 30 * 60)          // at night
        XCTAssertEqual(WidgetPace.nearFixAge(minute: 1380), 30 * 60)
        XCTAssertEqual(WidgetPace.nearFixAge(minute: 359), 30 * 60)
    }

    // MARK: MapPace (2.8)

    func test_mapPace() {
        XCTAssertEqual(MapPace.every(active: true, lowPower: false, reduceMotion: false), 2)
        XCTAssertEqual(MapPace.every(active: true, lowPower: true, reduceMotion: false), 3)
        XCTAssertEqual(MapPace.every(active: true, lowPower: false, reduceMotion: true), 3)
        XCTAssertEqual(MapPace.every(active: false, lowPower: false, reduceMotion: false), MapPace.paused)
        XCTAssertTrue(MapPace.slides(active: true, lowPower: false, reduceMotion: false))
        XCTAssertFalse(MapPace.slides(active: true, lowPower: true, reduceMotion: false))
        XCTAssertFalse(MapPace.slides(active: true, lowPower: false, reduceMotion: true))
        XCTAssertFalse(MapPace.slides(active: false, lowPower: false, reduceMotion: false))
        // the home map: 2 s as before, 4 s in Low Power Mode, nothing moving: it waits
        XCTAssertEqual(MapPace.home(moving: true, lowPower: false), 2)
        XCTAssertEqual(MapPace.home(moving: true, lowPower: true), 4)
        XCTAssertEqual(MapPace.home(moving: false, lowPower: false), 3600)
        // never faster than before (the sliding maps drew every second, the home map every 2 s)
        for a in [true, false] { for l in [true, false] { for r in [true, false] {
            XCTAssertGreaterThanOrEqual(MapPace.every(active: a, lowPower: l, reduceMotion: r), 1)
        } } }
    }
}
