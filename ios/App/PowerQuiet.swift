import Foundation
import UIKit

/// (0.56.2, power P3, 2.7, ios-net-L14; DECISIONS D1) Low Power Mode's quiet for the extras now (`QuietExtras.quiet`):
/// Low Power Mode on, and no trip docked or watched before it (`GoStore`), no look after leaving a place, no trip
/// running or just ended. Not known (no trip engine yet): not quiet. Only the extras on `QuietExtras.What` read it;
/// nothing that feeds the dock, boarding, the ride, the alarm or the Live Activity does.
@MainActor
enum PowerQuiet {
    static var now: Bool {
        let go = GoStore.shared
        guard let t = go.trip else { return false }
        return QuietExtras.quiet(saver: ProcessInfo.processInfo.isLowPowerModeEnabled, docked: go.watching || go.hasDockedTrip,
                                 starting: t.lookingAfterLeaving, riding: t.phase != .idle)
    }
}

/// (0.56.2, power P3, 2.9; DECISIONS D2) The screen as the app can tell it, for the extras on the ride's clock
/// (`RideClock`): off only while the app is behind the screen and the phone is locked (its protected data shut, which
/// needs a passcode); anything else, or not known: on. The Live Activity does not use it: the lock screen is where it
/// shows.
@MainActor
enum ScreenState {
    static var on: Bool {
        let app = UIApplication.shared
        return app.applicationState == .active || app.isProtectedDataAvailable
    }
}
