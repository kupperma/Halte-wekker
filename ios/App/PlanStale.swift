import CoreLocation
import Foundation

/// (0.54.2) Plan's last good answer for each from and to (a few, on the phone), so a planner that doesn't answer leaves
/// the trips you saw a minute ago on screen, marked with their age (`TripLoad.staleUsable`), instead of a bare chart.
enum PlanStale {
    struct Saved: Codable {
        let trips: [DoorTrip]
        let at: Double
        let lat: Double?
        let lon: Double?
        var stale: TripLoad.Stale {
            TripLoad.Stale(savedAt: at, fromLat: lat, fromLon: lon, departures: trips.map { $0.first.departure.timeIntervalSince1970 })
        }
    }

    private static let defaultsKey = "plan.lastGood"
    private static let most = 4
    private static let lock = NSLock()

    private static func all() -> [String: Saved] {
        guard let d = UserDefaults.standard.data(forKey: defaultsKey),
              let m = try? JSONDecoder().decode([String: Saved].self, from: d) else { return [:] }
        return m
    }

    static func get(_ key: String) -> Saved? {
        lock.lock(); defer { lock.unlock() }
        return all()[key]
    }

    static func put(_ key: String, trips: [DoorTrip], from: CLLocationCoordinate2D?) {
        guard !trips.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        var m: [String: Saved] = all()
        m[key] = Saved(trips: trips, at: Date().timeIntervalSince1970, lat: from?.latitude, lon: from?.longitude)
        let now: Double = Date().timeIntervalSince1970
        m = m.filter { now - $0.value.at <= TripLoad.staleMaxAge }
        while m.count > most, let oldest = m.min(by: { $0.value.at < $1.value.at })?.key { m[oldest] = nil }
        if let d = try? JSONEncoder().encode(m) { UserDefaults.standard.set(d, forKey: defaultsKey) }
    }
}
