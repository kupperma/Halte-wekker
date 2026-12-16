import Foundation

/// (power P2, 1.4) A screen's own refresh loop works only while its screen can be seen. The loops of a screen left open
/// behind the lock screen or another app (the home's live times and weather, a stop's board, the stops around you, a
/// friend's live view, the bus you look at, the home map following the bus you look at, the pick list on a ride) went on
/// fetching every 10 to 60 seconds for nobody: a SwiftUI task keeps the scene phase it started with, so their own
/// "in front?" check kept saying yes. Now each such loop is keyed by `shown` and ends when it can't be seen; back on
/// screen its task starts again and looks at once. Two kinds keep going as before, on purpose:
/// - `waitingTrip`: the ride screen's look at the buses at your stop while you wait to get on (`TripManager.loadUpcoming`:
///   it feeds which one you get on, and behind the screen it can be the only one while you stand);
/// - `alarmPlan`: the home's planned trips (their "Leave in 10 min" reminder, Fastest trip opening by itself for a planned
///   trip, `HomeActions.autoGo`), the school alarms' planning and the watched trains: anything that feeds a wake-up or
///   a reminder stays as it was.
/// Plain values (tested: ScreenPaceTests).
enum ScreenPace {
    enum Loop: String, CaseIterable, Sendable {
        case display        // only draws what it fetched
        case waitingTrip    // the buses at your stop while you wait to get on
        case alarmPlan      // the planned trips, the school alarms' planning, the watched trains
    }

    /// The loop does its work now. `shown`: its screen can be seen (`shown(active:)`).
    static func runs(_ l: Loop, shown: Bool) -> Bool {
        switch l {
        case .display: return shown
        case .waitingTrip, .alarmPlan: return true
        }
    }

    /// Seen: the app's scene is active. Covered for a moment (Control Center, the notification list) counts as not seen
    /// too: back, the loop starts again and looks at once (each screen's own memo and minimum wait keep that cheap).
    static func shown(active: Bool) -> Bool { active }
}

/// (power P2, 1.4) A screen loop's `.task(id:)`: what the loop is about, and whether its screen can be seen
/// (`ScreenPace.shown`). Behind the screen the task ends; in front again it starts again and looks at once.
struct ShownKey<Value: Hashable>: Hashable {
    let value: Value
    let shown: Bool
}
