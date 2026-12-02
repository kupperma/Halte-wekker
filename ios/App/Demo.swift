import MapKit
import SwiftUI

/// The demo: pretend buses for the Fastest trip screen, so you can try everything at home.
enum Demo {
    struct Bus {
        let line: String
        let stopName: String
        let stop: CLLocationCoordinate2D
        let departure: Date
        let planned: Date
    }
    /// The pretend buses, by trip id ("demo-306").
    static var buses: [String: Bus] = [:]
    private static var roads: [String: [CLLocationCoordinate2D]] = [:]

    static func isDemo(_ tripId: String) -> Bool { tripId.hasPrefix("demo-") }

    /// A pretend bus on real roads: it comes from about 1.4 km away to your stop, and on a bit past it.
    static func liveTrip(_ id: String) async -> LiveTrip? {
        guard let b = buses[id] else { return nil }
        let k = cos(b.stop.latitude * .pi / 180)
        let start = CLLocationCoordinate2D(latitude: b.stop.latitude - 900 / 110_540, longitude: b.stop.longitude - 1100 / (111_320 * k))
        let past = CLLocationCoordinate2D(latitude: b.stop.latitude + 500 / 110_540, longitude: b.stop.longitude + 700 / (111_320 * k))
        let key = "\(id)|\(b.stop.latitude),\(b.stop.longitude)"
        var path = roads[key] ?? []
        if path.isEmpty {
            let a = await road(start, b.stop), c = await road(b.stop, past)
            path = (a.isEmpty ? [start, b.stop] : a) + (c.isEmpty ? [past] : Array(c.dropFirst()))
            roads[key] = path
        }
        let stops = [
            LiveTrip.Stop(name: "Earlier stop", coordinate: start, arrival: b.departure.addingTimeInterval(-200), departure: b.departure.addingTimeInterval(-200), scheduled: nil),
            LiveTrip.Stop(name: b.stopName, coordinate: b.stop, arrival: b.departure.addingTimeInterval(-5), departure: b.departure, scheduled: b.planned),
            LiveTrip.Stop(name: "Next stop", coordinate: past, arrival: b.departure.addingTimeInterval(90), departure: b.departure.addingTimeInterval(90), scheduled: nil),
        ]
        return LiveTrip(line: b.line, headsign: RoleWords.current.demoNames.busHeadsign, live: true, stops: stops, path: path)
    }

    /// The road a car would take between two points (for the pretend bus).
    private static func road(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) async -> [CLLocationCoordinate2D] {
        let req = MKDirections.Request()
        req.source = MKMapItem(placemark: MKPlacemark(coordinate: a))
        req.destination = MKMapItem(placemark: MKPlacemark(coordinate: b))
        req.transportType = .automobile
        guard let p = try? await MKDirections(request: req).calculate().routes.first?.polyline else { return [] }
        var cs = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: p.pointCount)
        p.getCoordinates(&cs, range: NSRange(location: 0, length: p.pointCount))
        return cs
    }
}
