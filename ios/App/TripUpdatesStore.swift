import Foundation
import UIKit

/// (0.54.24) OVapi's trip updates (`TripUpdates`), fetched only when asked: while a first bus without a live time of
/// its own is close (`DueLeft.asks`), at most once a minute, gzipped (about 2 MB), never in Low Data Mode. The feed is
/// kept for that minute and read again for each ask (reading it takes milliseconds). No place of yours goes with it.
@MainActor
final class TripUpdatesStore {
    static let shared = TripUpdatesStore()

    private let session: URLSession
    /// (travel S5, live-3) The last good feed with when it came in: a failed fetch keeps it (`TripUpdatesKeep`).
    private var kept = TripUpdatesKeep.Kept()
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

    /// One predicted time and when the feed it is from came in (its own age, for the core's rules: `TC.Time`).
    struct Fed: Equatable, Sendable {
        let at: Date
        let asOf: Date
    }

    /// The predicted departure of each ask that the feed has (by Transitous trip id), with the feed's own time. (travel
    /// S5, live-3) After a failed fetch it is the last good feed's, with that feed's `asOf` (`TripUpdatesKeep`).
    /// (power P2, 1.3) `departIn`: the soonest asked bus's best known time less now (nil: not known). These asks (the
    /// dock and the watch) fetch the feed at `TripUpdatesPace`: every minute with the app in front and the bus at most 5
    /// minutes off, else every 3 minutes; in between they read the feed kept (live for 5 minutes, `RideEta.ovFresh`).
    /// (review) `fedIn`: the soonest kept OVapi time less now (nil: none): every minute again, whatever the screen, while
    /// it is 2 minutes or less away or past (`FedRecheck`), so a kept time never turns a bus "left" before it is asked again.
    func departures(_ asks: [Ask], departIn: Double? = nil, fedIn: Double? = nil) async -> [String: Fed] {
        let keyed: [(Ask, String, String)] = asks.compactMap { a in
            guard let t = RealPositions.key(a.tripId), let s = TripUpdates.stopKey(a.stopId) else { return nil }
            return (a, t, s)
        }
        guard !keyed.isEmpty else { return [:] }
        let onScreen: Bool = UIApplication.shared.applicationState == .active
        await fetchIfDue(pace: FedRecheck.pace(TripUpdatesPace.every(onScreen: onScreen, departIn: departIn), fedIn: fedIn))
        guard let d = TripUpdatesKeep.usable(kept, now: Date()), let asOf = kept.asOf else { return [:] }
        let want = Set(keyed.map(\.1))
        let parsed: TripUpdates.Feed = await Task.detached(priority: .utility) { TripUpdates.parse(d, want: want) }.value
        var out: [String: Fed] = [:]
        for (a, t, s) in keyed {
            let sched: Double = a.scheduled.timeIntervalSince1970
            // (travel S8b, live-2) the delay of the nearest earlier stop when yours has no update of its own
            // (`TripUpdates.predicted`); the log says so
            let p: TC.Feed.Propagated? = TripUpdates.predicted(parsed.trips[t], stopKey: s, scheduled: sched)
            let dep: Double? = p?.at
            if let dep { out[a.tripId] = Fed(at: Date(timeIntervalSince1970: dep), asOf: asOf) }
            let earlier: String = p?.how == "earlier" ? " (an earlier stop's)" : ""
            let line: String = TripUpdates.logLine(line: a.line, tripKey: t, delay: dep.map { $0 - sched }) + earlier
            if logged[t] != line {
                logged[t] = line
                FieldLog.shared.add(.ride, line)
            }
        }
        return out
    }

    /// (0.54.25) The predicted arrival of each ask at its stop (by Transitous trip id): the ride you're on, at your stop.
    /// (travel S5) Only from a feed whose last fetch gave it (never the one kept after a failure): the ride's time is an
    /// alarm input (SPEC 2.1), stamped when it comes, so it reads exactly what it read before.
    func arrivals(_ asks: [Ask]) async -> [String: Date] {
        let keyed: [(Ask, String, String)] = asks.compactMap { a in
            guard let t = RealPositions.key(a.tripId), let s = TripUpdates.stopKey(a.stopId) else { return nil }
            return (a, t, s)
        }
        guard !keyed.isEmpty else { return [:] }
        await fetchIfDue()
        guard kept.fresh, let d = kept.data else { return [:] }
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

    /// (travel S8b, INV-35) The predicted arrival of each ask at its stop for the travel core (by Transitous trip id): the
    /// same value as `arrivals` (`TripUpdates.arrival`, the stop's own update), with the feed's own time (`asOf`: when
    /// the feed came in, kept through a failed fetch; the core ages it, never the time of the ask). The alarm keeps
    /// reading `arrivals` (rule A0). Reads the feed `arrivals` just fetched: never a fetch of its own.
    func fedArrivals(_ asks: [Ask]) async -> [String: Fed] {
        let keyed: [(Ask, String, String)] = asks.compactMap { a in
            guard let t = RealPositions.key(a.tripId), let s = TripUpdates.stopKey(a.stopId) else { return nil }
            return (a, t, s)
        }
        guard !keyed.isEmpty, let d = TripUpdatesKeep.usable(kept, now: Date()), let asOf = kept.asOf else { return [:] }
        let want = Set(keyed.map(\.1))
        let parsed: TripUpdates.Feed = await Task.detached(priority: .utility) { TripUpdates.parse(d, want: want) }.value
        var out: [String: Fed] = [:]
        for (a, t, s) in keyed {
            let sched: Double = a.scheduled.timeIntervalSince1970
            if let arr = TripUpdates.arrival(parsed.trips[t], stopKey: s, scheduled: sched) {
                out[a.tripId] = Fed(at: Date(timeIntervalSince1970: arr), asOf: asOf)
            }
        }
        return out
    }

    /// The feed, fetched again once it's `TripUpdates.every` old (after failures: 1, 2, 4… minutes, at most 10). (travel
    /// S5, live-3) A failed fetch keeps the last good feed with its own `asOf` (`TripUpdatesKeep.keep`); it used to drop it.
    /// (power P2, 1.3) `pace`: the dock's and the watch's own wait (`TripUpdatesPace`), never shorter than the above. The
    /// ride's arrival ask (`arrivals`, an alarm input) passes none: exactly as before. (review) After a failed fetch the
    /// pace waits no longer than the kept good feed stays live (`TripRetry`).
    private func fetchIfDue(pace: TimeInterval = 0) async {
        let backoff: TimeInterval = failures == 0 ? TripUpdates.every : min(600, TripUpdates.every * pow(2, Double(failures - 1)))
        let keptAge: TimeInterval? = kept.asOf.map { fetchedAt.timeIntervalSince($0) }
        let wait: TimeInterval = TripRetry.wait(backoff: backoff, pace: pace, failed: failures > 0, keptAge: keptAge)
        if Date().timeIntervalSince(fetchedAt) < wait { return }
        if let f = fetching {
            let got: Data? = await f.value
            if fetching == f { stored(got) }    // the caller that started it may not be back yet: stored once
            return
        }
        let s = session
        let task = Task<Data?, Never> {
            var req = URLRequest(url: TripUpdates.feedURL)
            req.setValue(Transit.userAgent, forHTTPHeaderField: "User-Agent")
            guard let res = try? await s.data(for: req) else { return nil }
            let (d, r) = res
            BatteryLog.shared.request(.tripUpdates, body: d.count)     // (0.56.0, power P1: the 2 MB file on its own row)
            guard (r as? HTTPURLResponse)?.statusCode == 200, !d.isEmpty, d.count < 32 << 20 else { return nil }
            return d
        }
        fetching = task
        let got: Data? = await task.value
        if fetching == task { stored(got) }     // once, by the first caller back
    }

    /// A fetch is back: the good feed from now, or (failed) the last good one kept with its own time.
    private func stored(_ got: Data?) {
        fetching = nil
        fetchedAt = Date()
        kept = TripUpdatesKeep.keep(kept, fetched: got, now: fetchedAt)
        failures = got == nil ? failures + 1 : 0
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
        r.keyOf = keyOf
        return r
    }
}

extension DoorTrip {
    /// (0.54.24) The same trip, its first ride at its live departure (`Ride.fed`): you leave as much later (or earlier).
    /// (travel S8b, live-4, INV-34) A trip of that one ride also gets there as much later: its end moves with the ride's
    /// arrival (it stayed on the timetable, so a late bus was ranked and shown "there" as if on time, and the walk
    /// after it came out short). With rides after it the end stays theirs (each runs on its own time).
    func fedFirst(_ dep: Date) -> DoorTrip {
        let f: Ride = first.fed(dep)
        let shift: TimeInterval = dep.timeIntervalSince(first.departure)
        let moved: TimeInterval = rides.count == 1 ? f.arrival.timeIntervalSince(first.arrival) : 0
        return DoorTrip(rides: [f] + rides.dropFirst(), start: start.addingTimeInterval(shift), end: end.addingTimeInterval(moved))
    }

    /// (travel S5 fix) The same trip, its first ride as `o` has it (the same ride, `Ride.key`: its live time, platform,
    /// cancelled) with `o`'s door start; the rides after it and the end stay, so its `key` is the same.
    func withFirst(of o: DoorTrip) -> DoorTrip {
        DoorTrip(rides: [o.first] + rides.dropFirst(), start: o.start, end: end)
    }

    /// (travel S5 fix) The docked trip as `list` has it (`ChosenRide.asAnswered`): the same whole key, else its first
    /// ride's times from an answer trip that starts with that ride; nil: neither.
    func answered(in list: [DoorTrip]) -> DoorTrip? {
        ChosenRide.asAnswered(self, in: list, key: \.key, firstKey: \.first.key, withFirst: { $0.withFirst(of: $1) })
    }
}
