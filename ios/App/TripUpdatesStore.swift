import Foundation

/// (0.54.24) OVapi's trip updates (`TripUpdates`), fetched only when asked: while a first bus without a live time of
/// its own is close (`DueLeft.asks`), at most once a minute, gzipped (about 2 MB), never in Low Data Mode. The feed is
/// kept for that minute and read again for each ask (reading it takes milliseconds). No place of yours goes with it.
@MainActor
final class TripUpdatesStore {
    static let shared = TripUpdatesStore()

    private let session: URLSession
    private var data: Data?
    private var fetchedAt: Date = .distantPast
    private var failures = 0
    private var fetching: Task<Data?, Never>?
    private var logged: [String: String] = [:]          // trip key → the line last logged for it

    private init() {
        let c = URLSessionConfiguration.ephemeral
        c.allowsConstrainedNetworkAccess = false        // not in Low Data Mode
        c.waitsForConnectivity = false
        c.timeoutIntervalForRequest = 15
        c.timeoutIntervalForResource = 25
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        session = URLSession(configuration: c, delegate: Net.meter, delegateQueue: nil)
    }

    struct Ask: Hashable, Sendable {
        let tripId: String          // Transitous's
        let stopId: String          // Transitous's
        let scheduled: Date
        let line: String
    }

    /// The predicted departure of each ask that the feed has (by Transitous trip id).
    func departures(_ asks: [Ask]) async -> [String: Date] {
        let keyed: [(Ask, String, String)] = asks.compactMap { a in
            guard let t = RealPositions.key(a.tripId), let s = TripUpdates.stopKey(a.stopId) else { return nil }
            return (a, t, s)
        }
        guard !keyed.isEmpty, let d = await feed() else { return [:] }
        let want = Set(keyed.map(\.1))
        let parsed: TripUpdates.Feed = await Task.detached(priority: .utility) { TripUpdates.parse(d, want: want) }.value
        var out: [String: Date] = [:]
        for (a, t, s) in keyed {
            let sched: Double = a.scheduled.timeIntervalSince1970
            let dep: Double? = TripUpdates.departure(parsed.trips[t], stopKey: s, scheduled: sched)
            if let dep { out[a.tripId] = Date(timeIntervalSince1970: dep) }
            let line: String = TripUpdates.logLine(line: a.line, tripKey: t, delay: dep.map { $0 - sched })
            if logged[t] != line {
                logged[t] = line
                FieldLog.shared.add(.ride, line)
            }
        }
        return out
    }

    /// (0.54.25) The predicted arrival of each ask at its stop (by Transitous trip id): the ride you're on, at your stop.
    func arrivals(_ asks: [Ask]) async -> [String: Date] {
        let keyed: [(Ask, String, String)] = asks.compactMap { a in
            guard let t = RealPositions.key(a.tripId), let s = TripUpdates.stopKey(a.stopId) else { return nil }
            return (a, t, s)
        }
        guard !keyed.isEmpty, let d = await feed() else { return [:] }
        let want = Set(keyed.map(\.1))
        let parsed: TripUpdates.Feed = await Task.detached(priority: .utility) { TripUpdates.parse(d, want: want) }.value
        var out: [String: Date] = [:]
        for (a, t, s) in keyed {
            let sched: Double = a.scheduled.timeIntervalSince1970
            let arr: Double? = TripUpdates.arrival(parsed.trips[t], stopKey: s, scheduled: sched)
            if let arr { out[a.tripId] = Date(timeIntervalSince1970: arr) }
            let line: String = TripUpdates.logLine(line: a.line, tripKey: t, delay: arr.map { $0 - sched })
            if logged[t] != line {
                logged[t] = line
                FieldLog.shared.add(.ride, line)
            }
        }
        return out
    }

    /// The feed, fetched again once it's `TripUpdates.every` old (after failures: 1, 2, 4… minutes, at most 10).
    private func feed() async -> Data? {
        let wait: TimeInterval = failures == 0 ? TripUpdates.every : min(600, TripUpdates.every * pow(2, Double(failures - 1)))
        if Date().timeIntervalSince(fetchedAt) < wait { return data }
        if let f = fetching { return await f.value }
        let s = session
        let task = Task<Data?, Never> {
            var req = URLRequest(url: TripUpdates.feedURL)
            req.setValue(Transit.userAgent, forHTTPHeaderField: "User-Agent")
            guard let res = try? await s.data(for: req) else { return nil }
            let (d, r) = res
            BatteryLog.shared.request(.ovapi, body: d.count)
            guard (r as? HTTPURLResponse)?.statusCode == 200, !d.isEmpty, d.count < 32 << 20 else { return nil }
            return d
        }
        fetching = task
        let got: Data? = await task.value
        fetching = nil
        fetchedAt = Date()
        if let got { data = got; failures = 0 } else { failures += 1; data = nil }
        return got
    }
}

extension Ride {
    /// (0.54.24) The same ride with a live departure from OVapi's trip updates, its arrival as late (live from then on).
    func fed(_ dep: Date) -> Ride {
        let late: TimeInterval = dep.timeIntervalSince(scheduledDeparture)
        var r = Ride(tripId: tripId, line: line, name: name, isTrain: isTrain, departure: dep, scheduledDeparture: scheduledDeparture,
                     arrival: scheduledArrival.addingTimeInterval(late), scheduledArrival: scheduledArrival, fromStop: fromStop, fromId: fromId,
                     toStop: toStop, platform: platform, live: true, cancelled: cancelled, walkBefore: walkBefore, num: num,
                     headsign: headsign, plannedPlatform: plannedPlatform, fromLat: fromLat, fromLon: fromLon, toLat: toLat, toLon: toLon,
                     agency: agency)
        r.walkMetres = walkMetres
        return r
    }
}

extension DoorTrip {
    /// (0.54.24) The same trip, its first ride at its live departure (`Ride.fed`): you leave as much later (or earlier).
    func fedFirst(_ dep: Date) -> DoorTrip {
        let f: Ride = first.fed(dep)
        let shift: TimeInterval = dep.timeIntervalSince(first.departure)
        return DoorTrip(rides: [f] + rides.dropFirst(), start: start.addingTimeInterval(shift), end: end)
    }
}
