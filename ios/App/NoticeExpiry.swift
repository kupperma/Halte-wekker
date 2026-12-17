import Foundation

/// How long each kind of notification stays on your lock screen before the app takes it off (0.24.2). iOS can't expire
/// a notification by itself: the app removes the old ones whenever it's awake (a ride's GPS, a region, a background
/// refresh). Opening the app still clears them all into the bell's list, as before.
///
/// Kinds are told apart by the request identifier's start. The alarm, its backup and "still on?" are never removed
/// here (a trip clears those itself), and an unknown identifier stays.
///
/// (0.42.25) From the field report of 30 November ("notifications aren't automatically disappearing": "You're on the
/// Bus 305 — Your trip to Veghel started by itself" still on the lock screen with the ride long on): each kind of a
/// ride's notice has one identifier (`stable`), so a new one replaces the old one instead of stacking; "started by
/// itself" and "you're on it" go after 2 minutes while the Live Activity shows the ride (it carries the live info), and
/// a ride's notices go when they no longer apply (`clearedOn`): the next leg starts, the ride ends, a stop passes. The
/// alarm, its backup, "still on?", cancellations, a missed change and the platform notices are never among them.
enum NoticeExpiry {
    /// Minutes a notification with this identifier stays; nil means it stays until you clear it or open the app.
    /// `liveActivity`: the ride's Live Activity is on the lock screen (else a ride's first notice is all there is).
    static func minutes(forId id: String, liveActivity: Bool = false) -> Double? {
        if liveActivity { for (prefix, m) in withActivity where id.hasPrefix(prefix) { return m } }
        for (prefix, m) in rules where id.hasPrefix(prefix) { return m }
        return nil
    }

    /// (0.42.25) Shorter while the Live Activity shows the ride.
    private static let withActivity: [(String, Double)] = [
        ("goboard", 2),            // "You're on the 305 · your trip started by itself"
        ("autostart", 2),          // "Trip started by itself"
        ("samebus", 5),
    ]

    /// (0.42.25) One identifier per kind: the newest replaces the one before (no stack of them).
    static let goBoardId = "goboard"
    static let arrivedId = "arrived-leg"
    static let sameBusId = "samebus"

    /// (0.42.25) What happened on the ride that makes some of its notices old.
    enum Moment: Equatable, Sendable { case legStarted, rideEnded, stopPassed }

    /// The identifier prefixes of the delivered notices to take off at `m`. Never the alarm ("alarm", "alarm-again"), its
    /// backup, "still on?", "which train?", a platform change or cancellation, "Was it full?" (a question for you), a
    /// missed change ("go-…", Fastest trip's own) or the morning's notices.
    static func clearedOn(_ m: Moment) -> [String] {
        let boarding: [String] = ["goboard", "autostart", "samebus", "otherbus-"]
        switch m {
        case .stopPassed: return boarding
        case .legStarted: return boarding + ["arrived-", "ready-", "wrongbus-"]
        case .rideEnded: return boarding + ["ready-", "wrongbus-"]
        }
    }

    /// Of `delivered`, the ones to take off at `m`.
    static func due(_ delivered: [String], on m: Moment) -> [String] {
        let prefixes: [String] = clearedOn(m)
        return delivered.filter { id in !never(id) && prefixes.contains { id.hasPrefix($0) } }
    }

    /// Never taken off by the sweep or a moment.
    static func never(_ id: String) -> Bool {
        id == "alarm" || id.hasPrefix("alarm-") || id == "backup" || id == "backup-early" || id == "still-on" || id == "which-train"
    }

    /// Longest prefix first, so "goboard-" wins over "go-".
    private static let rules: [(String, Double)] = [
        ("arrive-leave", 15),      // "Leave in 10 min": old once you've left
        ("trip-ended", 10),
        ("linewatch-", 15),        // a watched line's departure or change
        ("autostart", 10),         // "your trip started by itself"
        ("platform-", 20),         // platform change or cancelled train: the train has left by then
        ("heads-up-", 10),         // the quiet wake-up when you were using your phone
        ("arrived-", 10),          // "You're at …"
        ("goboard", 10),           // "You're on the …"
        ("samebus", 10),
        ("delay-", 20),            // "… min late": the train has left by then
        ("wake-", 60),             // the school wake-up notifications (when AlarmKit isn't used)
        ("go-", 15),               // Fastest trip's "leave now" and changes (only the newest is kept anyway)
        ("checkout-", 30),         // (0.36) "Did you check out?": you have checked out by then, or it's too late
        ("nsclaim-", 2880),        // (0.36) "Your train was 34 min late — claim money back": two days to get to it
        ("works-", 900),           // (0.36) the evening before works or a disruption on your route: gone the next afternoon
        ("lasthome-", 45),         // (0.36) "Last way home in 30 min": it has left 15 min after
        ("ready-", 10),            // (0.39) the quiet "Get ready" one stop before yours: you're there by then
        ("wrongbus-", 20),         // (0.39.1) "You're on the 154 to Schijndel, not your 306": off or on by then
        ("otherbus-", 10),         // (0.39.1) "That's the 154 to Schijndel — not yours": it has left by then
        ("livemsg-", 60),          // (0.42.5) a message from someone with your live link
        ("busy-", 60),             // (0.42.25) "Was it full?": an hour to answer it
    ].sorted { $0.0.count > $1.0.count }

    /// The delivered notifications to take off now: `delivered` is (identifier, when it arrived).
    static func due(_ delivered: [(id: String, at: Date)], now: Date, liveActivity: Bool = false) -> [String] {
        delivered.compactMap { n in
            guard !never(n.id), let m = minutes(forId: n.id, liveActivity: liveActivity) else { return nil }
            return now.timeIntervalSince(n.at) >= m * 60 ? n.id : nil
        }
    }
}
