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

    func test_regionLook_roughOnlyOnFootByMotion() {
        let now = at(100)
        let still = [fix(80, speed: 0.4), fix(95, speed: 1.1)]
        XCTAssertTrue(RegionLookGPS.rough(motion: motion(.walking), fixes: still, now: now, suspect: false))
        XCTAssertTrue(RegionLookGPS.rough(motion: motion(.running, .medium), fixes: still, now: now, suspect: false))
        XCTAssertTrue(RegionLookGPS.rough(motion: motion(.cycling), fixes: still, now: now, suspect: false))
        XCTAssertTrue(RegionLookGPS.rough(motion: motion(.stationary), fixes: [], now: now, suspect: false))
    }

    func test_regionLook_theBestWhenMotionIsNotSure() {
        let now = at(100)
        // Motion off or nothing to go by, unknown, or only low confidence: the best, as before
        XCTAssertFalse(RegionLookGPS.rough(motion: nil, fixes: [], now: now, suspect: false))
        XCTAssertFalse(RegionLookGPS.rough(motion: motion(.unknown), fixes: [], now: now, suspect: false))
        XCTAssertFalse(RegionLookGPS.rough(motion: motion(.walking, .low), fixes: [], now: now, suspect: false))
    }

    func test_regionLook_theBestAtBusSpeedOrInAVehicle() {
        let now = at(100)
        XCTAssertFalse(RegionLookGPS.rough(motion: motion(.automotive), fixes: [], now: now, suspect: false))
        XCTAssertFalse(RegionLookGPS.rough(motion: motion(.automotive, .medium), fixes: [], now: now, suspect: false))
        // a bus or train's speed suspected by the fixes (rough fixes far apart): the best, whatever Motion says
        XCTAssertFalse(RegionLookGPS.rough(motion: motion(.walking), fixes: [], now: now, suspect: true))
        // a fix at the matcher's floor (2.5 m/s) in the last minute: the best
        XCTAssertFalse(RegionLookGPS.rough(motion: motion(.walking), fixes: [fix(90, speed: 2.5)], now: now, suspect: false))
        XCTAssertFalse(RegionLookGPS.rough(motion: motion(.stationary), fixes: [fix(41, speed: 9)], now: now, suspect: false))
        XCTAssertEqual(RegionLookGPS.busSpeed, 2.5)
    }

    func test_regionLook_onlyRecentKnownSpeedsCount() {
        let now = at(100)
        // older than the minute: it says nothing now; an unknown speed (-1) is no speed
        XCTAssertTrue(RegionLookGPS.rough(motion: motion(.walking), fixes: [fix(20, speed: 9)], now: now, suspect: false))
        XCTAssertTrue(RegionLookGPS.rough(motion: motion(.walking), fixes: [fix(95, speed: -1)], now: now, suspect: false))
        XCTAssertFalse(RegionLookGPS.fast([fix(95, speed: -1), fix(20, speed: 30)], now: now))
        XCTAssertTrue(RegionLookGPS.fast([fix(40, speed: 3)], now: now))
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

    /// The look keeps its 10 looks: a walk out of the door and onto a bus three minutes later still gets the best GPS
    /// from the first fix at bus speed (one rough fix later at most), well inside the look.
    func test_regionLook_aBusAfterAWalkStillGetsTheBest() {
        var fixes: [Fix] = []
        var firstBest: Double?
        var t = 0.0
        while t <= 360 {
            let onBus = t >= 180
            // on foot a rough fix every 35 s (50 m at a walk); on the bus every 5 s at 9 m/s
            if onBus ? Int(t) % 5 == 0 : Int(t) % 35 == 0 { fixes.append(fix(t, accuracy: onBus ? 65 : 80, speed: onBus ? 9 : 1.3)) }
            let m = motion(onBus && t >= 240 ? .automotive : .walking)
            if !RegionLookGPS.rough(motion: m, fixes: fixes, now: at(t), suspect: false), firstBest == nil { firstBest = t }
            t += 1
        }
        XCTAssertNotNil(firstBest)
        XCTAssertLessThanOrEqual(firstBest ?? .infinity, 185)
        XCTAssertLessThan(firstBest ?? .infinity, 10 * MotionRules.regionLookUsual)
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
