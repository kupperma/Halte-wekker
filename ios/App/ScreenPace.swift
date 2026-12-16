import Foundation

/// (power P2, 1.4) A screen's own refresh loop works only while its screen can be seen. The loops of a screen left open
/// behind the lock screen or another app (the home's live times, plans and weather, a stop's board, the stops around
/// you, a friend's live view, the bus you look at, Fastest trip's map, the pick list on a ride, the home map following
/// the bus you wait for) went on fetching every 10 to 60 seconds for nobody. Back on screen, each one looks at once
/// (its task starts again). Two kinds keep going as before, on purpose:
/// - `waitingTrip`: the ride screen's look at the buses at your stop while you wait to get on (`TripManager.loadUpcoming`:
///   it feeds which one you get on, and behind the screen it can be the only one while you stand);
/// - `alarmPlan`: the home's school-alarm planning and watched trains (anything that feeds a wake-up stays as it was).
/// Fastest trip opening by itself for a planned trip (`HomeActions.autoGo`) still runs behind the screen on what was
/// planned last (no new plan is asked there), and on coming back as before. Plain values (tested: ScreenPaceTests).
enum ScreenPace {
    enum Loop: String, CaseIterable, Sendable {
        case display        // only draws what it fetched
        case waitingTrip    // the buses at your stop while you wait to get on
        case alarmPlan      // the school alarms' planning, the watched trains
    }

    /// The loop does its work now. `shown`: its screen can be seen (the app not in the background).
    static func runs(_ l: Loop, shown: Bool) -> Bool {
        switch l {
        case .display: return shown
        case .waitingTrip, .alarmPlan: return true
        }
    }

    /// Seen: the app is in front, or only covered for a moment (Control Center, the notification list, a call's banner):
    /// not in the background (the lock screen, another app).
    static func shown(background: Bool) -> Bool { !background }
}
