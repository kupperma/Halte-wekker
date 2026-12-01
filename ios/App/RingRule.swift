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
