import XCTest

/// (0.56.2, power wave P3 "medium effort", Android `PowerWave2Test`) The saving rules both apps share, against
/// docs/power-wave2-vectors.json (Android checks the same file): a watch you went away from ends (`WatchEnd`), a trip
/// nobody is on ends (`TripEnd`), the widgets' network pace (`WidgetPace`), background wakes only when due
/// (`BackgroundPace`), a change re-plans only the days that changed (`Replan`), Low Power Mode's fixed list
/// (`QuietExtras`), and music, Friends and the lock screen on the ride's clock (`RideClock`). Made-up numbers only.
final class PowerWave2Tests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "power-wave2-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/power-wave2-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func num(_ x: Any?) -> Double? { (x as? NSNumber)?.doubleValue }
    private func int(_ x: Any?) -> Int { (x as? NSNumber)?.intValue ?? -1 }
    private func flag(_ x: Any?) -> Bool { (x as? NSNumber)?.boolValue ?? false }
    private func obj(_ x: Any?) -> [String: Any] { (x as? [String: Any]) ?? [:] }
    private func items(_ x: Any?) -> [[String: Any]] { (x as? [[String: Any]]) ?? [] }
    private func strings(_ x: Any?) -> [String] { (x as? [String]) ?? [] }
    private func name(_ c: [String: Any]) -> String { (c["name"] as? String) ?? "\(c)" }

    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private func maybe(_ s: Double?) -> Date? { s.map { t0.addingTimeInterval($0) } }
    private func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }
    private func dates(_ x: Any?) -> [Date] { ((x as? [NSNumber]) ?? []).map { at($0.doubleValue) } }

    // MARK: 2.2

    func test_watchEnd_vectors() {
        let w = obj(v["watchEnd"])
        let c = obj(w["constants"])
        XCTAssertEqual(num(c["after"]), WatchEnd.after)
        XCTAssertEqual(num(c["awayMetres"]), WatchEnd.awayMetres)
        XCTAssertEqual(num(c["calm"]), WatchEnd.calm)
        XCTAssertEqual(num(c["maxAccuracy"]), WatchEnd.maxAccuracy)
        XCTAssertGreaterThan(items(w["away"]).count, 10)
        for e in items(w["away"]) {
            XCTAssertEqual(WatchEnd.away(left: flag(e["left"]), sinceAnchor: num(e["sinceAnchor"]), nearestStop: num(e["nearestStop"]),
                                         accuracy: num(e["accuracy"]) ?? -1, calmFor: num(e["calmFor"]), deadlineIn: num(e["deadlineIn"])),
                           flag(e["want"]), name(e))
        }
    }

    func test_tripEnd_vectors() {
        let t = obj(v["tripEnd"])
        let c = obj(t["constants"])
        XCTAssertEqual(num(c["giveUpAfter"]), TripEnd.giveUpAfter)
        XCTAssertEqual(num(c["standFor"]), TripEnd.standFor)
        XCTAssertEqual(num(c["graceBefore"]), TripEnd.graceBefore)
        XCTAssertEqual(num(c["graceAfter"]), TripEnd.graceAfter)
        XCTAssertEqual(num(c["nearStart"]), TripEnd.nearStart)
        XCTAssertEqual(num(c["atStop"]), TripEnd.atStop)
        XCTAssertEqual(num(c["alarmStandFor"]), TripEnd.alarmStandFor)
        XCTAssertEqual(num(c["offRoadMetres"]), TripEnd.offRoadMetres)
        XCTAssertEqual(num(c["stopRoom"]), TripEnd.stopRoom)
        XCTAssertGreaterThan(items(t["giveUp"]).count, 5)
        for e in items(t["giveUp"]) {
            let since = at(num(e["since"]) ?? 0)
            let known: Date? = maybe(num(e["firstKnown"]))
            let standing: Date? = maybe(num(e["standingSince"]))
            let now = at(num(e["now"]) ?? 0)
            XCTAssertEqual(TripEnd.giveUp(since: since, firstKnown: known, standingSince: standing, listed: dates(e["listed"]), now: now),
                           flag(e["want"]), name(e))
            // the iPhone's change end since 0.42.25 is this same rule
            XCTAssertEqual(TransferPolicy.giveUp(since: since, firstKnown: known, standingSince: standing, listed: dates(e["listed"]), now: now),
                           flag(e["want"]), name(e))
        }
        XCTAssertGreaterThan(items(t["notBoarded"]).count, 10)
        for e in items(t["notBoarded"]) {
            XCTAssertEqual(TripEnd.notBoarded(departure: at(num(e["departure"]) ?? 0), standingSince: maybe(num(e["standingSince"])),
                                              fromStart: num(e["fromStart"]), fromStop: num(e["fromStop"]), listed: dates(e["listed"]),
                                              now: at(num(e["now"]) ?? 0)),
                           flag(e["want"]), name(e))
        }
        for e in items(t["afterAlarm"]) {
            XCTAssertEqual(TripEnd.afterAlarm(awake: flag(e["awake"]), standingFor: num(e["standingFor"]), metresToStop: num(e["metresToStop"]),
                                              wakeMetres: num(e["wakeMetres"]), offRoad: num(e["offRoad"]), fromStart: num(e["fromStart"])),
                           flag(e["want"]), name(e))
        }
    }

    // MARK: 2.4

    func test_widgetPace_vectors() {
        let w = obj(v["widgetPace"])
        let c = obj(w["constants"])
        XCTAssertEqual(num(c["near"]), WidgetPace.near)
        XCTAssertEqual(num(c["failed"]), WidgetPace.failed)
        XCTAssertEqual(num(c["farFrom"]), WidgetPace.farFrom)
        XCTAssertEqual(num(c["lead"]), WidgetPace.lead)
        XCTAssertEqual(num(c["dayMost"]), WidgetPace.dayMost)
        XCTAssertEqual(num(c["nightMost"]), WidgetPace.nightMost)
        XCTAssertEqual(int(c["nightFrom"]), WidgetPace.nightFrom)
        XCTAssertEqual(int(c["nightTo"]), WidgetPace.nightTo)
        XCTAssertEqual(num(c["stopNear"]), WidgetPace.stopNear)
        XCTAssertEqual(num(c["stopWithin"]), WidgetPace.stopWithin)
        for e in items(w["night"]) {
            XCTAssertEqual(WidgetPace.night(minute: int(e["minute"])), flag(e["want"]), "\(e)")
        }
        XCTAssertGreaterThan(items(w["leave"]).count, 10)
        for e in items(w["leave"]) {
            XCTAssertEqual(WidgetPace.leave(leaveIn: num(e["leaveIn"]), minute: int(e["minute"]), failed: flag(e["failed"])),
                           num(e["want"]), name(e))
        }
        for e in items(w["stop"]) {
            XCTAssertEqual(WidgetPace.stop(firstIn: num(e["firstIn"]), minute: int(e["minute"])), num(e["want"]), name(e))
        }
    }

    /// A widget that reloads never later than before while the next leave is near: 12 minutes (and 10 after a failed ask).
    func test_widgetPace_nearIsAsBefore() {
        for m in [0, 300, 480, 720, 1380] {
            XCTAssertEqual(WidgetPace.leave(leaveIn: 600, minute: m, failed: false), 12 * 60)
            XCTAssertEqual(WidgetPace.leave(leaveIn: 99_999, minute: m, failed: true), 10 * 60)
            XCTAssertEqual(WidgetPace.stop(firstIn: 600, minute: m), 12 * 60)
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertEqual(WidgetPace.minute(of: Date(timeIntervalSince1970: 3600 * 7 + 60 * 5), calendar: cal), 425)
    }

    /// The stop board with nothing on it asks again in half an hour as before, at night (`WidgetPace.stop`) in 2 hours.
    func test_stopBoard_emptyBoardAtNight() {
        let none = StopBoardCore.timeline([], now: t0, count: 3, refresh: WidgetPace.stop(firstIn: nil, minute: 120))
        XCTAssertEqual(none.reloadAt, at(7200))
        XCTAssertEqual(StopBoardCore.timeline([], now: t0, count: 3).reloadAt, at(1800))
        XCTAssertEqual(StopBoardCore.timeline([], now: t0, count: 3, refresh: WidgetPace.stop(firstIn: nil, minute: 600)).reloadAt, at(3600))
    }

    // MARK: 2.5

    func test_backgroundPace_vectors() {
        let b = obj(v["backgroundPace"])
        let c = obj(b["constants"])
        XCTAssertEqual(num(c["planEvery"]), BackgroundPace.planOften)
        XCTAssertEqual(num(c["planQuiet"]), BackgroundPace.planQuiet)
        XCTAssertEqual(num(c["planSoon"]), BackgroundPace.planSoon)
        XCTAssertEqual(num(c["wakeEvery"]), BackgroundPace.wakeEvery)
        XCTAssertEqual(num(c["alarmNear"]), BackgroundPace.alarmNear)
        XCTAssertEqual(num(c["nightMost"]), BackgroundPace.nightMost)
        XCTAssertEqual(num(c["wakeLeast"]), BackgroundPace.wakeLeast)
        XCTAssertGreaterThan(items(b["planEvery"]).count, 6)
        for e in items(b["planEvery"]) {
            XCTAssertEqual(BackgroundPace.planEvery(classIn: num(e["classIn"]), linked: flag(e["linked"])), num(e["want"]), name(e))
        }
        XCTAssertGreaterThan(items(b["wakeIn"]).count, 5)
        for e in items(b["wakeIn"]) {
            XCTAssertEqual(BackgroundPace.wakeIn(alarmIn: num(e["alarmIn"]), minute: int(e["minute"])), num(e["want"]), name(e))
        }
    }

    /// The wake never lands past 3 hours before the alarm (at night), and by day it is today's 50 minutes.
    func test_backgroundPace_neverPastThreeHoursBeforeTheAlarm() {
        var a = 10_801.0
        while a < 40_000 {
            for m in [0, 60, 200, 300, 1400] {
                let w = BackgroundPace.wakeIn(alarmIn: a, minute: m)
                XCTAssertLessThanOrEqual(w, max(60, a - 10_800), "\(a) \(m)")
                XCTAssertLessThanOrEqual(w, 7200)
            }
            XCTAssertEqual(BackgroundPace.wakeIn(alarmIn: a, minute: 600), 3000)
            a += 97
        }
    }

    /// (P3 review, iPhone only) The last way home due tonight keeps today's 50 minutes at night; else as `wakeIn`.
    func test_backgroundPace_lastWayHomeAtNight() {
        XCTAssertEqual(BackgroundPace.phoneWakeIn(alarmIn: nil, minute: 0, lastHomeDue: false), 7200)
        XCTAssertEqual(BackgroundPace.phoneWakeIn(alarmIn: nil, minute: 0, lastHomeDue: true), 3000)
        XCTAssertEqual(BackgroundPace.phoneWakeIn(alarmIn: nil, minute: 1400, lastHomeDue: true), 3000)
        XCTAssertEqual(BackgroundPace.phoneWakeIn(alarmIn: 11_000, minute: 60, lastHomeDue: true), 200)     // the alarm's own ask first
        XCTAssertEqual(BackgroundPace.phoneWakeIn(alarmIn: nil, minute: 600, lastHomeDue: false), 3000)    // by day as before
        for m in stride(from: 0, to: 24 * 60, by: 10) {
            for a: TimeInterval? in [nil, 5000, 11_000, 30_000] {
                XCTAssertLessThanOrEqual(BackgroundPace.phoneWakeIn(alarmIn: a, minute: m, lastHomeDue: true), 3000)
                XCTAssertLessThanOrEqual(BackgroundPace.phoneWakeIn(alarmIn: a, minute: m, lastHomeDue: true),
                                         BackgroundPace.wakeIn(alarmIn: a, minute: m))
            }
        }
    }

    /// (P3 ship, iPhone only, D20 as Android's `planEvery(classIn, linked)`) A calendar link keeps today's 50 minutes at
    /// night; the alarm's own earlier ask still comes first, and by day nothing changes.
    func test_backgroundPace_calendarLinkAtNight() {
        XCTAssertEqual(BackgroundPace.phoneWakeIn(alarmIn: nil, minute: 0, lastHomeDue: false, linked: false), 7200)
        XCTAssertEqual(BackgroundPace.phoneWakeIn(alarmIn: nil, minute: 0, lastHomeDue: false, linked: true), 3000)
        XCTAssertEqual(BackgroundPace.phoneWakeIn(alarmIn: nil, minute: 1400, lastHomeDue: false, linked: true), 3000)
        XCTAssertEqual(BackgroundPace.phoneWakeIn(alarmIn: 11_000, minute: 60, lastHomeDue: false, linked: true), 200)
        XCTAssertEqual(BackgroundPace.phoneWakeIn(alarmIn: nil, minute: 600, lastHomeDue: false, linked: true), 3000)
        XCTAssertEqual(BackgroundPace.phoneWakeIn(alarmIn: nil, minute: 0, lastHomeDue: true, linked: true), 3000)
        for m in stride(from: 0, to: 24 * 60, by: 10) {
            for a: TimeInterval? in [nil, 5000, 11_000, 30_000] {
                let linked = BackgroundPace.phoneWakeIn(alarmIn: a, minute: m, lastHomeDue: false, linked: true)
                XCTAssertLessThanOrEqual(linked, 3000, "\(String(describing: a)) \(m)")
                XCTAssertLessThanOrEqual(linked, BackgroundPace.wakeIn(alarmIn: a, minute: m))
                XCTAssertEqual(BackgroundPace.phoneWakeIn(alarmIn: a, minute: m, lastHomeDue: false),
                               BackgroundPace.wakeIn(alarmIn: a, minute: m))
            }
        }
    }

    // MARK: 2.6

    func test_replan_vectors() {
        let r = obj(v["replan"])
        let c = obj(r["constants"])
        XCTAssertEqual(num(c["clockJump"]), Replan.clockJump)
        XCTAssertEqual(num(c["nearAgain"]), Replan.nearAgain)
        XCTAssertEqual(num(c["farAgain"]), Replan.farAgain)
        XCTAssertEqual(num(c["soon"]), Replan.soon)
        XCTAssertEqual(items(r["forces"]).count, 12)
        for e in items(r["forces"]) {
            let cause = Replan.Cause(rawValue: (e["cause"] as? String) ?? "")
            XCTAssertNotNil(cause, "\(e)")
            if let cause { XCTAssertEqual(Replan.forces(cause, jump: num(e["jump"])), flag(e["want"]), "\(e)") }
        }
        XCTAssertGreaterThan(items(r["due"]).count, 5)
        for e in items(r["due"]) {
            let o = e["old"] as? [String: Any]
            let old: Replan.Old? = o.map { Replan.Old(classStart: at(num($0["classStart"]) ?? 0), beThere: at(num($0["beThere"]) ?? 0),
                                                      checked: at(num($0["checked"]) ?? 0)) }
            XCTAssertEqual(Replan.due(old: old, classStart: at(num(e["classStart"]) ?? 0), beThere: at(num(e["beThere"]) ?? 0),
                                      now: at(num(e["now"]) ?? 0), force: flag(e["force"])), flag(e["want"]), name(e))
        }
    }

    // MARK: 2.7

    func test_quietExtras_vectors() {
        let q = obj(v["quietExtras"])
        let c = obj(q["constants"])
        XCTAssertEqual(num(c["widgetMost"]), QuietExtras.widgetMost)
        XCTAssertEqual(num(c["friendsFactor"]), QuietExtras.friendsFactor)
        let list = obj(q["list"])
        XCTAssertEqual(strings(list["quiets"]), QuietExtras.What.allCases.map(\.rawValue))
        XCTAssertEqual(strings(list["never"]), QuietExtras.never)
        for n in QuietExtras.never { XCTAssertNil(QuietExtras.What(rawValue: n), n) }
        for e in items(q["quiet"]) {
            XCTAssertEqual(QuietExtras.quiet(saver: flag(e["saver"]), docked: flag(e["docked"]), starting: flag(e["starting"]),
                                             riding: flag(e["riding"])), flag(e["want"]), name(e))
        }
        for e in items(q["widgetReload"]) {
            XCTAssertEqual(QuietExtras.widgetReload(quiet: flag(e["quiet"]), reload: num(e["reload"]) ?? 0), num(e["want"]), "\(e)")
        }
        for e in items(q["friendsEvery"]) {
            XCTAssertEqual(QuietExtras.friendsEvery(quiet: flag(e["quiet"]), every: num(e["every"]) ?? 0), num(e["want"]), "\(e)")
        }
        for e in items(q["musicLooks"]) {
            XCTAssertEqual(QuietExtras.musicLooks(quiet: flag(e["quiet"]), screenOn: flag(e["screenOn"])), flag(e["want"]), "\(e)")
        }
        for e in items(q["mapDots"]) {
            XCTAssertEqual(QuietExtras.mapDots(quiet: flag(e["quiet"]), mapShown: flag(e["mapShown"])), flag(e["want"]), "\(e)")
        }
    }

    // MARK: 2.9

    private func change(_ s: String?) -> ActivityCadence.Change? {
        switch s {
        case "none": return ActivityCadence.Change.none
        case "say": return .say
        case "meaningful": return .meaningful
        case "look": return .look
        default: return nil
        }
    }

    func test_rideClock_vectors() {
        let r = obj(v["rideClock"])
        let c = obj(r["constants"])
        XCTAssertEqual(num(c["nearExtra"]), RideClock.nearExtra)
        XCTAssertEqual(num(c["cadenceNear"]), RideClock.cadenceNear)
        XCTAssertEqual(num(c["travelEvery"]), RideClock.travelOften)
        XCTAssertEqual(num(c["travelEveryOff"]), RideClock.travelEveryOff)
        XCTAssertEqual(num(c["freshFor"]), RideClock.freshFor)
        XCTAssertEqual(num(c["tickMost"]), RideClock.tickMost)
        XCTAssertEqual(num(c["friendsPoll"]), RideClock.friendsPoll)
        XCTAssertEqual(num(c["musicFront"]), RideClock.musicFront)
        XCTAssertEqual(num(c["musicBehind"]), RideClock.musicBehind)
        XCTAssertEqual(num(c["lockFarOff"]), RideClock.lockFarOff)
        // a friend's card as your friend sees it (the put's pace, the ride's tick, the friend's own Friends read): within
        // `freshFor` (D19)
        XCTAssertLessThanOrEqual(RideClock.travelEveryOff + RideClock.tickMost + RideClock.friendsPoll, RideClock.freshFor)
        XCTAssertLessThanOrEqual(RideClock.travelEveryOff + RideTick.every + RideClock.friendsPoll, RideClock.freshFor)
        for e in items(r["near"]) {
            XCTAssertEqual(RideClock.near(metresToStop: num(e["metresToStop"]), wakeMetres: num(e["wakeMetres"]),
                                          secondsToStop: num(e["secondsToStop"]), awake: flag(e["awake"])), flag(e["want"]), name(e))
        }
        for e in items(r["travelEvery"]) {
            XCTAssertEqual(RideClock.travelEvery(screenOn: flag(e["screenOn"]), near: flag(e["near"])), num(e["want"]), "\(e)")
        }
        for e in items(r["musicEvery"]) {
            XCTAssertEqual(RideClock.musicEvery(screenOn: flag(e["screenOn"]), near: flag(e["near"])), num(e["want"]), "\(e)")
        }
        XCTAssertEqual(items(r["lockGap"]).count, 10)
        for e in items(r["lockGap"]) {
            guard let ch = change(e["change"] as? String) else { XCTFail("\(e)"); continue }
            XCTAssertEqual(RideClock.lockGap(ch, cadenceNear: flag(e["cadenceNear"]), near: flag(e["near"]), screenOn: flag(e["screenOn"])),
                           num(e["want"]), name(e))
        }
    }

    /// The friends' put and read, and the Last.fm look, on the ride's clock: as before with the screen on or near.
    func test_rideClock_friendsAndMusicHosts() {
        let far = RideClock.travelEvery(screenOn: false, near: false)
        XCTAssertFalse(TravelAge.due(last: t0, now: at(79), every: far))
        XCTAssertTrue(TravelAge.due(last: t0, now: at(80), every: far))
        XCTAssertTrue(TravelAge.due(last: t0, now: at(55), every: RideClock.travelEvery(screenOn: true, near: false)))
        XCTAssertEqual(TravelAge.every, RideClock.travelOften)          // the default is the old 55 s
        XCTAssertTrue(TravelAge.due(last: t0, now: at(55)))
        XCTAssertLessThanOrEqual(RideClock.travelEveryOff + RideTick.every + RideClock.friendsPoll, TravelAge.freshFor)
        XCTAssertEqual(MusicShare.lookEveryLastfm, RideClock.musicFront)  // the Last.fm look as before when not slowed
    }

    /// (D19) The host's replay: the ride's tick every `RideTick.every`, your put when `TravelAge.due` with
    /// `RideClock.travelEvery(screenOn: false, near: false)` (the phone locked, far from the stop), your friend's Friends
    /// screen reading every `friendsPoll` (each offset). The card your friend holds is never older than `freshFor`, so it
    /// never turns "may have moved on" for this. The whole Friends check on the tick (the inbox) stays at 55 s.
    func test_rideClock_friendsCardAsAFriendSeesIt() {
        let gap = RideClock.travelEvery(screenOn: false, near: false)
        var worst = 0.0
        for offset in stride(from: 0.0, to: RideClock.friendsPoll, by: 1) {
            var lastPut: Date?
            var held: Date?                   // when the card your friend holds was sent
            var s = 0.0
            while s < 3600 {
                if s.truncatingRemainder(dividingBy: RideTick.every) == 0, TravelAge.due(last: lastPut, now: at(s), every: gap) {
                    lastPut = at(s)
                }
                if (s - offset).truncatingRemainder(dividingBy: RideClock.friendsPoll) == 0 { held = lastPut }
                if s > 600, let h = held { worst = max(worst, at(s).timeIntervalSince(h)) }
                s += 1
            }
        }
        XCTAssertGreaterThan(worst, RideTick.every)
        XCTAssertLessThanOrEqual(worst, TravelAge.freshFor, "worst \(worst)")
        XCTAssertEqual(RideClock.inboxEvery, TravelAge.every)
        XCTAssertEqual(RideClock.inboxEvery, 55)
    }

    /// Never fewer Live Activity updates near the stop, and what it says always at once.
    func test_rideClock_nearIsAsBefore() {
        for ch in [ActivityCadence.Change.none, .look, .meaningful, .say] {
            for cn in [false, true] {
                XCTAssertEqual(RideClock.lockGap(ch, cadenceNear: cn, near: true, screenOn: false), ActivityCadence.gap(ch, near: cn))
                XCTAssertEqual(RideClock.lockGap(ch, cadenceNear: cn, near: false, screenOn: true), ActivityCadence.gap(ch, near: cn))
            }
            // (D19) the Live Activity's own last 5 minutes alone: as before, whatever near's other inputs say
            XCTAssertEqual(RideClock.lockGap(ch, cadenceNear: true, near: false, screenOn: false), ActivityCadence.gap(ch, near: true))
        }
        XCTAssertEqual(RideClock.lockGap(.say, cadenceNear: false, near: false, screenOn: false), 0)
        XCTAssertEqual(RideClock.musicEvery(screenOn: false, near: true), RideTick.musicGap(fast: false, inFront: true))
    }
}
