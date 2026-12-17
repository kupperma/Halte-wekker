import Foundation

/// (0.56.2, power P3 2.4: ios-gps-L10, ios-net-L13, ios-ui-L3; Android `WidgetPace` the same numbers) How long until a
/// widget asks the network again: rare reloads while the next leave is far, and at night (a widget then may be up to 2
/// hours old; the " · not refreshed" note shows as before when a reload was due and failed). The per-minute redraws
/// that ask nothing stay as they are. Only what the widget shows: no alarm, no trip.
/// docs/power-wave2-vectors.json `widgetPace` (checked by PowerWave2Tests).
enum WidgetPace {
    static let near: TimeInterval = 12 * 60
    static let failed: TimeInterval = 10 * 60
    static let farFrom: TimeInterval = 90 * 60
    static let lead: TimeInterval = 60 * 60
    static let dayMost: TimeInterval = 60 * 60
    static let nightMost: TimeInterval = 2 * 3600
    static let nightFrom = 23 * 60
    static let nightTo = 6 * 60
    static let stopNear: TimeInterval = 12 * 60
    static let stopWithin: TimeInterval = 60 * 60

    /// Night: from 23:00 to before 06:00 (`minute`: minutes after local midnight).
    static func night(minute: Int) -> Bool { minute >= nightFrom || minute < nightTo }

    /// The minutes after local midnight of `date`.
    static func minute(of date: Date, calendar: Calendar = .current) -> Int {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 12) * 60 + (c.minute ?? 0)
    }

    /// Next leave's planner reload (s from now): 10 minutes after a failed ask; 12 minutes while the picked leave is at
    /// most 90 minutes off (or nothing is picked, by day); else an hour before it, at most an hour by day and 2 hours at
    /// night. The widget still reloads at its morning/afternoon switch and never later than this.
    static func leave(leaveIn: TimeInterval?, minute: Int, failed didFail: Bool) -> TimeInterval {
        if didFail { return failed }
        let most: TimeInterval = night(minute: minute) ? nightMost : dayMost
        guard let l = leaveIn, l.isFinite else { return night(minute: minute) ? nightMost : near }
        if l <= farFrom { return near }
        return max(near, min(l - lead, most))
    }

    /// The stop board's own refresh (`StopBoardCore.timeline`'s `refresh`): 12 minutes with a departure within the
    /// hour, else an hour by day and 2 hours at night (its earlier reloads when the board runs short stay).
    static func stop(firstIn: TimeInterval?, minute: Int) -> TimeInterval {
        if let f = firstIn, f.isFinite, f <= stopWithin { return stopNear }
        return night(minute: minute) ? nightMost : dayMost
    }
}
