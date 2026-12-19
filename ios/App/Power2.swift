import Foundation

// (0.56.2, power wave P3 "medium effort", PLAN wave 2) The saving rules both apps share, as Android has them (ride/
// WatchEnd.kt, ride/TripEnd.kt, work/BackgroundPace.kt, school/Replan.kt, core/QuietExtras.kt, friends/RideClock.kt;
// Shared/WidgetPace.swift here): the same names and numbers, against docs/power-wave2-vectors.json (checked by
// PowerWave2Tests). Foundation only, plain values. None of them reads or writes a wake or alarm input.

/// (2.2: ios-gps-L3, Android and-gps-L2) A watch before a trip you went away from ends by itself, also when you moved
/// 300 m or more (the travel core's own rule, `TC.Watch.mayStop`, ends one only when you stayed): the watched way (the
/// docked one) left 20 minutes ago and nothing holds it, no deadline is ahead, your newest fix is usable, you are more
/// than 400 m (beyond its accuracy) from every stop of the watch's ways, and you were not at a bus or train's speed, and
/// nothing moved with you, for 10 minutes. Never at a stop of the trip, never at bus speed; the host ends it with the
/// quiet "Stopped watching" notice. The watch only looks for the bus you get on: no ride runs, so no alarm is touched.
enum WatchEnd {
    static let after: TimeInterval = 20 * 60
    static let awayMetres = 400.0
    static let calm: TimeInterval = 10 * 60
    static let maxAccuracy = 200.0

    /// The reason the host logs, and the notice's words.
    static let why = "you went elsewhere"
    static let notice = "The trip you were waiting for has gone and you went elsewhere"

    static func away(left: Bool, sinceAnchor: TimeInterval?, nearestStop: Double?, accuracy: Double, calmFor: TimeInterval?,
                     deadlineIn: TimeInterval?) -> Bool {
        guard left else { return false }
        guard let since = sinceAnchor, since.isFinite, since >= after else { return false }
        if let d = deadlineIn, !d.isFinite || d > 0 { return false }
        guard accuracy.isFinite, accuracy >= 0, accuracy < maxAccuracy else { return false }
        guard let m = nearestStop, m.isFinite, m - accuracy > awayMetres else { return false }
        guard let c = calmFor, c.isFinite else { return false }
        return c >= calm
    }
}

// MARK: iPhone only (P3 review, not in docs/): the host's guards around `WatchEnd.away` (GoStore.stopIfAway)

extension WatchEnd {
    /// s: a fix older than this is current only while the GPS has run with a distance filter since it.
    static let fixFresh: TimeInterval = 120
    /// s: ways on screen older than this (or a saved answer, or none) say nothing, so the watch goes on.
    static let answerOld: TimeInterval = 5 * 60
    /// m: getting this much nearer to a stop of the ways planned from where you are, against your distance between
    /// `nearerFrom` and `nearerTo` ago, holds the watch (you may be walking to a farther stop after missing the bus).
    static let nearerBy = 100.0
    static let nearerFrom: TimeInterval = 2 * 60
    static let nearerTo: TimeInterval = 5 * 60

    /// The accuracy to judge your newest fix by (`away`'s `accuracy`): as it is while at most `fixFresh` old; older, while
    /// the trip engine's GPS has run with a distance filter since it (`filterSince`, m; nil: not so), its accuracy plus
    /// that filter: the iPhone sends no fix while you stand still, so no newer fix means you moved less than the filter
    /// (as `GoGPS.standing` takes it); else -1 (no usable fix).
    static func phoneAccuracy(age: TimeInterval, accuracy: Double, filterSince: Double?) -> Double {
        guard age.isFinite, accuracy.isFinite, accuracy >= 0 else { return -1 }
        if age <= fixFresh { return accuracy }
        guard let f = filterSince, f.isFinite, f > 0 else { return -1 }
        return accuracy + f
    }

    /// The watch may end now at all: never while "Keep looking with the screen off" runs, never offline, and only with a
    /// live answer on screen at most `answerOld` old (`answerAge`; nil: none, or a saved one).
    static func phoneMay(lookingOff: Bool, online: Bool, answerAge: TimeInterval?) -> Bool {
        guard !lookingOff, online, let a = answerAge, a.isFinite, a >= -5 else { return false }
        return a <= answerOld
    }

    /// Getting nearer to a stop: `log`, your distance to the nearest boarding stop of the ways planned from where you are,
    /// by time; `metres`, that distance now. Not known now, or none logged between `nearerFrom` and `nearerTo` ago: nearer
    /// (the watch goes on). Standing still somewhere keeps the distance, so it ends there.
    static func nearer(_ log: [(t: Date, metres: Double)], metres: Double?, now: Date) -> Bool {
        guard let m = metres, m.isFinite else { return true }
        let then = log.filter { e in
            let a: TimeInterval = now.timeIntervalSince(e.t)
            return a >= nearerFrom && a <= nearerTo && e.metres.isFinite
        }
        guard !then.isEmpty else { return true }
        return then.contains { $0.metres - m >= nearerBy }
    }

    /// The ways on screen count among the watch's stops only while you are within `awayMetres` of where the watch began
    /// (`fromStart`, m; nil: not known) with a fix under `maxAccuracy`: the ways planned again from wherever you went
    /// always board near you, so they would keep every watch going.
    static func keepsStart(fromStart: Double?, accuracy: Double) -> Bool {
        guard let m = fromStart, m.isFinite, accuracy.isFinite, accuracy >= 0, accuracy < maxAccuracy else { return false }
        return m <= awayMetres
    }
}

/// (2.2: Android and-gps-L3, and-gps-L4) A trip nobody is on ends by itself, with a visible "Trip ended" notice. The
/// iPhone has ended a trip at a change this way since 0.42.25 (`TransferPolicy.giveUp`, which `giveUp` is); the first
/// leg never boarded (`notBoarded`) and the alarm stopped far from the ride (`afterAlarm`) are Android's levers, kept
/// here as the shared rule (tested against the same vectors) and not wired on the iPhone.
enum TripEnd {
    static let giveUpAfter: TimeInterval = TransferPolicy.giveUpAfter
    static let standFor: TimeInterval = TransferPolicy.standFor
    static let graceBefore: TimeInterval = TransferPolicy.departureGrace.before
    static let graceAfter: TimeInterval = TransferPolicy.departureGrace.after
    static let nearStart = 500.0
    /// (P3 review, DECISIONS D16) m from the leg's first stop (beyond the fix's accuracy) within which the first leg
    /// never ends: you may be waiting there for a later one.
    static let atStop = 200.0
    static let alarmStandFor: TimeInterval = 20 * 60
    static let offRoadMetres = 1000.0
    static let stopRoom = 2000.0

    static let whyChange = "no ride an hour after the change"
    static let whyFirst = "not on board an hour after it left"
    static let whyAlarm = "the alarm rang, and you stood still 20 minutes away from the ride"

    /// At a change: `TransferPolicy.giveUp` itself.
    static func giveUp(since: Date, firstKnown: Date?, standingSince: Date?, listed: [Date], now: Date) -> Bool {
        TransferPolicy.giveUp(since: since, firstKnown: firstKnown, standingSince: standingSince, listed: listed, now: now)
    }

    /// The first leg never boarded: within 500 m of where the trip began (or the leg's first stop, the nearer:
    /// `fromStart`) and `giveUp` from its departure (live, else planned). (P3 review, D16) Never within `atStop` of the
    /// leg's first stop (`fromStop`, less the fix's accuracy; nil: not known, so never): standing there, you may be
    /// waiting for a later one.
    static func notBoarded(departure: Date, standingSince: Date?, fromStart: Double?, fromStop: Double?, listed: [Date],
                           now: Date) -> Bool {
        guard let m = fromStart, m.isFinite, m <= nearStart else { return false }
        guard let stop = fromStop, stop.isFinite, stop > atStop else { return false }
        return giveUp(since: departure, firstKnown: nil, standingSince: standingSince, listed: listed, now: now)
    }

    /// The leg's alarm rang and you stopped it (`awake`), you stood still 20 minutes, the leg's stop is more than the
    /// wake distance and 2 km away, and you are clearly not on it: more than 1 km from the leg's road (nil: not known),
    /// or within 500 m of where the trip began. Standing on the leg's road (a train held up) never ends it.
    static func afterAlarm(awake: Bool, standingFor: TimeInterval?, metresToStop: Double?, wakeMetres: Double?,
                           offRoad: Double?, fromStart: Double?) -> Bool {
        guard awake, let st = standingFor, st.isFinite, st >= alarmStandFor else { return false }
        guard let m = metresToStop, m.isFinite, let w = wakeMetres, w.isFinite, m > w + stopRoom else { return false }
        let off: Bool = offRoad.map { $0.isFinite && $0 > offRoadMetres } ?? false
        let home: Bool = fromStart.map { $0.isFinite && $0 <= nearStart } ?? false
        return off || home
    }

    // MARK: (improve C2) Android's composition, mirrored (pure; not wired on the iPhone, which keeps its own trip ends:
    // `TransferPolicy` at a change, 10 minutes after the last stop)

    /// Which rule looks at the leg now (Android `TripEnd.Where`).
    enum Where: Equatable, Sendable { case change, first, alarm }

    /// A leg after the trip's first one (`firstLeg`: the leg the trip started on), asleep with no vehicle: at a change
    /// (`giveUp`); the first leg asleep with no vehicle: `notBoarded`; awake (the alarm rang and you stopped it):
    /// `afterAlarm`. A vehicle found for the leg: none. `legAt`: the leg's number (Android's `index`).
    static func `where`(legAt: Int, firstLeg: Int, vehicleFound: Bool, asleep: Bool, awake: Bool) -> Where? {
        if vehicleFound { return nil }
        if asleep && legAt > firstLeg { return .change }
        if asleep && legAt == firstLeg { return .first }
        if awake { return .alarm }
        return nil
    }

    /// What the host knows on a fresh good fix (Android `TripEnd.Look`; times in seconds): `legStart` when this leg began
    /// (at a change, when you got there), `departure` the leg's, `standingSince` the change anchor, `listed` the departures
    /// listed for the leg at its stop, `toStart` m to where the trip began, `toFirstStop` m to the leg's first stop,
    /// `accuracy` the fix's, and for `afterAlarm` the leg's stop, the wake distance and the leg's road.
    struct Look: Equatable, Sendable {
        var legAt: Int
        var firstLeg: Int
        var vehicleFound: Bool
        var asleep: Bool
        var awake: Bool
        var legStart: Double
        var departure: Double
        var standingSince: Double?
        var listed: [Double]
        var toStart: Double?
        var toFirstStop: Double?
        var accuracy: Double
        var metresToStop: Double?
        var wakeMetres: Double?
        var offRoad: Double?
        var now: Double
    }

    /// The trip ends now, and why (the field log's words); nil: it goes on. The first leg: the nearer of the trip's start
    /// and the leg's first stop, and never within `atStop` of that stop (less the fix's accuracy). After the alarm: near
    /// where the trip began only (the leg's first stop is on its road). docs/improve1-vectors.json `tripEndDecide`.
    static func decide(_ l: Look) -> String? {
        let d = { (t: Double) in Date(timeIntervalSince1970: t) }
        switch `where`(legAt: l.legAt, firstLeg: l.firstLeg, vehicleFound: l.vehicleFound, asleep: l.asleep, awake: l.awake) {
        case .change:
            return giveUp(since: d(l.legStart), firstKnown: d(l.departure), standingSince: l.standingSince.map(d),
                          listed: l.listed.map(d), now: d(l.now)) ? whyChange : nil
        case .first:
            let fromStart: Double? = [l.toStart, l.toFirstStop].compactMap { $0 }.min()
            let fromStop: Double? = l.toFirstStop.map { max(0, $0 - max(0, l.accuracy)) }
            return notBoarded(departure: d(l.departure), standingSince: l.standingSince.map(d), fromStart: fromStart,
                              fromStop: fromStop, listed: l.listed.map(d), now: d(l.now)) ? whyFirst : nil
        case .alarm:
            return afterAlarm(awake: true, standingFor: l.standingSince.map { l.now - $0 }, metresToStop: l.metresToStop,
                              wakeMetres: l.wakeMetres, offRoad: l.offRoad, fromStart: l.toStart) ? whyAlarm : nil
        case nil:
            return nil
        }
    }
}

/// (2.5: ios-net-L7, ios-ui-L11, measure-L13; Android and-net-L2) Background wakes only as often as something is due.
/// Both apps test both rules; the iPhone runs `wakeIn` (its next background refresh ask, `SchoolAlarm.scheduleBackground`,
/// before the earlier Leave now and morning check asks), Android `planEvery`. The school alarm itself, Leave now, the
/// morning check and a calendar change seen in front are as before.
enum BackgroundPace {
    /// (the vectors' `planEvery`: named apart from the rule `planEvery(classIn:)`)
    static let planOften: TimeInterval = 3600
    static let planQuiet: TimeInterval = 6 * 3600
    /// `SchoolPlan` soon (36 h) and far again (6 h): a day entering the near window is planned on time.
    static let planSoon: TimeInterval = 42 * 3600
    static let wakeEvery: TimeInterval = 50 * 60
    static let alarmNear: TimeInterval = 3 * 3600
    static let nightMost: TimeInterval = 2 * 3600
    static let wakeLeast: TimeInterval = 60

    /// Android's school-plan job: hourly while the next class day's first class is at most 42 hours off, else every 6.
    /// (P3 review, D20) Hourly while a calendar link is set (`linked`): on Android the job is the link's only background
    /// read.
    static func planEvery(classIn: TimeInterval?, linked: Bool) -> TimeInterval {
        if linked { return planOften }
        guard let c = classIn, c.isFinite else { return planQuiet }
        return c <= planSoon ? planOften : planQuiet
    }

    /// The iPhone's next background refresh (s from now): today's 50 minutes from 3 hours before the next school alarm
    /// (`alarmIn`, nil: none) and by day; at night 2 hours at most, and never past 3 hours before the alarm.
    static func wakeIn(alarmIn: TimeInterval?, minute: Int) -> TimeInterval {
        let a: TimeInterval? = alarmIn.flatMap { $0.isFinite ? $0 : nil }
        if let a, a > 0, a <= alarmNear { return wakeEvery }
        if !WidgetPace.night(minute: minute) { return wakeEvery }
        var w: TimeInterval = nightMost
        if let a, a > alarmNear { w = min(w, a - alarmNear) }
        return max(wakeLeast, w)
    }
}

// MARK: iPhone only (P3 review, not in docs/): the last way home and a calendar link at night

extension BackgroundPace {
    /// The iPhone's next background refresh as the host asks it: `wakeIn`, but today's 50 minutes at night too while the
    /// last way home is due tonight (`lastHomeDue`: its switch on, the evening, away from Home or a way home pending;
    /// `TravelNotes.lastHomeDue`), which asks again hourly or after you moved a kilometre (`LastTrip.refreshEvery`).
    /// (P3 ship, D20 as on Android's `planEvery(classIn, linked)`) And while a calendar link is set (`linked`): the
    /// background refresh is the link's only read with the app closed, so a changed link is seen within the hour, as
    /// before.
    static func phoneWakeIn(alarmIn: TimeInterval?, minute: Int, lastHomeDue: Bool, linked: Bool = false) -> TimeInterval {
        let w: TimeInterval = wakeIn(alarmIn: alarmIn, minute: minute)
        return lastHomeDue || linked ? min(w, wakeEvery) : w
    }
}

/// (2.6: miss-L2; Android and-net-L1, and-net-L17) A change re-plans only the days that changed. Every class day is
/// planned again (`forces`) only after a restart, an update, a time zone change, a clock change of more than 10 minutes
/// and 75 minutes before the alarm (Android's morning live times); a calendar change, a calendar link's new text or an
/// hourly plan go through `due` per day: a moved first class or be-there time (a cancelled first class moves it, or
/// drops the day, which is cancelled at once outside `due`) is planned again at once, so the alarm is never set later
/// for a moved class. `due` is the per-day rule `SchoolAlarm.plan` has used since 0.20.7.
enum Replan {
    static let clockJump: TimeInterval = 600
    static let nearAgain: TimeInterval = 14 * 60
    static let farAgain: TimeInterval = 6 * 3600
    static let soon: TimeInterval = 36 * 3600

    enum Cause: String, CaseIterable {
        case boot, update, timezone, early, clock, calendar, link, hourly
    }

    /// Plan every class day again for this cause (`jump`: how far the clock moved, s; nil: not known, so it forces).
    static func forces(_ cause: Cause, jump: TimeInterval?) -> Bool {
        switch cause {
        case .boot, .update, .timezone, .early: return true
        case .clock:
            guard let j = jump, j.isFinite else { return true }
            return abs(j) > clockJump
        case .calendar, .link, .hourly: return false
        }
    }

    /// A day as it was planned last.
    struct Old: Equatable {
        let classStart: Date
        let beThere: Date
        let checked: Date
    }

    /// Plan this day now: forced, or not planned yet, or its first class or be-there time moved; else after 14 minutes
    /// while its first class is less than 36 hours off, after 6 hours further out.
    static func due(old: Old?, classStart: Date, beThere: Date, now: Date, force: Bool) -> Bool {
        if force { return true }
        guard let o = old else { return true }
        if o.classStart != classStart || o.beThere != beThere { return true }
        let near: Bool = classStart.timeIntervalSince(now) < soon
        return now.timeIntervalSince(o.checked) >= (near ? nearAgain : farAgain)
    }
}

/// (2.7: ios-net-L14; Android and-net-L14, and-net-L21, and-ui-L9; DECISIONS D1) Low Power Mode quiets the extras on a
/// fixed list (`What`), and only while no trip is docked, starting or riding. Nothing that feeds the dock, boarding, the
/// ride, the alarm or the Live Activity is on the list (`never`); those never read `quiet`.
enum QuietExtras {
    static let widgetMost: TimeInterval = 30 * 60
    static let friendsFactor = 2.0

    /// The whole list, in the shared order.
    enum What: String, CaseIterable {
        case widgets, friends, music, mapDots
    }

    /// Never slowed by Low Power Mode.
    static let never = ["dock", "boarding", "ride", "alarm", "rideNotification", "watch", "regionLook", "tripUpdates", "schoolAlarm"]

    /// Quiet: Low Power Mode on and no trip docked (a docked trip or a watch), starting (the look after leaving a place,
    /// a trip starting) or riding.
    static func quiet(saver: Bool, docked: Bool, starting: Bool, riding: Bool) -> Bool { saver && !docked && !starting && !riding }

    /// A widget's network reload: no sooner than 30 minutes while quiet.
    static func widgetReload(quiet: Bool, reload: TimeInterval) -> TimeInterval { quiet ? max(reload, widgetMost) : reload }

    /// Friends polling (the Friends screen, the chat): half speed while quiet.
    static func friendsEvery(quiet: Bool, every: TimeInterval) -> TimeInterval { quiet ? every * friendsFactor : every }

    /// Music lookups: off with the screen off while quiet.
    static func musicLooks(quiet: Bool, screenOn: Bool) -> Bool { !(quiet && !screenOn) }

    /// The map's live vehicle dots: only while the map is on screen while quiet.
    static func mapDots(quiet: Bool, mapShown: Bool) -> Bool { !quiet || mapShown }
}

/// (2.9: ios-net-L5, ios-net-L6, ios-ui-L7, ios-ui-L8; Android miss-L3, and-net-L16, and-ui-L10; DECISIONS D2) Music,
/// Friends and the lock screen on the ride's clock: with the screen off and far from the stop, a friend's card may be up
/// to 150 s old, a song up to 30 s late, and the Live Activity's times and distance go a little less often (what it
/// says, at once, always). Near the stop (`near`: within the wake distance and 2 km, the last 5 minutes, awake, or not
/// known) nothing slows. Never a wake input.
enum RideClock {
    static let nearExtra = 2000.0
    static let cadenceNear: TimeInterval = ActivityCadence.nearWithin
    /// (the vectors' `travelEvery`: named apart from the rule `travelEvery(screenOn:near:)`)
    static let travelOften: TimeInterval = 55
    /// (P3 review, D19: was 110) So a friend's card, as your friend sees it, stays fresh: `travelEveryOff` + `tickMost`
    /// + `friendsPoll` at most `freshFor`.
    static let travelEveryOff: TimeInterval = 80
    static let freshFor: TimeInterval = 150
    static let tickMost: TimeInterval = 30
    /// s: how often a friend's Friends screen reads your card (`FriendsScreen`'s poll).
    static let friendsPoll: TimeInterval = 30
    /// (D19) The whole Friends check on the ride's tick (the inbox: chat, buddy alerts, delays on shared rides; and your
    /// friends' trips): every 55 s whatever the screen, as before. Only your own trip's put follows `travelEvery`.
    static let inboxEvery: TimeInterval = travelOften
    static let musicFront: TimeInterval = 15
    static let musicBehind: TimeInterval = 30
    static let lockFarOff: TimeInterval = 180

    static func near(metresToStop: Double?, wakeMetres: Double?, secondsToStop: TimeInterval?, awake: Bool) -> Bool {
        if awake { return true }
        if let s = secondsToStop, s.isFinite, s <= cadenceNear { return true }
        guard let m = metresToStop, m.isFinite, let w = wakeMetres, w.isFinite else { return true }
        return m <= w + nearExtra
    }

    /// The friends trip put and the friends' trips read: every 55 s with the screen on or near, else 80 s (the Friends
    /// inbox on the ride's tick stays at 55 s: `FriendTravelShare.tick`).
    static func travelEvery(screenOn: Bool, near: Bool) -> TimeInterval { screenOn || near ? travelOften : travelEveryOff }

    /// A Spotify or Last.fm look: every 15 s with the screen on or near, else 30 s.
    static func musicEvery(screenOn: Bool, near: Bool) -> TimeInterval { screenOn || near ? musicFront : musicBehind }

    /// The Live Activity's gap for a change: `ActivityCadence.gap` with the screen on, near, or (P3 review, D19) in its
    /// own last 5 minutes (`cadenceNear`, which may run ahead of `near`'s inputs: never fewer near the stop); far with the
    /// screen off, the times and the distance every 3 minutes, what it says at once.
    static func lockGap(_ c: ActivityCadence.Change, cadenceNear: Bool, near: Bool, screenOn: Bool) -> TimeInterval? {
        if screenOn || near || cadenceNear { return ActivityCadence.gap(c, near: cadenceNear) }
        switch c {
        case .none: return nil
        case .say: return 0
        case .meaningful, .look: return lockFarOff
        }
    }
}
