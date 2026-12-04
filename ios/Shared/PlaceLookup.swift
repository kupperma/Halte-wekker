import CoreLocation
import Foundation
import MapKit

/// 0.42.19: named places and addresses from Apple Maps (MKLocalSearch), next to Transitous's own search: a school,
/// a shop or a street that Transitous doesn't know by that name ("BUas", "Jumbo Veghel"). For the widgets' settings
/// and the app's search fields; merged with the stops by `WidgetSourceCore.mergeHits`.
enum PlaceLookup {
    /// Up to `limit` places and addresses for what's typed, near `near` (else across the Netherlands and Belgium).
    static func places(_ text: String, near: CLLocationCoordinate2D?, limit: Int = 5) async -> [WidgetSourceCore.Hit] {
        let q: String = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2 else { return [] }
        let r = MKLocalSearch.Request()
        r.naturalLanguageQuery = q
        r.resultTypes = [.pointOfInterest, .address]
        let centre: CLLocationCoordinate2D = near ?? CLLocationCoordinate2D(latitude: 51.9, longitude: 5.0)
        let span: CLLocationDistance = near == nil ? 350_000 : 60_000
        r.region = MKCoordinateRegion(center: centre, latitudinalMeters: span, longitudinalMeters: span)
        guard let answer = try? await MKLocalSearch(request: r).start() else { return [] }
        var out: [WidgetSourceCore.Hit] = []
        for item in answer.mapItems where out.count < limit {
            if let h = hit(item) { out.append(h) }
        }
        return out
    }

    /// (0.54.3) The same places as candidates for `PlaceSearchCore`, each with its town and street (up to 8).
    static func candidates(_ text: String, near: CLLocationCoordinate2D?, limit: Int = 8) async -> [PlaceSearchCore.Candidate] {
        let q: String = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2 else { return [] }
        let r = MKLocalSearch.Request()
        r.naturalLanguageQuery = q
        r.resultTypes = [.pointOfInterest, .address]
        let centre: CLLocationCoordinate2D = near ?? CLLocationCoordinate2D(latitude: 51.9, longitude: 5.0)
        let span: CLLocationDistance = near == nil ? 350_000 : 60_000
        r.region = MKCoordinateRegion(center: centre, latitudinalMeters: span, longitudinalMeters: span)
        guard let answer = try? await MKLocalSearch(request: r).start() else { return [] }
        var out: [PlaceSearchCore.Candidate] = []
        for item in answer.mapItems where out.count < limit {
            guard let h = hit(item) else { continue }
            let p: MKPlacemark = item.placemark
            let area: String = p.subAdministrativeArea ?? ""
            out.append(PlaceSearchCore.Candidate(id: h.id, name: h.name, town: h.town, area: area, street: p.thoroughfare ?? "",
                                                 lat: h.lat, lon: h.lon, kind: h.kind == .address ? "address" : "place"))
        }
        return out
    }

    private static func hit(_ item: MKMapItem) -> WidgetSourceCore.Hit? {
        let p: MKPlacemark = item.placemark
        let country: String = p.isoCountryCode ?? "NL"
        guard ["NL", "BE", "DE", "LU", "FR"].contains(country) else { return nil }
        let c: CLLocationCoordinate2D = p.coordinate
        guard CLLocationCoordinate2DIsValid(c) else { return nil }
        let address: Bool = item.pointOfInterestCategory == nil
        let name: String = item.name ?? p.thoroughfare ?? ""
        guard !name.isEmpty else { return nil }
        return WidgetSourceCore.Hit(id: WidgetSourceCore.geoId(address: address, lat: c.latitude, lon: c.longitude), name: name,
                                    town: p.locality ?? "", lat: c.latitude, lon: c.longitude, kind: address ? .address : .place)
    }
}
