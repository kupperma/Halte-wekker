import CoreLocation
import Foundation

/// (0.57.0, Berlin) The app's last position and its time, readable from any thread: noted by the app's location
/// updates (the ride's and Near me's), read by search for its bias (`SearchBias`). Never stored or sent anywhere.
enum HereNow {
    private static let lock = NSLock()
    private static var last: (point: GeoPoint, at: Date)?

    static func note(_ l: CLLocation) {
        let p = GeoPoint(lat: l.coordinate.latitude, lon: l.coordinate.longitude)
        lock.lock(); last = (p, l.timestamp); lock.unlock()
    }

    private static var latest: (point: GeoPoint, at: Date)? { lock.lock(); defer { lock.unlock() }; return last }

    /// You, while you are plainly in Germany (a fix at most an hour old); else nil.
    static var germanHere: CLLocationCoordinate2D? {
        guard let l = latest, SearchBias.usesHere(here: l.point, hereAge: Date().timeIntervalSince(l.at)) else { return nil }
        return CLLocationCoordinate2D(latitude: l.point.lat, longitude: l.point.lon)
    }

    /// Where search is biased to (`SearchBias.pick`): you while in Germany, else `home` as before.
    static func bias(home: CLLocationCoordinate2D) -> CLLocationCoordinate2D { germanHere ?? home }
}
