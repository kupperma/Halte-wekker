import CoreLocation
import SwiftUI

/// PROBE ONLY (never merged): the nearby screen in Veghel centre with made-up ways (no network), for simulator shots.
enum ProbeData {
    static let you = CLLocation(latitude: 51.6168, longitude: 5.5440)
    static var school: Bool { ProcessInfo.processInfo.arguments.contains("-probeSchool") }

    static func ride(_ id: String, _ line: String, train: Bool = false, dep: Double, arr: Double, from: String, fromId: String,
                     to: String, walk: Int, at: (Double, Double), toAt: (Double, Double), now: Date) -> Ride {
        let d = now.addingTimeInterval(dep * 60), a = now.addingTimeInterval(arr * 60)
        return Ride(tripId: id, line: line, name: train ? "Intercity" : line, isTrain: train, departure: d, scheduledDeparture: d,
                    arrival: a, scheduledArrival: a, fromStop: from, fromId: fromId, toStop: to, platform: train ? "3" : nil,
                    live: true, cancelled: false, walkBefore: walk, fromLat: at.0, fromLon: at.1, toLat: toAt.0, toLon: toAt.1)
    }

    static let bolken = (51.6150, 5.5402)
    static let oprit = (51.6075, 5.5300)
    static let veghel = (51.6160, 5.5450)

    @MainActor static func load(_ s: NearbyStore) {
        let now = Date()
        let gB = Nearby.Group(id: "bolkenplein", name: "Veghel, Bolkenplein", ids: ["probe:bk"], lat: bolken.0, lon: bolken.1, rail: false, metres: 330)
        let gO = Nearby.Group(id: "oprit", name: "Veghel, Oprit N265", ids: ["probe:op"], lat: oprit.0, lon: oprit.1, rail: false, metres: 1300)
        let greys: [Nearby.Group] = [
            Nearby.Group(id: "markt", name: "Veghel, Markt", ids: ["probe:mk"], lat: 51.6185, lon: 5.5470, rail: false, metres: 300),
            Nearby.Group(id: "rembrandt", name: "Veghel, Rembrandtlaan", ids: ["probe:rb"], lat: 51.6125, lon: 5.5370, rail: false, metres: 700),
            Nearby.Group(id: "busstation", name: "Veghel, Busstation", ids: ["probe:bs"], lat: 51.6200, lon: 5.5380, rail: false, metres: 600)]
        var b: [DoorTrip] = [], o: [DoorTrip] = []
        if !school {
            let r1 = ride("p158", "158", dep: 4, arr: 7, from: "Veghel, Bolkenplein", fromId: "probe:bk", to: "Veghel, Centrum", walk: 3, at: bolken, toAt: veghel, now: now)
            let r2 = ride("p157", "157", dep: 21, arr: 24, from: "Veghel, Bolkenplein", fromId: "probe:bk", to: "Veghel, Centrum", walk: 3, at: bolken, toAt: veghel, now: now)
            b = [DoorTrip(rides: [r1], start: r1.departure.addingTimeInterval(-180), end: r1.arrival),
                 DoorTrip(rides: [r2], start: r2.departure.addingTimeInterval(-180), end: r2.arrival)]
            // the 305 as planned from the stop (the map's 24 min walk), the 306 from your spot (the planner's 17)
            let r3 = ride("p305", "305", dep: 88, arr: 91, from: "Veghel, Oprit N265", fromId: "probe:op", to: "Veghel, Centrum", walk: 24, at: oprit, toAt: veghel, now: now)
            let r4 = ride("p306", "306", dep: 93, arr: 96, from: "Veghel, Oprit N265", fromId: "probe:op", to: "Veghel, Centrum", walk: 17, at: oprit, toAt: veghel, now: now)
            o = [DoorTrip(rides: [r3], start: r3.departure.addingTimeInterval(-24 * 60), end: r3.arrival.addingTimeInterval(120)),
                 DoorTrip(rides: [r4], start: r4.departure.addingTimeInterval(-17 * 60), end: r4.arrival.addingTimeInterval(120))]
        } else {
            let den = (51.6905, 5.2935), breda = (51.5955, 4.7797), buas = (51.5860, 4.7930)
            func way(_ k: String, dep: Double) -> DoorTrip {
                let a = ride("pb\(k)", "158", dep: dep, arr: dep + 28, from: "Veghel, Bolkenplein", fromId: "probe:bk", to: "'s-Hertogenbosch", walk: 3, at: bolken, toAt: den, now: now)
                let c = ride("pi\(k)", "IC", train: true, dep: dep + 35, arr: dep + 66, from: "'s-Hertogenbosch", fromId: "probe:ht", to: "Breda", walk: 3, at: den, toAt: breda, now: now)
                let d = ride("pd\(k)", "1", dep: dep + 74, arr: dep + 82, from: "Breda", fromId: "probe:bd", to: "Breda, Mgr. Hopmansstraat", walk: 2, at: breda, toAt: buas, now: now)
                return DoorTrip(rides: [a, c, d], start: a.departure.addingTimeInterval(-180), end: d.arrival.addingTimeInterval(240))
            }
            b = [way("1", dep: 4), way("2", dep: 34)]
            let e = ride("po", "306", dep: 20, arr: 42, from: "Veghel, Oprit N265", fromId: "probe:op", to: "Uden", walk: 17, at: oprit, toAt: (51.66, 5.62), now: now)
            let f = ride("pu", "305", dep: 50, arr: 88, from: "Uden", fromId: "probe:ud", to: "'s-Hertogenbosch", walk: 0, at: (51.66, 5.62), toAt: den, now: now)
            let g = ride("pi3", "IC", train: true, dep: 95, arr: 126, from: "'s-Hertogenbosch", fromId: "probe:ht", to: "Breda", walk: 3, at: den, toAt: breda, now: now)
            o = [DoorTrip(rides: [e, f, g], start: e.departure.addingTimeInterval(-17 * 60), end: g.arrival.addingTimeInterval(900))]
        }
        s.probeLoad(here: you, dest: school ? .school : .home, ways: [(gB, b, 3), (gO, o, 17)] + greys.map { ($0, [], nil) })
    }
}

extension GoStore {
    func probeOpen() {
        isOpen = true; here = ProbeData.you; updated = Date()
        dest = ProbeData.school ? .school : .home
    }
}

struct ProbeRoot: View {
    @State private var ready = false
    var body: some View {
        Group {
            if !ready { Color.black } else { NearbyOverview {} }
        }
        .onAppear { NearbyStore.probeSeed = { ProbeData.load($0) }; GoStore.shared.probeOpen(); ready = true }
    }
}
