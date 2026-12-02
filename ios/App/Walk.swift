import MapKit
import SwiftUI

/// A stop to walk to: where it is, and (if you're catching something there) when that leaves.
struct WalkTarget: Identifiable, Hashable {
    var id: String { "\(name)|\(lat),\(lon)" }
    let name: String
    let lat: Double
    let lon: Double
    var rail = false
    var catchText: String? = nil        // "the 380 at 14:22"
    var leaves: Date? = nil             // when that one leaves, to say when to set off
    var spot: String? = nil             // (0.41) where at the stop: "Platform 4", "Stop U"
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
}
