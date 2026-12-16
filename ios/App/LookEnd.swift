import Foundation

/// (power P2, 1.1) A Fastest trip that was only looked at ends once you leave the app. Opened from "Stops around you"
/// (`GoStore.openToLook`) and nothing taken, nothing docked: its watching used to go on behind the lock screen for up
/// to three hours of the best GPS (`GoStore.maxHours`), because with nothing docked the watch follows the next
/// departure and never sees one leave (`GoWatch.current`). Now, a minute after the app went to the background, it closes
/// as the sheet's own close does (`WatchKeep`: a look with nothing docked stops).
/// What it gives up, on purpose: no auto-start if you board after leaving the app. You can still start the ride by
/// hand, or tap "Keep looking with the screen off" first, which keeps it going (its own 45 minutes, `BackgroundLook`),
/// and the sheet says so (`hint`). When that look ends behind the screen, this look ends too (`wait`).
/// Never while a trip runs (no ride, no alarm, no Live Activity of a ride is touched), never a docked trip (Take, a
/// planned trip, a trip in the dock: those keep watching as before), never while it looks with the screen off.
/// Plain values, Foundation only (tested: LookEndTests).
enum LookEnd {
    /// This long behind the screen first: a quick look at another app doesn't end it.
    static let grace: TimeInterval = 60

    struct Input: Equatable, Sendable {
        /// Opened from the stops around you only to look (`GoStore.browsing`).
        var browsing: Bool
        /// Shown in the dock (`GoStore.docked`).
        var docked: Bool
        /// The dock holds a trip of its own (`GoStore.dockedTrip`).
        var hasDockedTrip: Bool
        /// "Keep looking with the screen off" is on (`GoStore.lookingOff`).
        var lookingOff: Bool
        /// No trip runs (`TripManager.phase == .idle`).
        var idle: Bool
        /// How long the app has been in the background (nil: it isn't).
        var behindFor: TimeInterval?
    }

    /// Only looked at: opened to look (`GoStore.openToLook`, the only way a trip opens without docking) and nothing
    /// taken, nothing in the dock. A trip that was docked once (Take, Siri, a planned trip, the dock) is never this,
    /// even while its whole screen is up.
    static func justLooking(browsing: Bool, docked: Bool, hasDockedTrip: Bool) -> Bool {
        browsing && !docked && !hasDockedTrip
    }

    /// The look ends now: only looked at, no trip running, not looking with the screen off, and the app has been in
    /// the background for `grace` or longer.
    static func ends(_ i: Input) -> Bool {
        guard i.idle, !i.lookingOff else { return false }
        guard justLooking(browsing: i.browsing, docked: i.docked, hasDockedTrip: i.hasDockedTrip) else { return false }
        guard let b = i.behindFor, b.isFinite else { return false }
        return b >= grace
    }

    /// (power P2 review) When to check again, in seconds from now (0: it ends now, as `ends`); nil: nothing to check,
    /// because it's in front, not only looked at, a trip runs, or "Keep looking with the screen off" is on. That look
    /// keeps it going only while it lasts: when it ends behind the screen (its 45 minutes ran out, or Stop on its Live
    /// Activity), this is asked again (`GoStore.endLookingOff`), so the watching it kept going doesn't run on for hours.
    static func wait(_ i: Input) -> TimeInterval? {
        guard i.idle, !i.lookingOff else { return nil }
        guard justLooking(browsing: i.browsing, docked: i.docked, hasDockedTrip: i.hasDockedTrip) else { return nil }
        guard let b = i.behindFor, b.isFinite else { return nil }
        return max(0, grace - b)
    }

    /// Under "Keep looking with the screen off" while it is only looked at: what leaving the app does.
    static let hint = "Only looking · it stops a minute after you leave the app"
}

/// (power P2, 1.7, ios-gps-L5 b) A watched bus line with none to follow ("No more for now") ends after half an hour
/// of finding none, with one quiet notice, instead of keeping the app awake on location for the rest of its three hours
/// (`LineWatchStore.maxHours`). A line watch only tells you things: it never touches a trip or an alarm.
enum LineWatchEnd {
    static let after: TimeInterval = 30 * 60

    /// Since when it has had none to follow: kept while there's still none, from now when it just lost its bus, gone once
    /// it follows one again.
    static func noneSince(_ old: Date?, following: Bool, now: Date) -> Date? {
        if following { return nil }
        return old ?? now
    }

    /// It ends now: none to follow for `after` or longer.
    static func ends(noneSince: Date?, now: Date) -> Bool {
        guard let s = noneSince else { return false }
        return now.timeIntervalSince(s) >= after
    }

    /// The quiet notice: "Stopped watching the 305" / "None to follow at <stop> for half an hour · tap the bell again if
    /// you still need it" (as the three-hour one says it).
    static func title(line: String) -> String { "Stopped watching the \(line)" }
    static func body(stop: String) -> String { "None to follow at \(stop) for half an hour · tap the bell again if you still need it" }
}
