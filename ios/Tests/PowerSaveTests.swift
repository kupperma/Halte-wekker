import XCTest

/// (0.56.1, power wave P2 "safe quick wins", Android `PowerSaveTest`) The saving rules both apps share, against
/// docs/power-save-vectors.json (Android checks the same file): the watch's rough GPS while you stand (`GoGPS`), the 2 MB
/// file's pace (`TripUpdatesPace`), when the logs are written (`LogWrite`) and the log share's network (`LogShareNet`);
/// P2's budgets in docs/power-vectors.json; and the iPhone's own P2 rules with their guards: a look only looked at ends
/// once you leave the app (`LookEnd`), the reckon timer never later (`DeadReckon.nextStep`), the beat only while shared
/// (`LiveBeat.timer`), the watchdog parked behind the screen (`ParkGate`), screen loops only while seen (`ScreenPace`),
/// a dead line watch ends (`LineWatchEnd`), lighter GPS while walking to the stop (`GoGPS.walking`); and the review's
/// guards: the 2 MB file asked again before a kept OVapi time can call a bus "left" (`FedRecheck`), a look kept going
/// with the screen off ends with it (`LookEnd.wait`), calendar validators only with their text saved
/// (`CalLinkRules.keep`); and the second review's: the shared `fedRecheck` cases, a look that sees you getting on never
/// ends (`LookEnd` `boarding`), a due reckon step never moved later (`DeadReckon.rearm`), a line gone from the board ends
/// its watch (`LineWatchEnd.lineDepartures`), a failed 2 MB fetch tried again while the kept feed is live (`TripRetry`).
/// Made-up numbers only.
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
        XCTAssertEqual(num(c["firstStopRoom"]), GoGPS.firstStopRoom)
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
        // (power P3, 2.1) the first stop waits as at a change
        XCTAssertGreaterThan(items(g["firstStop"]).count, 10)
        for e in items(g["firstStop"]) {
            XCTAssertEqual(GoGPS.firstStop(standingFor: num(e["standingFor"]), departIn: num(e["departIn"]), moving: flag(e["moving"]),
                                           inVehicle: flag(e["inVehicle"]), metresToStop: num(e["metresToStop"]),
                                           wakeMetres: num(e["wakeMetres"])), flag(e["want"]), name(e))
        }
    }

    /// docs/power-vectors.json `budgets.watchStanding`: a 45-minute watch standing still runs the best GPS only for the
    /// last 3 minutes (power P3, 2.1; P2: 12).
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
        XCTAssertEqual(full, 180)
    }

    /// (power P3, 2.1) docs/power-vectors.json `budgets.firstStopWait`: waiting at the first stop standing still, the leg
    /// leaving at 900 s and its stop 9 km off (wake 2 km), runs the best GPS only for the first 3 minutes (standing not yet
    /// 3 minutes) and the last 3 (before P3: all 900 s).
    func test_firstStopWaitBudget() {
        let leave = 900.0
        var full = 0.0
        var s = 0.0
        while s < leave {
            if !GoGPS.firstStop(standingFor: s, departIn: leave - s, moving: false, inVehicle: false, metresToStop: 9000, wakeMetres: 2000) {
                full += 1
            }
            s += 1
        }
        XCTAssertLessThanOrEqual(full, num(obj(budgets["firstStopWait"])["maxFullGPS"]) ?? 0)
        XCTAssertEqual(full, 360)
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
        // (review) the iPhone's guard asks nothing more here: this bus has no OVapi time (`FedRecheck`)
        XCTAssertEqual(FedRecheck.pace(TripUpdatesPace.every(onScreen: false, departIn: 60), fedIn: nil), TripUpdatesPace.far)
    }

    // MARK: FedRecheck (review: the iPhone's guard on top of the shared pace)

    func test_fedRecheck_rule() {
        XCTAssertEqual(FedRecheck.soonIn, TripUpdatesPace.far - DueLeft.passGrace)
        XCTAssertEqual(FedRecheck.soonIn, 120)
        // screen off, a kept OVapi time 90 s off, or a minute past: every minute again, as before P2
        XCTAssertEqual(FedRecheck.pace(TripUpdatesPace.every(onScreen: false, departIn: 90), fedIn: 90), TripUpdatesPace.near)
        XCTAssertEqual(FedRecheck.pace(TripUpdatesPace.every(onScreen: false, departIn: -60), fedIn: -60), TripUpdatesPace.near)
        // exactly 2 minutes off: every minute; just over: the shared pace
        XCTAssertEqual(FedRecheck.pace(TripUpdatesPace.far, fedIn: 120), TripUpdatesPace.near)
        XCTAssertEqual(FedRecheck.pace(TripUpdatesPace.far, fedIn: 121), TripUpdatesPace.far)
        // no OVapi time: the shared pace (a timetable time has the dock's own "may be late" hold at the stop)
        XCTAssertEqual(FedRecheck.pace(TripUpdatesPace.far, fedIn: nil), TripUpdatesPace.far)
        XCTAssertEqual(FedRecheck.pace(TripUpdatesPace.far, fedIn: .nan), TripUpdatesPace.far)
        // never slower than the shared pace
        for shared in [TripUpdatesPace.near, TripUpdatesPace.far] {
            for f in [nil, -600, 0, 120, 121, 900] as [Double?] {
                XCTAssertLessThanOrEqual(FedRecheck.pace(shared, fedIn: f), shared)
            }
        }
        // the inputs: each asked bus's kept OVapi time when it has one, else its planned time; the soonest of each
        let p = FedRecheck.inputs([(planned: 1420, fed: 1240), (planned: 1300, fed: nil)], now: 1000)
        XCTAssertEqual(p.departIn, 240)
        XCTAssertEqual(p.fedIn, 240)
        // a bus 7 minutes off by its timetable that OVapi says is 4 minutes off: near with the screen on (as Android)
        let early = FedRecheck.inputs([(planned: 1420, fed: 1240)], now: 1000)
        XCTAssertEqual(TripUpdatesPace.every(onScreen: true, departIn: early.departIn), TripUpdatesPace.near)
        // late by OVapi: its later time (asked less often)
        let late = FedRecheck.inputs([(planned: 1240, fed: 1420)], now: 1000)
        XCTAssertEqual(late.departIn, 420)
        XCTAssertEqual(TripUpdatesPace.every(onScreen: true, departIn: late.departIn), TripUpdatesPace.far)
        XCTAssertNil(FedRecheck.inputs([], now: 0).departIn)
        XCTAssertNil(FedRecheck.inputs([(planned: 50, fed: nil)], now: 0).fedIn)
        XCTAssertEqual(FedRecheck.inputs([(planned: 50, fed: nil)], now: 0).departIn, 50)
    }

    /// (second review) The shared cases (docs/power-save-vectors.json `tripUpdatesPace.fedRecheck`, Android
    /// `TripUpdatesPace.recheck` / `inputs` / `dueFor`): the two apps can't drift apart on the guard.
    func test_fedRecheck_vectors() {
        let f = obj(obj(v["tripUpdatesPace"])["fedRecheck"])
        let c = obj(f["constants"])
        XCTAssertEqual(num(c["soonIn"]), FedRecheck.soonIn)
        XCTAssertEqual(num(c["passGrace"]), DueLeft.passGrace)
        XCTAssertGreaterThanOrEqual(items(f["pace"]).count, 8)
        for e in items(f["pace"]) {
            XCTAssertEqual(FedRecheck.pace(num(e["shared"]) ?? -1, fedIn: num(e["fedIn"])), num(e["want"]), name(e))
        }
        XCTAssertGreaterThanOrEqual(items(f["inputs"]).count, 5)
        for e in items(f["inputs"]) {
            let asked: [(planned: Double, fed: Double?)] = items(e["asked"]).map { a in (planned: num(a["planned"]) ?? 0, fed: num(a["fed"])) }
            let got = FedRecheck.inputs(asked, now: num(e["now"]) ?? 0)
            XCTAssertEqual(got.departIn, num(e["departIn"]), name(e))
            XCTAssertEqual(got.fedIn, num(e["fedIn"]), name(e))
        }
        XCTAssertGreaterThanOrEqual(items(f["dueFor"]).count, 6)
        for e in items(f["dueFor"]) {
            XCTAssertEqual(FedRecheck.due(lastAsk: num(e["lastAsk"]), now: num(e["now"]) ?? 0, onScreen: flag(e["onScreen"]),
                                          departIn: num(e["departIn"]), fedIn: num(e["fedIn"])), flag(e["want"]), name(e))
        }
    }

    /// (second review) After a failed fetch on the 3-minute pace, the next try comes while the kept good feed is still
    /// live (`RideEta.ovFresh`), so the dock keeps its OVapi times; never sooner than the back-off (as before P2), and
    /// with no failure, or for the ride's own ask (pace 0), exactly as before.
    func test_tripRetry_oneFailedFetch() {
        let b1: TimeInterval = TripUpdates.every                     // the back-off after one failure: a minute
        // a good feed, then the next ask 3 minutes on fails: tried again before the kept feed's 5 minutes are up
        let w = TripRetry.wait(backoff: b1, pace: TripUpdatesPace.far, failed: true, keptAge: 180)
        XCTAssertLessThanOrEqual(180 + w, RideEta.ovFresh - TripRetry.margin)
        XCTAssertGreaterThanOrEqual(w, b1)
        // the ask came late (the kept feed 4 minutes old): the back-off, never sooner (the feed may go stale meanwhile, as
        // before P2)
        XCTAssertEqual(TripRetry.wait(backoff: b1, pace: TripUpdatesPace.far, failed: true, keptAge: 240), b1)
        // the kept feed is stale already, or none kept: the back-off with the pace, as with a good one
        XCTAssertEqual(TripRetry.wait(backoff: b1, pace: TripUpdatesPace.far, failed: true, keptAge: 600), b1)
        XCTAssertEqual(TripRetry.wait(backoff: b1, pace: TripUpdatesPace.far, failed: true, keptAge: nil), TripUpdatesPace.far)
        // no failure: the pace, as P2 has it
        XCTAssertEqual(TripRetry.wait(backoff: b1, pace: TripUpdatesPace.far, failed: false, keptAge: 0), TripUpdatesPace.far)
        // the ride's own arrival ask (pace 0): the back-off alone, failed or not, exactly as before
        for failed in [true, false] {
            for age in [nil, 0, 120, 600] as [TimeInterval?] {
                XCTAssertEqual(TripRetry.wait(backoff: b1, pace: 0, failed: failed, keptAge: age), b1)
            }
        }
        // never sooner than the back-off, never later than the pace with the back-off
        for backoff in [60.0, 120, 240, 600] {
            for pace in [0.0, 60, 180] {
                for age in [nil, 0, 60, 180, 270, 299, 300, 900] as [TimeInterval?] {
                    for failed in [true, false] {
                        let w = TripRetry.wait(backoff: backoff, pace: pace, failed: failed, keptAge: age)
                        XCTAssertGreaterThanOrEqual(w, backoff)
                        XCTAssertLessThanOrEqual(w, max(backoff, pace))
                    }
                }
            }
        }
        // the scene: asks every 30 s, a good feed at 0, the ask at 180 fails, the next one is good: the dock's OVapi time is
        // live all along (before this, the retry came at 360 and it went for a minute)
        var fetchedAt = 0.0, asOf = 0.0, failures = 0
        var stale = false
        var t = 30.0
        while t <= 600 {
            let backoff: TimeInterval = failures == 0 ? TripUpdates.every : min(600, TripUpdates.every * pow(2, Double(failures - 1)))
            let wait = TripRetry.wait(backoff: backoff, pace: TripUpdatesPace.far, failed: failures > 0, keptAge: fetchedAt - asOf)
            if t - fetchedAt >= wait {
                fetchedAt = t
                if t == 180 { failures += 1 } else { failures = 0; asOf = t }
            }
            if t - asOf > RideEta.ovFresh { stale = true }
            t += 30
        }
        XCTAssertFalse(stale)
    }

    /// The hazard the guard is for: a bus whose OVapi time keeps slipping as it comes (always about 90 s off, until it
    /// comes), with the screen off. A kept OVapi time is the truth (`DueLeft`: "left" a minute after it, however late),
    /// so between two asks 3 minutes apart the dock said "left" while the bus was still to come. With the guard it never
    /// does: the feed is asked again before a kept time can pass its minute.
    func test_fedRecheck_neverLeftBeforeTheBusComes() {
        let comes = 400.0
        func predicted(_ t: Double) -> Double { t < -90 ? 0 : min(t + 90, comes) }
        /// The first second it says "left" before the bus came (nil: never).
        func firstWrongLeft(guarded: Bool, lookEvery: Int) -> Double? {
            var lastAsk: Double?
            var fed: Double?
            var t = -600.0
            while t < comes {
                if Int(t) % lookEvery == 0 {
                    let fedIn: Double? = fed.map { $0 - t }
                    let shared = TripUpdatesPace.every(onScreen: false, departIn: fedIn ?? (0 - t))
                    let wait = guarded ? FedRecheck.pace(shared, fedIn: fedIn) : shared
                    if lastAsk.map({ t - $0 >= wait }) ?? true { lastAsk = t; fed = predicted(t) }
                }
                if DueLeft.verdict(DueLeft.Input(scheduled: 0, live: fed, now: t)) == .left { return t }
                t += 1
            }
            return nil
        }
        for every in [1, 5, 10, 15, 30] {
            XCTAssertNil(firstWrongLeft(guarded: true, lookEvery: every), "looks every \(every) s")
        }
        // the shared pace alone: "left" while the bus was still to come
        XCTAssertNotNil(firstWrongLeft(guarded: false, lookEvery: 10))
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
        // (review) a watch's end too: the field log's flush right after its `watch cost ·` line (`BatteryMeter.tripGPS`)
        // writes the battery log with it (`alsoFlush`, not urgent), before iOS can suspend the app with its GPS off
        l.watchStart(.beforeTrip, at: at(210))
        l.flush(at: at(211), urgent: false)                  // a watch's start: an event like any other, not yet
        XCTAssertEqual(box.writes, 5)
        XCTAssertNotNil(l.watchEnd(at: at(240)))
        l.flush(at: at(241), urgent: false)
        XCTAssertEqual(box.writes, 6)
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
                      idle: Bool = true, behindFor: TimeInterval? = 90, boarding: Bool = false,
                      sinceBoarding: TimeInterval? = nil) -> LookEnd.Input {
        LookEnd.Input(browsing: browsing, docked: docked, hasDockedTrip: hasDockedTrip, lookingOff: lookingOff, idle: idle, behindFor: behindFor,
                      boarding: boarding, sinceBoarding: sinceBoarding)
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

    /// (review) "Keep looking with the screen off" keeps the look going only while it lasts. When it ends behind the
    /// screen (its 45 minutes ran out, or Stop on its Live Activity), the look only looked at ends too: at once when the
    /// app has been behind for the grace, else for the rest of it. Never while a trip runs, docked, or in front.
    func test_lookEnd_keepLookingEndedBehindTheScreen() {
        // still looking with the screen off: nothing to check, however long behind
        XCTAssertNil(LookEnd.wait(look(lookingOff: true, behindFor: 3600)))
        // it ended (on -> off) 45 minutes after leaving the app: it ends now
        XCTAssertEqual(LookEnd.wait(look(lookingOff: false, behindFor: 45 * 60)), 0)
        XCTAssertTrue(LookEnd.ends(look(lookingOff: false, behindFor: 45 * 60)))
        // Stop tapped 10 s after leaving the app: the rest of the grace
        XCTAssertEqual(LookEnd.wait(look(lookingOff: false, behindFor: 10)) ?? -1, LookEnd.grace - 10, accuracy: 1e-9)
        // just went behind: the whole grace
        XCTAssertEqual(LookEnd.wait(look(behindFor: 0)), LookEnd.grace)
        // nothing to check: in front, a trip running, docked, a take, opened otherwise
        XCTAssertNil(LookEnd.wait(look(behindFor: nil)))
        XCTAssertNil(LookEnd.wait(look(idle: false)))
        XCTAssertNil(LookEnd.wait(look(docked: true)))
        XCTAssertNil(LookEnd.wait(look(hasDockedTrip: true)))
        XCTAssertNil(LookEnd.wait(look(browsing: false)))
        // `wait` and `ends` agree everywhere: 0 exactly when it ends, never more than the grace
        let behinds: [TimeInterval?] = [nil, 0, 10, LookEnd.grace - 0.1, LookEnd.grace, LookEnd.grace + 1, 2700, .infinity]
        for idle in [true, false] {
            for b in [true, false] {
                for d in [true, false] {
                    for h in [true, false] {
                        for o in [true, false] {
                            for bf in behinds {
                                let i = look(browsing: b, docked: d, hasDockedTrip: h, lookingOff: o, idle: idle, behindFor: bf)
                                let w = LookEnd.wait(i)
                                XCTAssertEqual(w == 0, LookEnd.ends(i), "\(i)")
                                let checks: Bool = idle && b && !d && !h && !o && (bf.map { $0.isFinite } ?? false)
                                XCTAssertEqual(w != nil, checks, "\(i)")
                                if let w { XCTAssertTrue(w >= 0 && w <= LookEnd.grace, "\(i)") }
                            }
                        }
                    }
                }
            }
        }
    }

    /// (second review) The guard: a look that sees you getting on or riding (at bus speed, a bus it thinks you're on, the
    /// one it found you on, "Which one?", a start on its way…) never ends because you left the app, however long behind
    /// the screen: it may be about to start your trip and its wake alarm. The minute counts only from the last sign.
    func test_lookEnd_neverWhileBoarding() {
        for bf in [0, 30, LookEnd.grace, 600, 3 * 3600] as [TimeInterval] {
            XCTAssertFalse(LookEnd.ends(look(behindFor: bf, boarding: true)), "behind \(bf)")
            XCTAssertFalse(LookEnd.ends(look(behindFor: bf, boarding: true, sinceBoarding: 0)), "behind \(bf)")
            XCTAssertEqual(LookEnd.wait(look(behindFor: bf, boarding: true)), LookEnd.grace, "behind \(bf)")
        }
        // behind for 10 minutes, the last sign of getting on 20 s ago: the rest of the minute from then
        XCTAssertFalse(LookEnd.ends(look(behindFor: 600, sinceBoarding: 20)))
        XCTAssertEqual(LookEnd.wait(look(behindFor: 600, sinceBoarding: 20)) ?? -1, LookEnd.grace - 20, accuracy: 1e-9)
        XCTAssertTrue(LookEnd.ends(look(behindFor: 600, sinceBoarding: LookEnd.grace)))
        // a sign from before the app went behind: the minute from leaving the app, as before
        XCTAssertFalse(LookEnd.ends(look(behindFor: 30, sinceBoarding: 3600)))
        XCTAssertTrue(LookEnd.ends(look(behindFor: LookEnd.grace, sinceBoarding: 3600)))
        // in front: nothing to check, boarding or not
        XCTAssertNil(LookEnd.wait(look(behindFor: nil, boarding: true)))
        // the whole table: never ends while boarding; `wait` and `ends` agree; a boarding look is asked again after the
        // grace; it ends only once both the app and the last sign are the grace behind
        let behinds: [TimeInterval?] = [nil, 0, 10, LookEnd.grace, 600, .infinity]
        let signs: [TimeInterval?] = [nil, 0, 10, LookEnd.grace - 0.1, LookEnd.grace, 600, .infinity, .nan]
        for idle in [true, false] {
            for o in [true, false] {
                for h in [true, false] {
                    for boarding in [true, false] {
                        for bf in behinds {
                            for sb in signs {
                                let i = look(hasDockedTrip: h, lookingOff: o, idle: idle, behindFor: bf, boarding: boarding, sinceBoarding: sb)
                                let ends = LookEnd.ends(i)
                                if boarding { XCTAssertFalse(ends, "\(i)") }
                                XCTAssertEqual(LookEnd.wait(i) == 0, ends, "\(i)")
                                if boarding, let w = LookEnd.wait(i) { XCTAssertEqual(w, LookEnd.grace, "\(i)") }
                                if ends {
                                    XCTAssertGreaterThanOrEqual(bf ?? -1, LookEnd.grace, "\(i)")
                                    if let s = sb, s.isFinite { XCTAssertGreaterThanOrEqual(s, LookEnd.grace, "\(i)") }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: 1.5 no wake-ups that do nothing

    /// The old reckon timer: steps at origin + 5 s, + 10 s, …; a step reckons when `DeadReckon.needed`. The new timer's
    /// steps (`nextStep`, from the newest good fix's arrival on): every step the old one reckoned on is taken too, and
    /// the first reckoning step is never later. So place-guessing between fixes, and a reckoned ring, never come later.
    /// (review) Seeded, so a failure can be run again, with fixed edge cases; on a clock near Date's own zero, so the
    /// sums stay exact well below the 1e-6 it compares with.
    func test_nextStep_neverLater() {
        var rng = SplitMix64(seed: 0xC0FFEE)
        for _ in 0..<2000 {
            let good = Double.random(in: 0...60, using: &rng)              // the newest good fix, after the timer began
            let arrive = good + Double.random(in: 0...3, using: &rng)      // when it came in (and armed the timer)
            checkNeverLater(good: good, arrive: arrive)
        }
        // edge cases: a good fix on a step, just before and after one, good + 15 s right on a step, arriving on a step,
        // and a fix that came in late (after reckoning was already needed)
        let e = DeadReckon.every, q = DeadReckon.quietAfter
        for (good, arrive) in [(5.0, 5.0), (5.0, 6.0), (10.0, 10.0), (e - 1e-6, e), (e + 1e-6, e + 1e-6), (2 * e - 1e-4, 2 * e),
                               (20 - q, 20 - q + 0.5), (25 - q, 25 - q), (3.0, 5.0), (0.0, 0.0), (60.0, 63.0),
                               (12.0, 12.0 + q + 1.3), (30.0, 30.0 + q + 4.9)] {
            checkNeverLater(good: good, arrive: arrive)
        }
    }

    private func checkNeverLater(good: Double, arrive: Double, file: StaticString = #filePath, line: UInt = #line) {
        let z = Date(timeIntervalSinceReferenceDate: 0)
        func at0(_ s: Double) -> Date { z.addingTimeInterval(s) }
        let origin = at0(0)
        let lastGood = at0(good)
        // the old timer's reckoning steps
        var old: [Double] = []
        var k = 1.0
        while k * DeadReckon.every <= good + DeadReckon.maxFor + 10 {
            let t = k * DeadReckon.every
            if t >= arrive, DeadReckon.needed(lastGoodAt: lastGood, now: at0(t)) { old.append(t) }
            k += 1
        }
        // the new timer's steps from the arrival on
        var new: [Double] = []
        var now = arrive
        while let n = DeadReckon.nextStep(lastGoodAt: lastGood, origin: origin, now: at0(now)) {
            let t = n.timeIntervalSince(z)
            XCTAssertGreaterThan(t, now - 1e-9, "good \(good), arrive \(arrive)", file: file, line: line)
            if DeadReckon.needed(lastGoodAt: lastGood, now: n) { new.append(t) }
            now = t
            if new.count > 400 { break }
        }
        XCTAssertFalse(old.isEmpty, "good \(good), arrive \(arrive)", file: file, line: line)
        guard let firstNew = new.first, let firstOld = old.first else {
            XCTFail("no steps, good \(good), arrive \(arrive)", file: file, line: line); return
        }
        XCTAssertLessThanOrEqual(firstNew, firstOld + 1e-6, "good \(good), arrive \(arrive)", file: file, line: line)
        for t in old {
            XCTAssertTrue(new.contains { abs($0 - t) < 1e-6 }, "step \(t) missing, good \(good), arrive \(arrive)", file: file, line: line)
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

    /// (second review) A fix handled just as a reckon step comes (the main thread busy at its time) arms the timer again:
    /// a step already due is never moved later (`DeadReckon.rearm`), so it fires at once; one not due yet follows
    /// `nextStep`, which with the same good fix is the same step. Before, the due step went 5 s on (`nextStep` from a
    /// moment past it is the next one).
    func test_rearm_neverMovesADueStepLater() {
        let p = at(100)
        for now in [at(100), at(100.01), at(104.9), at(130)] {
            for w in [nil, at(105), at(200), at(50)] as [Date?] {
                XCTAssertEqual(DeadReckon.rearm(pending: p, wanted: w, now: now), .keep)
            }
        }
        XCTAssertEqual(DeadReckon.rearm(pending: p, wanted: nil, now: at(99)), .cancel)
        XCTAssertEqual(DeadReckon.rearm(pending: p, wanted: p, now: at(99)), .keep)
        XCTAssertEqual(DeadReckon.rearm(pending: p, wanted: at(130), now: at(99)), .move(at(130)))
        XCTAssertEqual(DeadReckon.rearm(pending: p, wanted: at(95), now: at(90)), .move(at(95)))
        // the race, seeded: the step pending from a fix's arrival, then a poor fix (the good one unchanged) handled from
        // 4.9 s before that step to 4.9 s after it: the step fires no later than it would have (at once when due)
        var rng = SplitMix64(seed: 0xBADF00D)
        let z = Date(timeIntervalSinceReferenceDate: 0)
        var wasLater = 0
        for _ in 0..<2000 {
            let good = Double.random(in: 0...60, using: &rng)
            let arrive = good + Double.random(in: 0...3, using: &rng)
            let lastGood = z.addingTimeInterval(good)
            var pending: Date = DeadReckon.nextStep(lastGoodAt: lastGood, origin: z, now: z.addingTimeInterval(arrive))!
            // a few steps in: each fires, then arms the next
            for _ in 0..<Int.random(in: 0...6, using: &rng) {
                guard let n = DeadReckon.nextStep(lastGoodAt: lastGood, origin: z, now: pending) else { break }
                pending = n
            }
            let now = pending.addingTimeInterval(Double.random(in: -4.9...4.9, using: &rng))
            let wanted = DeadReckon.nextStep(lastGoodAt: lastGood, origin: z, now: now)
            let fires: Date?
            switch DeadReckon.rearm(pending: pending, wanted: wanted, now: now) {
            case .keep: fires = max(pending, now)
            case .move(let d): fires = d
            case .cancel: fires = nil
            }
            XCTAssertNotNil(fires, "pending \(pending), now \(now)")
            if let f = fires {
                XCTAssertLessThanOrEqual(f.timeIntervalSince(z), max(pending, now).timeIntervalSince(z) + 1e-6,
                                         "pending \(pending), now \(now)")
            }
            if now >= pending, let w = wanted, w > pending.addingTimeInterval(1) { wasLater += 1 }
        }
        XCTAssertGreaterThan(wasLater, 0)       // the hazard is real: moving to `wanted` would have put the step later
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
        // (review) the home's on-board look starts a trip by itself (its wake alarm): behind the screen too, as before
        XCTAssertTrue(ScreenPace.runs(.onBoardLook, shown: false))
        // only the loops that just draw stop behind the screen (the loops ask `runs` with their kind: the one switch)
        for l in ScreenPace.Loop.allCases {
            XCTAssertEqual(ScreenPace.runs(l, shown: false), l != .display, l.rawValue)
            XCTAssertTrue(ScreenPace.runs(l, shown: true), l.rawValue)
        }
        XCTAssertEqual(ScreenPace.Loop.allCases.count, 4)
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
        // (second review) a board that answered without the watched line counts: none of it now; no answer at all
        // doesn't (the network: tried again next time)
        XCTAssertNil(LineWatchEnd.lineDepartures([String](), isLine: { $0 == "305" }))
        XCTAssertEqual(LineWatchEnd.lineDepartures(["12", "400"], isLine: { $0 == "305" }), [])
        XCTAssertEqual(LineWatchEnd.lineDepartures(["12", "305", "305"], isLine: { $0 == "305" }), ["305", "305"])
        XCTAssertFalse(LineWatchEnd.gone(expected: at(0), now: at(120)))
        XCTAssertTrue(LineWatchEnd.gone(expected: at(0), now: at(121)))
        XCTAssertFalse(LineWatchEnd.gone(expected: nil, now: at(9999)))
        // the scene: it follows the bus at 0; from 300 on the board answers without the line (it has gone, none comes for
        // a while): its bus goes, it has none to follow, and it ends half an hour on, not at its three hours
        var tripId: String? = "made-up-trip"
        var none: Date? = nil
        var endedAt: Double?
        var t = 60.0
        while t <= 3 * 3600, endedAt == nil {
            let board: [String] = t < 300 ? ["305", "12"] : ["12", "400"]
            if let ofLine = LineWatchEnd.lineDepartures(board, isLine: { $0 == "305" }) {
                if ofLine.isEmpty, tripId != nil, LineWatchEnd.gone(expected: at(0), now: at(t)) { tripId = nil }
                none = LineWatchEnd.noneSince(none, following: tripId != nil, now: at(t))
            }
            if LineWatchEnd.ends(noneSince: none, now: at(t)) { endedAt = t }
            t += 60
        }
        XCTAssertEqual(endedAt, 300 + LineWatchEnd.after)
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
        // (review) the validators are kept only with their text on the phone: a text that couldn't be written keeps none,
        // so the next check asks for all of it (never a 304 that keeps the old classes)
        XCTAssertEqual(CalLinkRules.keep(v, saved: true), v)
        XCTAssertNil(CalLinkRules.keep(v, saved: false))
        XCTAssertEqual(CalLinkRules.conditional(CalLinkRules.keep(v, saved: false), haveText: true), [:])
    }
}

/// (review) A small seeded generator (SplitMix64): the random cases are the same on every run.
private struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
