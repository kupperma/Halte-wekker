import Foundation

/// PROBE ONLY (never merged): made-up ways from Veghel to BUas for the plan-time shots, relative to now.
enum ProbePlantime {
    static func ride(_ id: String, _ line: String, train: Bool, _ dep: Date, _ arr: Date, _ from: String, _ to: String,
                     _ a: (Double, Double), _ b: (Double, Double), walk: Int = 0) -> Ride {
        Ride(tripId: id, line: line, name: train ? "Intercity" : line, isTrain: train, departure: dep, scheduledDeparture: dep,
             arrival: arr, scheduledArrival: arr, fromStop: from, fromId: "probe:\(from)", toStop: to, platform: train ? "3" : nil,
             live: true, cancelled: false, walkBefore: walk, fromLat: a.0, fromLon: a.1, toLat: b.0, toLon: b.1)
    }
    static let veghel = (51.6160, 5.5440), bosch = (51.6900, 5.2930), ehv = (51.4430, 5.4810), breda = (51.5950, 4.7800), nassau = (51.5860, 4.7930)

    static func way(_ k: Int, now: Date, base: Double, via: String) -> DoorTrip {
        let m: (Double) -> Date = { now.addingTimeInterval(($0 + base) * 60) }
        let bus: String = via == "bosch" ? "306" : "305"
        let hub: (Double, Double) = via == "bosch" ? bosch : ehv
        let hubName: String = via == "bosch" ? "’s-Hertogenbosch" : "Eindhoven Centraal"
        let rides: [Ride] = [
            ride("p\(k)a", bus, train: false, m(0), m(25), "Veghel, Busstation", hubName, veghel, hub, walk: 4),
            ride("p\(k)b", "IC", train: true, m(via == "bosch" ? 29 : 27), m(via == "bosch" ? 62 : 66), hubName, "Breda", hub, breda),
            ride("p\(k)c", "1", train: false, m(via == "bosch" ? 70 : 74), m(85), "Breda, Centraal Station", "Breda, Nassausingel", breda, nassau),
        ]
        return DoorTrip(rides: rides, start: m(-4), end: m(89))
    }

    /// The fastest (306 via Den Bosch), the 305 via Eindhoven, one more, then the 305's later departures (Other times).
    static func ways(now: Date) -> [DoorTrip] {
        [way(0, now: now, base: 23, via: "bosch"), way(1, now: now, base: 34, via: "ehv"), way(2, now: now, base: 53, via: "bosch"),
         way(3, now: now, base: 49, via: "ehv"), way(4, now: now, base: 64, via: "ehv"), way(5, now: now, base: 79, via: "ehv")]
    }

    /// A train's time trip: the bus to the station, the train, the bus.
    static func train(now: Date) -> DoorTrip { way(9, now: now, base: 41, via: "bosch") }
}

