import CoreLocation
import SwiftUI

/// PROBE ONLY (never merged): Fastest trip zoomed out with two made-up ways in Breda, for simulator screenshots.
extension GoStore {
    func probeOpen() {
        let you = CLLocation(latitude: 51.5875, longitude: 4.7790)
        let now = Date()
        let d1 = now.addingTimeInterval(15 * 60), a1 = now.addingTimeInterval(100 * 60)
        let d2 = now.addingTimeInterval(31 * 60), a2 = now.addingTimeInterval(116 * 60)
        let r1 = Ride(tripId: "probe-5", line: "5", name: "5", isTrain: false, departure: d1, scheduledDeparture: d1, arrival: a1,
                      scheduledArrival: a1, fromStop: "Breda, St.Ignatiusstraat", fromId: "probe:ign", toStop: "Veghel, Bolkenplein",
                      platform: nil, live: false, cancelled: false, walkBefore: 3,
                      fromLat: 51.5895, fromLon: 4.7800, toLat: 51.6160, toLon: 5.5450)
        let r2 = Ride(tripId: "probe-ic", line: "IC", name: "Intercity", isTrain: true, departure: d2, scheduledDeparture: d2, arrival: a2,
                      scheduledArrival: a2, fromStop: "Breda", fromId: "probe:bd", toStop: "Veghel",
                      platform: "3", live: false, cancelled: false, walkBefore: 22,
                      fromLat: 51.5955, fromLon: 4.7797, toLat: 51.6160, toLon: 5.5450)
        let t1 = DoorTrip(rides: [r1], start: d1.addingTimeInterval(-3 * 60), end: a1)
        let t2 = DoorTrip(rides: [r2], start: d2.addingTimeInterval(-22 * 60), end: a2)
        isOpen = true; here = you; best = t1; others = [t2]; updated = now
    }
}

struct ProbeRoot: View {
    let alone: Bool
    @State private var ready = false
    var body: some View {
        Group {
            if !ready { Color.black }
            else if alone { NearbyOverview {} }
            else { GoViewNew() }
        }
        .onAppear { GoStore.shared.probeOpen(); ready = true }
    }
}
