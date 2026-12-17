import CoreLocation
import Foundation

/// 0.42.19: where you are, for the "Next departures" widget's Near me. The widget may use the location the app was
/// allowed (While Using or Always: the widget's Info.plist has `NSWidgetWantsLocation`); it can't ask by itself. A
/// recent fix the phone already has is enough; else one is asked, for at most 8 seconds. Nil: not allowed, or no fix.
@MainActor
final class WidgetLocator: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiting: CheckedContinuation<CLLocation?, Never>?

    /// The widget may use your location.
    nonisolated static var allowed: Bool {
        let m = CLLocationManager()
        return m.isAuthorizedForWidgetUpdates
    }

    /// Location never asked in the app yet.
    nonisolated static var notAsked: Bool { CLLocationManager().authorizationStatus == .notDetermined }

    static func fix() async -> CLLocation? {
        let l = WidgetLocator()
        return await l.run()
    }

    private static func good(_ l: CLLocation?, maxAge: TimeInterval) -> CLLocation? {
        guard let l, l.horizontalAccuracy >= 0, l.horizontalAccuracy < 1500 else { return nil }
        return -l.timestamp.timeIntervalSinceNow < maxAge ? l : nil
    }

    private func run() async -> CLLocation? {
        guard manager.isAuthorizedForWidgetUpdates else { return nil }
        // (power P3, 2.4, ios-gps-L10) up to 10 minutes old by day, 30 at night (`WidgetPace.nearFixAge`)
        if let l = Self.good(manager.location, maxAge: WidgetPace.nearFixAge(minute: WidgetPace.minute(of: Date()))) { return l }
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        let got: CLLocation? = await withCheckedContinuation { (k: CheckedContinuation<CLLocation?, Never>) in
            waiting = k
            manager.requestLocation()
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                self.finish(nil)
            }
        }
        // no new fix in time: an older one (up to half an hour) is still better than none
        return got ?? Self.good(manager.location, maxAge: 30 * 60)
    }

    private func finish(_ l: CLLocation?) {
        guard let k = waiting else { return }
        waiting = nil
        k.resume(returning: l)
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let l: CLLocation? = locations.last
        Task { @MainActor in self.finish(Self.good(l, maxAge: 10 * 60)) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }
}
