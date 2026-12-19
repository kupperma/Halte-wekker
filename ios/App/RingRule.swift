import Foundation

/// (0.43.4) How the trip's alarm rings, in one pure place (the inspection of 1 December: it had no tests), against
/// docs/ring-vectors.json (Android checks the same vectors):
///
/// - In use (the phone unlocked as it rings, and "Just a notification when I'm on my phone" on): one chime first; not
///   stopped within 30 s, it rings as usual after all (you may have dozed off with a video playing).
/// - No headphones with "Sound only with headphones" on: a strong buzz on repeat, never out of the speaker by itself;
///   out loud after a minute only with "Out loud if I don't stop it" on; out loud at once only after "Out loud this
///   ride" (one ride, never stored).
/// - The ride screen and the lock screen say it: "No headphones: the alarm will only buzz", while a leg's wake-up is
///   armed.
/// - The backup alarm: on by default, 3 minutes after the leg's arrival at your stop (its live time when there is one),
///   moved with it; off only when you turned it off.
///
/// Never louder than you asked: nothing here turns sound on by itself.
enum RingRule {
    struct Input: Equatable, Sendable {
        var inUse: Bool             // unlocked and in use as it rings
        var quietWhenInUse: Bool    // Settings: "Just a notification when I'm on my phone"
        var headphonesOnly: Bool    // Settings: "Sound only with headphones"
        var headphonesIn: Bool      // wired, USB or Bluetooth headphones in right now
        var loudThisRide: Bool      // "Out loud this ride", tapped on this ride
        var outLoudLater: Bool      // Settings: "Out loud if I don't stop it (after 1 min)"
        var demo: Bool = false      // the pretend ride always rings as usual
    }

    struct Decision: Equatable, Sendable {
        let kind: RingShow.Kind
        let sound: RingShow.Sound
        /// In use: not stopped within this many seconds, it rings as usual (`full`). Nil: it does already.
        let fullAfter: TimeInterval?
    }

    /// The in-use chime, not stopped this long: it rings as usual.
    static let inUseFullAfter: TimeInterval = 30

    /// It would only vibrate: headphones only, none in, and not "Out loud this ride".
    static func quiet(headphonesOnly: Bool, headphonesIn: Bool, loudThisRide: Bool) -> Bool {
        headphonesOnly && !headphonesIn && !loudThisRide
    }

    static func quiet(_ i: Input) -> Bool { quiet(headphonesOnly: i.headphonesOnly, headphonesIn: i.headphonesIn, loudThisRide: i.loudThisRide) }

    /// How a ring sounds as it starts.
    static func decide(_ i: Input) -> Decision {
        let q: Bool = quiet(i)
        let inUse: Bool = i.quietWhenInUse && i.inUse && !i.demo
        let kind: RingShow.Kind = RingShow.kind(inUse: inUse, quiet: q)
        let sound: RingShow.Sound = RingShow.sound(kind, quiet: q, outLoudLater: i.outLoudLater)
        return Decision(kind: kind, sound: sound, fullAfter: inUse ? inUseFullAfter : nil)
    }

    /// The in-use chime not stopped within `inUseFullAfter`: the ring as usual (vibration, and sound by the headphone
    /// rules), as if the phone weren't in use.
    static func full(_ i: Input) -> Decision {
        var j = i
        j.inUse = false
        return decide(j)
    }

    /// It's time to ring as usual after the in-use chime: `rangFor` seconds since it chimed, still ringing.
    static func fullDue(_ d: Decision, rangFor: TimeInterval, stillRinging: Bool) -> Bool {
        guard stillRinging, let after = d.fullAfter else { return false }
        return rangFor >= after
    }

    // MARK: the line on the ride screen and the lock screen

    static let buzzOnlyText = "No headphones: the alarm will only buzz"
    static let loudThisRideTitle = "Out loud this ride"

    /// "No headphones: the alarm will only buzz": a wake-up armed on this leg, and it would only vibrate (no headphones,
    /// headphones only on, not out loud this ride, and not "Out loud if I don't stop it").
    static func buzzOnly(wakeUpArmed: Bool, headphonesOnly: Bool, headphonesIn: Bool, loudThisRide: Bool, outLoudLater: Bool) -> Bool {
        wakeUpArmed && !outLoudLater && quiet(headphonesOnly: headphonesOnly, headphonesIn: headphonesIn, loudThisRide: loudThisRide)
    }

    // MARK: the backup alarm

    /// How the backup alarm is set: 3 minutes after the arrival (the default), after a number of minutes on the leg (as
    /// before 0.43.4), or off.
    enum Backup: Equatable, Sendable {
        case off
        case atArrival
        case after(minutes: Int)
    }

    /// The stored value of "3 min after arrival".
    static let backupAtArrival = -1
    /// How long after the leg's arrival at your stop.
    static let backupAfterArrival: TimeInterval = 180
    /// A new time moves it only when it changed this much (a live time's seconds aren't worth a new notification).
    static let backupMoveBy: TimeInterval = 20

    /// The setting as stored: never set (nil) is the new default, 3 minutes after the arrival; 0 is off (you chose it);
    /// a negative value is "after the arrival"; else the minutes on the leg you picked before.
    static func backup(stored: Int?) -> Backup {
        guard let s = stored else { return .atArrival }
        if s == 0 { return .off }
        if s < 0 { return .atArrival }
        return .after(minutes: s)
    }

    /// When the backup rings on this leg: only with a wake-up armed (a short leg or one started near its stop has
    /// none), and never in the past. `arrival`: the leg's arrival at your stop, live when known. Nil: none now.
    static func backupAt(_ b: Backup, arrival: Date?, legStart: Date, now: Date, wakeUp: Bool) -> Date? {
        guard wakeUp else { return nil }
        let at: Date
        switch b {
        case .off: return nil
        case .after(let m): at = legStart.addingTimeInterval(Double(m) * 60)
        case .atArrival:
            guard let a = arrival else { return nil }
            at = a.addingTimeInterval(backupAfterArrival)
        }
        return at > now ? at : nil
    }

    /// Move the scheduled backup (`was`) to `to`: a new time, or none any more.
    static func backupMoves(was: Date?, to: Date?) -> Bool {
        switch (was, to) {
        case (nil, nil): return false
        case let (w?, t?): return abs(w.timeIntervalSince(t)) >= backupMoveBy
        default: return true
        }
    }

    // MARK: (0.57.0, Berlin) the time ring before a German stop

    /// The least it rings before the arrival.
    static let beforeLeadMin: TimeInterval = 120
    /// The speeds the lead is worked out with: the wake distance at 25 m/s on a train, 10 m/s on a bus.
    static let beforeTrainSpeed: Double = 25
    static let beforeBusSpeed: Double = 10
    /// Not within this of now (it would ring at once on a time that is already as good as here).
    static let beforeMinAhead: TimeInterval = 30
    /// The planned ride's arrival counts only when that ride leaves within this of the leg's start (the re-plan's own
    /// window, `TripManager.refreshEta`).
    static let beforePlannedWindow: TimeInterval = 40 * 60

    /// When the time ring goes before the arrival: `arrival − max(120 s, wake metres / speed)`, only if that is more than
    /// 30 s from now; nil when off or with no arrival. Byte for byte Android's `WakeRules.backupAt` (the backup Android
    /// rings before the arrival), docs/germany-vectors.json `beforeArrival`. Times in seconds.
    static func beforeArrival(arrival: Double?, isTrain: Bool, wakeMetres: Double, now: Double, enabled: Bool) -> Double? {
        guard enabled, let a = arrival, a.isFinite else { return nil }
        let lead: Double = max(beforeLeadMin, wakeMetres / (isTrain ? beforeTrainSpeed : beforeBusSpeed))
        let at: Double = a - lead
        return at > now + beforeMinAhead ? at : nil
    }

    /// (0.57.0) The ring by time may be armed, and may ring, on this leg: asleep (as the backup), or a quiet leg to a plainly
    /// German stop. A short leg (`ShortLeg.isShort`: no longer than its wake distance, 5 km for a train by default) goes
    /// quiet on its first fix inside the wake distance, on a hand pick there, or 60 s into dead reckoning, and its quiet
    /// "Get off at the next stop" waits for a GPS fix: most Berlin U-Bahn and tram legs are that short, and underground no
    /// fix comes. So to a German stop the ring by time stays. Awake after a ring, ringing, done: none. Dutch and Belgian
    /// quiet legs: none, as before. The same rule as Android's `QuietRing.armed`, docs/germany-vectors.json `quietRing`.
    static func quietRing(sleeping: Bool, awake: Bool, quiet: Bool, german: Bool) -> Bool {
        sleeping || (awake && quiet && german)
    }

    /// (0.57.0) Whether, and when, the time ring before the stop is armed on this leg: underground (the U-Bahn) there is
    /// no GPS and no vehicle feed, so without it the first ring would be the backup 3 minutes after the arrival. Only:
    /// - for a plainly German wake stop (`german`): Dutch and Belgian stops never get it;
    /// - while the leg's wake-up is armed (`sleeping`), or the leg is a quiet one (`awake` and `quietLeg`: `quietRing`);
    ///   with a leg, not while a leg begins (`backupHold`);
    /// - with the leg's backup on (`on`: `setBackup` with anything but off; a ring, a stop and the trip's end set it off).
    /// The arrival is the backup's own (`arrival`: the live or re-planned time); with none, the planned ride's (`planned`),
    /// only when that ride leaves (`plannedDeparture`) within 40 minutes of the leg's start. For the same arrival it is
    /// always at least 300 s before the backup (180 s after the arrival), so it never rings later than that.
    /// `armed`: the time it is armed for now, if any. Not within 30 s of now applies only when arming it: once armed, a
    /// new time that is that near (the same arrival refreshed in its last 30 s, or one moved earlier) keeps it, and one
    /// already gone rings it at once (`now` + 1 s). It is dropped only when a gate above says off or no arrival is known.
    static func beforeStop(german: Bool, sleeping: Bool, awake: Bool = false, quietLeg: Bool, hasLeg: Bool, backupHold: Bool,
                           on: Bool, arrival: Date?, planned: Date?, plannedDeparture: Date?, legStart: Date,
                           isTrain: Bool, wakeMetres: Double, now: Date, armed: Date? = nil) -> Date? {
        guard german, quietRing(sleeping: sleeping, awake: awake, quiet: quietLeg, german: german), hasLeg, !backupHold, on
        else { return nil }
        var a: Date? = arrival
        if a == nil, let p = planned, let d = plannedDeparture, abs(d.timeIntervalSince(legStart)) < beforePlannedWindow { a = p }
        guard let arr = a?.timeIntervalSince1970, arr.isFinite else { return nil }
        // within 30 s of now (or gone): only an armed one stays, never later than it is due, never in the past
        // (improve A2: the shared `keepBefore`, which Android's backup now uses too)
        guard let t = keepBefore(arrival: arr, isTrain: isTrain, wakeMetres: wakeMetres, now: now.timeIntervalSince1970,
                                 enabled: true, armed: armed != nil) else { return nil }
        return Date(timeIntervalSince1970: t)
    }

    /// (improve A2) The time ring before the arrival, kept once armed: `beforeArrival` when that gives a time; else, when
    /// a before-arrival time was already armed on this leg (`armed`), `arrival − lead` but never in the past (`now` + 1 s),
    /// so a re-schedule in its last 30 s (a live time refreshed) keeps it before the stop instead of dropping it; else
    /// nil. `armed` is only "one was armed": the time always follows the current arrival, so a stop that comes sooner
    /// rings sooner, never later. Off (`enabled` false) or no arrival: nil. The same rule as Android's
    /// `RingRule.keepBefore`, docs/improve1-vectors.json `keepBefore`. Times in seconds.
    static func keepBefore(arrival: Double?, isTrain: Bool, wakeMetres: Double, now: Double, enabled: Bool, armed: Bool) -> Double? {
        if let t = beforeArrival(arrival: arrival, isTrain: isTrain, wakeMetres: wakeMetres, now: now, enabled: enabled) { return t }
        guard enabled, armed, let a = arrival, a.isFinite else { return nil }
        let lead: Double = max(beforeLeadMin, wakeMetres / (isTrain ? beforeTrainSpeed : beforeBusSpeed))
        return max(a - lead, now + 1)
    }

    /// The backup's notification makes a sound (it's what rings if iOS stopped the app): unless it would only vibrate,
    /// or "Out loud if I don't stop it" is on.
    static func backupSound(headphonesOnly: Bool, headphonesIn: Bool, loudThisRide: Bool, outLoudLater: Bool) -> Bool {
        outLoudLater || !quiet(headphonesOnly: headphonesOnly, headphonesIn: headphonesIn, loudThisRide: loudThisRide)
    }
}

/// (0.43.4) The Live Activity's stale date: a few minutes ahead on each update, longer on a long leg (updates come
/// less often there), so a lock screen nothing updates any more (the app was closed) shows that it isn't live.
enum LiveStale {
    static let near: TimeInterval = 4 * 60
    static let far: TimeInterval = 10 * 60
    /// A leg with more than this left counts as long.
    static let longLeg: TimeInterval = 30 * 60
    /// Sent again this long before it would go stale, also when nothing changed.
    static let refreshBefore: TimeInterval = 60

    static func after(secondsToStop s: Double?) -> TimeInterval {
        guard let s, s.isFinite, s > longLeg else { return near }
        return far
    }

    /// The update is due again although nothing changed: it would go stale within `refreshBefore`.
    static func refreshDue(sinceLast: TimeInterval, secondsToStop s: Double?) -> Bool {
        sinceLast >= after(secondsToStop: s) - refreshBefore
    }
}
