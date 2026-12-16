import XCTest

/// (0.56.1, power wave P2 "safe quick wins", Android `PowerSaveTest`) The saving rules both apps share, against
/// docs/power-save-vectors.json (Android checks the same file): the watch's rough GPS while you stand (`GoGPS`), the 2 MB
/// file's pace (`TripUpdatesPace`), when the logs are written (`LogWrite`) and the log share's network (`LogShareNet`);
/// P2's budgets in docs/power-vectors.json; and the iPhone's own P2 rules with their guards: a look only looked at ends
/// once you leave the app (`LookEnd`), the reckon timer never later (`DeadReckon.nextStep`), the beat only while shared
/// (`LiveBeat.timer`), the watchdog parked behind the screen (`ParkGate`), screen loops only while seen (`ScreenPace`),
/// a dead line watch ends (`LineWatchEnd`), lighter GPS while walking to the stop (`GoGPS.walking`). Made-up numbers only.
final class PowerSaveTests: XCTestCase {
    private var v: [String: Any] = [:]
    private var budgets: [String: Any] = [:]

    private func load(_ name: String) throws -> [String: Any] {
        let url = Bundle(for: Self.self).url(forResource: name, withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/\(name).json")
        let d = try Data(contentsOf: url)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    override func setUpWithError() throws {
        v = try load("power-save-vectors")
        budgets = (try load("power-vectors")["budgets"] as? [String: Any]) ?? [:]
    }

    private func num(_ x: Any?) -> Double? { (x as? NSNumber)?.doubleValue }
    private func flag(_ x: Any?) -> Bool { (x as? NSNumber)?.boolValue ?? false }
    private func obj(_ x: Any?) -> [String: Any] { (x as? [String: Any]) ?? [:] }
    private func items(_ x: Any?) -> [[String: Any]] { (x as? [[String: Any]]) ?? [] }
    private func name(_ c: [String: Any]) -> String { (c["name"] as? String) ?? "\(c)" }

    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }
    private func fix(_ t: Double, lat: Double = 52.0, lon: Double = 5.0, accuracy: Double = 20, speed: Double = 0) -> Fix {
        Fix(t: at(t), p: GeoPoint(lat: lat, lon: lon), accuracy: accuracy, speed: speed, course: -1)
    }

    // MARK: GoGPS (1.2's shared rule; iOS has had it since 0.20.7)

    func test_goGPS_vectors() {
        let g = obj(v["goGPS"])
        let c = obj(g["constants"])
        XCTAssertEqual(num(c["farLead"]), GoGPS.farLead)
        XCTAssertEqual(num(c["movingSpeed"]), GoGPS.movingSpeed)
        XCTAssertEqual(num(c["spread"]), GoGPS.spread)
        XCTAssertEqual(num(c["window"]), GoGPS.window)
        XCTAssertEqual(num(c["maxAccuracy"]), GoGPS.maxAccuracy)
        XCTAssertGreaterThan(items(g["standing"]).count, 5)
        for e in items(g["standing"]) {
            let fixes = items(e["fixes"]).map { f in
                fix(num(f["t"]) ?? 0, lat: num(f["lat"]) ?? 0, lon: num(f["lon"]) ?? 0, accuracy: num(f["accuracy"]) ?? -1, speed: num(f["speed"]) ?? -1)
            }
            XCTAssertEqual(GoGPS.standing(fixes, now: at(num(e["now"]) ?? 0)), flag(e["want"]), name(e))
        }
        for e in items(g["coarse"]) {
            XCTAssertEqual(GoGPS.coarse(leaveIn: num(e["leaveIn"]), standing: flag(e["standing"])), flag(e["want"]), name(e))
        }
        for e in items(g["rough"]) {
            XCTAssertEqual(GoGPS.rough(leaveIn: num(e["leaveIn"]), standing: flag(e["standing"]), suspect: flag(e["suspect"])),
                           flag(e["want"]), name(e))
        }
    }

    /// docs/power-vectors.json `budgets.watchStanding`: a 45-minute watch standing still runs the best GPS only for the
    /// last 12 minutes.
    func test_watchStandingBudget() {
        let leave = 2700.0
        var fixes: [Fix] = []
        var full = 0.0
        var s = 0.0
        while s < leave {
            while Double(fixes.count) * 20 <= s { fixes.append(fix(Double(fixes.count) * 20, accuracy: 30, speed: 0)) }
            if !GoGPS.rough(leaveIn: leave - s, standing: GoGPS.standing(fixes, now: at(s)), suspect: false) { full += 5 }
            s += 5
        }
        XCTAssertLessThanOrEqual(full, num(obj(budgets["watchStanding"])["maxFullGPS"]) ?? 0)
        XCTAssertEqual(full, 720)
    }

    // MARK: TripUpdatesPace (1.3)

    func test_tripUpdatesPace_vectors() {
        let p = obj(v["tripUpdatesPace"])
        let c = obj(p["constants"])
        XCTAssertEqual(num(c["near"]), TripUpdatesPace.near)
        XCTAssertEqual(num(c["far"]), TripUpdatesPace.far)
        XCTAssertEqual(num(c["nearIn"]), TripUpdatesPace.nearIn)
        for e in items(p["every"]) {
            XCTAssertEqual(TripUpdatesPace.every(onScreen: flag(e["onScreen"]), departIn: num(e["departIn"])), num(e["want"]), name(e))
        }
        for e in items(p["due"]) {
            XCTAssertEqual(TripUpdatesPace.due(lastAsk: num(e["lastAsk"]), now: num(e["now"]) ?? 0, onScreen: flag(e["onScreen"]),
                                               departIn: num(e["departIn"])), flag(e["want"]), name(e))
        }
        // near and on screen nothing slows: the pace the ride's own arrival ask keeps (`TripUpdates.every`)
        XCTAssertEqual(TripUpdatesPace.near, TripUpdates.every)
        XCTAssertLessThanOrEqual(TripUpdatesPace.far, RideEta.ovFresh)       // a kept feed is still live between two asks
    }

    /// docs/power-vectors.json `budgets.busWaitFeeds`: one wait for a bus with no live time, screen off and on.
    func test_busWaitFeedsBudget() {
        func asks(onScreen: Bool) -> Int {
            var last: Double?
            var n = 0
            var t = -600.0
            while t <= 360 {
                if DueLeft.asks(isTrain: false, live: false, cancelled: false, scheduled: 0, now: t),
                   TripUpdatesPace.due(lastAsk: last, now: t, onScreen: onScreen, departIn: 0 - t) {
                    last = t; n += 1
                }
                t += 1
            }
            return n
        }
        let b = obj(budgets["busWaitFeeds"])
        let off = asks(onScreen: false), on = asks(onScreen: true)
        XCTAssertLessThanOrEqual(Double(off), num(b["maxScreenOff"]) ?? 0)
        XCTAssertLessThanOrEqual(Double(on), num(b["maxScreenOn"]) ?? 0)
        XCTAssertEqual(off, 6)
        XCTAssertEqual(on, 14)
    }

    // MARK: LogWrite, LogShareNet (1.7)

    func test_logWrite_vectors() {
        let p = obj(v["logWrite"])
        let c = obj(p["constants"])
        XCTAssertEqual(num(c["front"]), LogWrite.front)
        XCTAssertEqual(num(c["behind"]), LogWrite.behind)
        XCTAssertEqual(num(c["running"]), LogWrite.running)
        for e in items(p["wait"]) { XCTAssertEqual(LogWrite.wait(front: flag(e["front"])), num(e["want"])) }
        for e in items(p["due"]) {
            XCTAssertEqual(LogWrite.due(event: flag(e["event"]), running: flag(e["running"]), sinceWrite: num(e["sinceWrite"]),
                                        front: flag(e["front"]), urgent: flag(e["urgent"])), flag(e["want"]), name(e))
        }
    }

    func test_logShareNet_vectors() {
        let p = obj(v["logShareNet"])
        let c = obj(p["constants"])
        XCTAssertEqual(num(c["waitMost"]), LogShareNet.waitMost)
        XCTAssertEqual(num(c["nearCap"]).map { Int($0) }, LogShareNet.nearCap)
        XCTAssertLessThan(LogShareNet.nearCap, GPSShareRules.maxReady)
        for e in items(p["allowed"]) {
            XCTAssertEqual(LogShareNet.allowed(metered: flag(e["metered"]), saver: flag(e["saver"]), waited: num(e["waited"]),
                                               queued: Int(num(e["queued"]) ?? 0)), flag(e["want"]), name(e))
        }
    }

    /// The battery log is written only when something changed: an event a moment after it (`LogWrite`), urgent ones at
    /// once, and a flush with nothing new writes nothing more than running time at most every 5 minutes.
    func test_batteryLogWritesOnlyWhenChanged() {
        final class Box: @unchecked Sendable { var data: Data?; var writes = 0 }
        let box = Box()
        let l = BatteryLog(load: { box.data }, store: { box.data = $0; box.writes += 1 }, every: .infinity)
        l.scene(foreground: true, at: at(0))
        l.flush(at: at(1))                                   // the first write in this run: at once
        XCTAssertEqual(box.writes, 1)
        l.flush(at: at(20), urgent: false)                   // only running time, 19 s on: not yet
        XCTAssertEqual(box.writes, 1)
        l.request(.ovapi, body: 1000, at: at(25))
        l.flush(at: at(26), urgent: false)                   // an event, 25 s on, in front: not yet (30 s)
        XCTAssertEqual(box.writes, 1)
        l.flush(at: at(31), urgent: false)                   // 30 s on: written
        XCTAssertEqual(box.writes, 2)
        l.scene(foreground: false, at: at(40))
        l.flush(at: at(100), urgent: false)                  // behind the screen: 2 minutes after the last write
        XCTAssertEqual(box.writes, 2)
        l.flush(at: at(152), urgent: false)
        XCTAssertEqual(box.writes, 3)
        l.flush(at: at(160))                                 // urgent (going behind, the screen): at once
        XCTAssertEqual(box.writes, 4)
        l.rideStart(at: at(170))
        l.rideEnd(at: at(200))
        l.flush(at: at(201), urgent: false)                  // a ride's end: written at the next flush
        XCTAssertEqual(box.writes, 5)
    }

    func test_fieldLogAlsoFlushOnlyWhenItWrote() {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("p2-fieldlog-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: f) }
        final class Count: @unchecked Sendable { var n = 0 }
        let n = Count()
        let log = FieldLog(file: f, every: 3600)
        log.alsoFlush = { n.n += 1 }
        log.flush()                                          // nothing new: the other log isn't written with it
        XCTAssertEqual(n.n, 0)
        log.add(.ride, "a line")
        log.flush()
        XCTAssertEqual(n.n, 1)
        log.scene(front: false)                              // (its next line waits 2 minutes behind the screen)
        log.flush()
        XCTAssertEqual(n.n, 1)
    }

    // MARK: 1.1 a look only looked at ends once you leave the app (`LookEnd`)

    private func look(browsing: Bool = true, docked: Bool = false, hasDockedTrip: Bool = false, lookingOff: Bool = false,
                      idle: Bool = true, behindFor: TimeInterval? = 90) -> LookEnd.Input {
        LookEnd.Input(browsing: browsing, docked: docked, hasDockedTrip: hasDockedTrip, lookingOff: lookingOff, idle: idle, behindFor: behindFor)
    }

    func test_lookEnd_onlyLookedAtEndsAfterTheGrace() {
        XCTAssertTrue(LookEnd.ends(look()))
        XCTAssertTrue(LookEnd.ends(look(behindFor: LookEnd.grace)))
        XCTAssertFalse(LookEnd.ends(look(behindFor: LookEnd.grace - 1)))    // a quick look at another app
        XCTAssertFalse(LookEnd.ends(look(behindFor: nil)))                  // in front
        XCTAssertFalse(LookEnd.ends(look(behindFor: .infinity)))
        XCTAssertEqual(WatchKeep.step(WatchKeep.State(watching: true, docked: false), .leftApp).1, "left the app")
        XCTAssertNil(WatchKeep.step(WatchKeep.State(watching: true, docked: true), .leftApp).1)
    }

    /// The guard: nothing that can ring, start or ride is ever ended by it: a trip running (its alarm, its Live Activity),
    /// a docked trip (Take, Siri, a planned trip: their auto-start on board), "Keep looking with the screen off".
    func test_lookEnd_neverARideADockOrKeepLooking() {
        XCTAssertFalse(LookEnd.ends(look(idle: false)))
        XCTAssertFalse(LookEnd.ends(look(browsing: false)))
        XCTAssertFalse(LookEnd.ends(look(docked: true)))
        XCTAssertFalse(LookEnd.ends(look(hasDockedTrip: true)))
        XCTAssertFalse(LookEnd.ends(look(lookingOff: true)))
        XCTAssertFalse(LookEnd.ends(look(browsing: false, docked: false, hasDockedTrip: false)))   // a docked trip's whole screen
        for idle in [true, false] {
            for b in [true, false] {
                for d in [true, false] {
                    for h in [true, false] {
                        for o in [true, false] {
                            let i = look(browsing: b, docked: d, hasDockedTrip: h, lookingOff: o, idle: idle, behindFor: 3600)
                            XCTAssertEqual(LookEnd.ends(i), idle && b && !d && !h && !o, "\(i)")
                        }
                    }
                }
            }
        }
        XCTAssertFalse(LookEnd.hint.isEmpty)
    }

    // MARK: 1.5 no wake-ups that do nothing

    /// The old reckon timer: steps at origin + 5 s, + 10 s, …; a step reckons when `DeadReckon.needed`. The new timer's
    /// steps (`nextStep`, from the newest good fix's arrival on): every step the old one reckoned on is taken too, and
    /// the first reckoning step is never later. So place-guessing between fixes, and a reckoned ring, never come later.
    func test_nextStep_neverLater() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<2000 {
            let origin = at(0)
            let good = Double.random(in: 0...60, using: &rng)              // the newest good fix, after the timer began
            let arrive = good + Double.random(in: 0...3, using: &rng)      // when it came in (and armed the timer)
            let lastGood = at(good)
            // the old timer's reckoning steps
            var old: [Double] = []
            var k = 1.0
            while k * DeadReckon.every <= good + DeadReckon.maxFor + 10 {
                let t = k * DeadReckon.every
                if t >= arrive, DeadReckon.needed(lastGoodAt: lastGood, now: at(t)) { old.append(t) }
                k += 1
            }
            // the new timer's steps from the arrival on
            var new: [Double] = []
            var now = arrive
            while let n = DeadReckon.nextStep(lastGoodAt: lastGood, origin: origin, now: at(now)) {
                let t = n.timeIntervalSince(t0)
                XCTAssertGreaterThan(t, now - 1e-4)
                if DeadReckon.needed(lastGoodAt: lastGood, now: n) { new.append(t) }
                now = t
                if new.count > 400 { break }
            }
            XCTAssertFalse(old.isEmpty)
            guard let firstNew = new.first, let firstOld = old.first else { XCTFail("no steps"); continue }
            XCTAssertLessThanOrEqual(firstNew, firstOld + 1e-6, "good \(good)")
            for t in old { XCTAssertTrue(new.contains { abs($0 - t) < 1e-6 }, "step \(t) missing, good \(good)") }
        }
    }

    func test_nextStep_quietWhileGoodAndAfterMax() {
        let o = at(0)
        XCTAssertNil(DeadReckon.nextStep(lastGoodAt: nil, origin: o, now: at(10)))       // no good fix yet: nothing to go on
        let start = DeadReckon.nextStep(lastGoodAt: at(100), origin: o, now: at(101))
        XCTAssertEqual(start?.timeIntervalSince(t0) ?? 0, 100 + DeadReckon.quietAfter + DeadReckon.armAfter, accuracy: 1e-4)
        XCTAssertTrue(DeadReckon.needed(lastGoodAt: at(100), now: start!))
        XCTAssertEqual(DeadReckon.nextStep(lastGoodAt: at(100), origin: o, now: at(116))?.timeIntervalSince(t0) ?? 0, 120, accuracy: 1e-4)
        XCTAssertNil(DeadReckon.nextStep(lastGoodAt: at(100), origin: o, now: at(100 + DeadReckon.maxFor)))
    }

    func test_beatTimerOnlyWhileShared() {
        XCTAssertTrue(LiveBeat.timer(gpsOn: true, demo: false, active: true, sharing: true))
        XCTAssertFalse(LiveBeat.timer(gpsOn: true, demo: false, active: true, sharing: false))
        XCTAssertFalse(LiveBeat.timer(gpsOn: false, demo: false, active: true, sharing: true))
        XCTAssertFalse(LiveBeat.timer(gpsOn: true, demo: true, active: true, sharing: true))
        XCTAssertFalse(LiveBeat.timer(gpsOn: true, demo: false, active: false, sharing: true))
        // what the timer would do without sharing: never a tick (so nothing is lost by not running it)
        for last in [nil, at(-3600), at(-1)] as [Date?] {
            XCTAssertFalse(LiveBeat.tick(running: true, sharing: false, lastTick: last, now: at(0)))
        }
    }

    func test_parkGate() {
        let g = ParkGate()
        XCTAssertFalse(g.wait())                             // not parked: straight on
        g.set(true)
        XCTAssertTrue(g.isParked)
        let went = expectation(description: "let go")
        let box = Thread { if g.wait() { went.fulfill() } }
        box.start()
        Thread.sleep(forTimeInterval: 0.05)
        g.set(false)
        wait(for: [went], timeout: 2)
        XCTAssertFalse(g.isParked)
    }

    // MARK: 1.4 screen loops only while seen

    func test_screenPace() {
        XCTAssertTrue(ScreenPace.runs(.display, shown: true))
        XCTAssertFalse(ScreenPace.runs(.display, shown: false))
        // the guard: the buses at your stop while you wait, and anything that plans an alarm or a reminder, as before
        XCTAssertTrue(ScreenPace.runs(.waitingTrip, shown: false))
        XCTAssertTrue(ScreenPace.runs(.alarmPlan, shown: false))
        XCTAssertTrue(ScreenPace.shown(active: true))
        XCTAssertFalse(ScreenPace.shown(active: false))
        XCTAssertNotEqual(ShownKey(value: "a", shown: true), ShownKey(value: "a", shown: false))
        XCTAssertEqual(ShownKey(value: "a", shown: true), ShownKey(value: "a", shown: true))
    }

    func test_vehicleFollowNeverBehindTheScreen() {
        let g = VehiclePick.Gate(enabled: true, visible: true, active: false, lowPower: false, zoom: 15)
        XCTAssertTrue(VehiclePick.shows(g))
        XCTAssertFalse(VehiclePick.followsFocus(g, docked: false))
        XCTAssertFalse(VehiclePick.followsFocus(g, docked: true))
        var a = g; a.active = true
        XCTAssertTrue(VehiclePick.followsFocus(a, docked: false))
    }

    // MARK: 1.7

    func test_lineWatchEnd() {
        var since: Date? = nil
        since = LineWatchEnd.noneSince(since, following: true, now: at(0))
        XCTAssertNil(since)
        since = LineWatchEnd.noneSince(since, following: false, now: at(100))
        XCTAssertEqual(since, at(100))
        since = LineWatchEnd.noneSince(since, following: false, now: at(500))      // kept while still none
        XCTAssertEqual(since, at(100))
        XCTAssertFalse(LineWatchEnd.ends(noneSince: since, now: at(100 + LineWatchEnd.after - 1)))
        XCTAssertTrue(LineWatchEnd.ends(noneSince: since, now: at(100 + LineWatchEnd.after)))
        XCTAssertNil(LineWatchEnd.noneSince(since, following: true, now: at(600)))  // a bus again: starts over
        XCTAssertFalse(LineWatchEnd.ends(noneSince: nil, now: at(99999)))
        XCTAssertEqual(LineWatchEnd.title(line: "305"), "Stopped watching the 305")
        XCTAssertTrue(LineWatchEnd.body(stop: "Made-up Stop").hasPrefix("None to follow at Made-up Stop"))
    }

    func test_walkingTier() {
        let walk = [fix(70, speed: 1.4), fix(80, speed: 1.3), fix(95, speed: 1.5)]
        XCTAssertTrue(GoGPS.walking(walk, now: at(100), afoot: false, inVehicle: false, suspect: false))
        XCTAssertTrue(GoGPS.walking([], now: at(100), afoot: true, inVehicle: false, suspect: false))       // Motion says on foot
        // the guard: a bus or train's speed, or a vehicle by Motion, is the best at once
        XCTAssertFalse(GoGPS.walking(walk, now: at(100), afoot: true, inVehicle: false, suspect: true))
        XCTAssertFalse(GoGPS.walking(walk, now: at(100), afoot: true, inVehicle: true, suspect: false))
        XCTAssertFalse(GoGPS.walking(walk + [fix(98, speed: 6)], now: at(100), afoot: false, inVehicle: false, suspect: false))
        XCTAssertFalse(GoGPS.walking([fix(95, speed: 0)], now: at(100), afoot: false, inVehicle: false, suspect: false))   // standing
        XCTAssertFalse(GoGPS.walking([fix(10, speed: 1.4)], now: at(100), afoot: false, inVehicle: false, suspect: false)) // old
        XCTAssertFalse(GoGPS.walking([], now: at(100), afoot: false, inVehicle: false, suspect: false))
        // the policy: 10 m every 15 m while walking; standing long before stays rough, else the best
        XCTAssertEqual(GPSPolicy.plan(phase: .idle, demo: false, going: true, lineWatch: false, regionLook: false, goWalk: true),
                       .ten(GoGPS.walkFilter))
        XCTAssertEqual(GPSPolicy.plan(phase: .idle, demo: false, going: true, lineWatch: false, regionLook: false, goCoarse: true, goWalk: true),
                       .coarse(50))
        XCTAssertEqual(GPSPolicy.plan(phase: .idle, demo: false, going: true, lineWatch: false, regionLook: false), .best(10))
        // never on a ride or at a change
        for ph in [GPSPolicy.Phase.riding, .transfer] {
            XCTAssertEqual(GPSPolicy.plan(phase: ph, demo: false, going: true, lineWatch: false, regionLook: false, goWalk: true),
                           GPSPolicy.plan(phase: ph, demo: false, going: true, lineWatch: false, regionLook: false), "\(ph)")
        }
    }

    // MARK: 1.7 "changed?" checks and fixes reused (ios-gps-L9, ios-net-L12)

    func test_waitAsksLessWhenFar() {
        XCTAssertEqual(WaitRules.askEvery(lastDist: nil), 15)          // nothing said yet: as before
        XCTAssertEqual(WaitRules.askEvery(lastDist: 300), 15)
        XCTAssertEqual(WaitRules.askEvery(lastDist: 1000), 15)
        XCTAssertEqual(WaitRules.askEvery(lastDist: 1001), 30)         // over 1 km away: every 30 s
    }

    func test_calendarConditionalFetch() {
        let v = CalLinkRules.validators(etag: "\"abc\"", lastModified: "Mon, 01 Jan 2001 00:00:00 GMT")
        XCTAssertEqual(CalLinkRules.conditional(v, haveText: true),
                       ["If-None-Match": "\"abc\"", "If-Modified-Since": "Mon, 01 Jan 2001 00:00:00 GMT"])
        XCTAssertEqual(CalLinkRules.conditional(v, haveText: false), [:])      // no text on the phone: all of it
        XCTAssertEqual(CalLinkRules.conditional(nil, haveText: true), [:])
        XCTAssertNil(CalLinkRules.validators(etag: nil, lastModified: ""))
        XCTAssertEqual(CalLinkRules.validators(etag: "w", lastModified: nil), CalLinkRules.Validators(etag: "w", lastModified: nil))
        XCTAssertTrue(CalLinkRules.unchanged(status: 304, sent: true))
        XCTAssertFalse(CalLinkRules.unchanged(status: 304, sent: false))      // never asked: not "unchanged"
        XCTAssertFalse(CalLinkRules.unchanged(status: 200, sent: true))
        XCTAssertEqual(CalLinkRules.error(status: 304, isCalendar: false), "server")  // a stray 304 stays an error, as before
    }
}
