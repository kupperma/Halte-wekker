import Foundation

/// (0.54.3, Android 0.21.3 `WatchKeep`) Field logs of every install: "wait · watching on" and then "watching off · closed"
/// as the sheet went. While a trip is docked its watching goes on with the sheet closed (`GoStore.back` docks it): it
/// stops only on × in the dock, the trip cleared, the trip starting or ending, or a time-out. Closing a sheet that only
/// looked (nothing docked: the stops around you, browsing) still stops it. And the log says which: a trip that started
/// used to read "closed" too. Plain values, tested in `WatchKeepTests` (Android `WatchKeepTest`).
enum WatchKeep {
    struct State: Equatable, Sendable {
        var watching = false
        var docked = false
    }

    enum Event: String, CaseIterable, Sendable {
        case look = "looking"               // a sheet opened on ways: watched, nothing docked yet
        case dock = "docked"                // a trip docked: watched
        case close = "closed"               // the sheet or the stops around you closed
        case leftApp = "left the app"       // (power P2, 1.1) only looked at, and the app went behind the screen (`LookEnd`)
        case cross = "dock cleared"         // × in the dock
        case clear = "trip cleared"         // the docked trip let go otherwise
        case start = "the trip started"
        case end = "the trip ended"
        case timeOut = "timed out"

        var why: String { rawValue }
    }

    /// The state after `e`, and why the watching stopped (nil: it goes on, or wasn't on).
    static func step(_ s: State, _ e: Event) -> (State, String?) {
        switch e {
        case .look: return (State(watching: true, docked: s.docked), nil)
        case .dock: return (State(watching: true, docked: true), nil)
        case .close, .leftApp: return s.docked ? (s, nil) : (State(), s.watching ? e.why : nil)
        case .cross, .clear, .start, .end, .timeOut: return (State(), s.watching ? e.why : nil)
        }
    }

    /// Closing it stops the watching: only when nothing is docked.
    static func closeStops(docked: Bool) -> Bool { step(State(watching: true, docked: docked), .close).1 != nil }
}
