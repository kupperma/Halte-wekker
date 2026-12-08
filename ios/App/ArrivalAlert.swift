import Foundation

/// (0.54.21) How loud the wake-up before your stop is, by whether you're clearly awake, in one pure place against
/// docs/arrival-alert-vectors.json (Android checks the same vectors).
///
/// Why (8 December, bus 305 to Eindhoven): the wake-up rang as a full alarm while the phone was on and in use. Before,
/// "in use" was one chime that went on to the full alarm after 30 s unless stopped.
///
/// - App in front: no alarm sound. A strong haptic and a card in the app, "Get off at … · next stop", with Got it.
/// - Unlocked, the app behind: a time-sensitive notification with its normal sound and haptic, not the alarm on repeat.
/// - Locked or the screen off: the full alarm, exactly as before. Never weaker when you might be asleep.
/// - A gentle one not acknowledged within `escalateAfter`, or not by the final distance (when it began further out),
///   or the phone locked meanwhile: the full alarm as usual. It stays impossible to sleep past your stop.
/// - Once acknowledged (Got it, Stop alarm, the notification opened), nothing rings again for that stop.
/// - "Just a notification when I'm on my phone" off, or the pretend ride: always the full alarm.
enum ArrivalAlert {
    enum Screen: String, Sendable, CaseIterable {
        case foreground     // the app in front (the screen is on)
        case unlocked       // unlocked, the app behind
        case locked         // locked, or the screen off
    }

    enum Level: Int, Sendable, Comparable, CaseIterable {
        case none = 0       // nothing (acknowledged)
        case inApp = 1      // haptic and the card in the app
        case notify = 2     // a time-sensitive notification, its normal sound
        case full = 3       // the alarm as always

        static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }

        var name: String {
            switch self {
            case .none: return "none"
            case .inApp: return "in app"
            case .notify: return "notification"
            case .full: return "full alarm"
            }
        }

        var gentle: Bool { self == .inApp || self == .notify }
    }

    /// s: a gentle one not acknowledged this long rings as the full alarm.
    static let escalateAfter: Double = 60
    /// m: a gentle one that began further out than this, not acknowledged by here: the full alarm.
    static let finalMetres: Double = 450

    struct Input: Equatable, Sendable {
        var screen: Screen
        var gentleWhenAwake: Bool       // Settings "Just a notification when I'm on my phone" (and not the pretend ride)
        var acked: Bool                 // acknowledged for this stop
        var current: Level = .none      // what it is now (none: nothing yet)
        var since: Double? = nil        // s since the first gentle one
        var metres: Double? = nil       // to your stop now
        var startedMetres: Double? = nil // to your stop as the first one began
    }

    /// The level it should be at now. Only ever up while not acknowledged.
    static func decide(_ i: Input) -> Level {
        if i.acked { return .none }
        if i.current == .full || !i.gentleWhenAwake || i.screen == .locked { return .full }
        if i.current.gentle {
            if let s = i.since, s >= escalateAfter { return .full }
            if let m = i.metres, m <= finalMetres, (i.startedMetres ?? .infinity) > finalMetres { return .full }
        }
        let want: Level = i.screen == .foreground ? .inApp : .notify
        return max(i.current, want)
    }

    /// Why it's at `level` now, for the field log: "alert · notification (unlocked)", "alert · full alarm: not
    /// acknowledged in 60 s".
    static func why(_ i: Input, level: Level) -> String {
        if level == .none { return "alert · acknowledged: nothing rings again for this stop" }
        if level == .full, i.current.gentle {
            if i.screen == .locked { return "alert · full alarm: locked before it was acknowledged" }
            if let s = i.since, s >= escalateAfter { return "alert · full alarm: not acknowledged in \(Int(escalateAfter)) s" }
            return "alert · full alarm: not acknowledged by \(Int(finalMetres)) m"
        }
        if level == .full, i.current != .full, !i.gentleWhenAwake { return "alert · full alarm (always: setting off)" }
        return "alert · \(level.name) (\(i.screen.rawValue))"
    }

    /// The stop a wake-up was acknowledged for, as a key (about 100 m): a re-plan or a new answer of its stops starts
    /// the leg's wake-up again, but never for a stop you acknowledged.
    static func stopKey(lat: Double, lon: Double) -> String {
        String(format: "%.3f,%.3f", lat, lon)
    }

    /// The card's words: "Get off at Eindhoven CS · next stop".
    static func cardTitle(stop: String) -> String { "Get off at \(stop) · next stop" }
    static let gotIt = "Got it"
}
