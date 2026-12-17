import Foundation
import UIKit

/// (0.54.24) OVapi's trip updates (`TripUpdates`), fetched only when asked: while a first bus without a live time of
/// its own is close (`DueLeft.asks`), at most once a minute, gzipped (about 2 MB), never in Low Data Mode. The feed is
/// kept for that minute and read again for each ask (reading it takes milliseconds). No place of yours goes with it.
/// (power P4, 3.1; D4, D21) Asked first from the app's own relay for the asked buses' lines only (`TripLines`: a few KB,
/// OVapi's own format, read with the same code); the whole feed from OVapi as before whenever a line isn't known for
/// sure, the relay's answer is missing, fails, is not a feed or is older than the whole feed would be, or an asked bus is
/// neither in it nor its line seen there. The relay learns which lines you watch: never the trip, the stop or where you are.
@MainActor
final class TripUpdatesStore {
    static let shared = TripUpdatesStore()

    private let session: URLSession
    /// (power P4) The relay's ask: a few KB, cut off after `TripLines.timeout` (then the whole feed in the same ask).
    private let relaySession: URLSession
    /// (travel S5, live-3) The last good feed with when it came in: a failed fetch keeps it (`TripUpdatesKeep`).
    private var kept = TripUpdatesKeep.Kept()
    /// (power P4) What `kept` holds: nil, the whole feed; else the relay's answer for its lines (`TripLines.covers`).
    private var held: TripLines.Held?
    private var fetchedAt: Date = .distantPast
    private var failures = 0
    private var fetching: Task<Got, Never>?
    private var logged: [String: String] = [:]          // trip key → the line last logged for it
    /// (power P4) The relay is not asked before this (`TripLines.pause`): the whole feed alone.
    private var relayPausedUntil: Date = .distantPast
    /// (power P4) The newest feed header time seen (s since 1970), for `TripLines.verdict`'s age rule.
    private var newest: Double?
    /// (power P4) Lines asked lately (line → when), so the dock's and the ride's asks share one relay ask.
    private var recent: [String: Double] = [:]
    /// (power P4) Asked lines the whole feed had nothing of (line → when): the relay's "not in it" is believed a while.
    private var absent: [String: Double] = [:]
    /// (power P4) Lines whose asked bus the whole feed files under another route id (line → when): the whole feed, an hour.
    private var unsure: [String: Date] = [:]
    private var lastWay = ""                            // (power P4) the relay/whole-feed line last logged

    private init() {
        let c = URLSessionConfiguration.ephemeral
        c.allowsConstrainedNetworkAccess = false        // not in Low Data Mode
        c.waitsForConnectivity = false
        c.timeoutIntervalForRequest = 15
        c.timeoutIntervalForResource = 25
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        session = URLSession(configuration: c, delegate: Net.meter, delegateQueue: nil)
        let r = URLSessionConfiguration.ephemeral
        r.allowsConstrainedNetworkAccess = false        // as the whole feed: not in Low Data Mode
        r.waitsForConnectivity = false
        r.timeoutIntervalForRequest = TripLines.timeout
        r.timeoutIntervalForResource = TripLines.timeout
        r.requestCachePolicy = .reloadIgnoringLocalCacheData
        r.urlCache = nil
        relaySession = URLSession(configuration: r, delegate: Net.meter, delegateQueue: nil)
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

    /// (power P4) What one fetch brought: the feed (nil: none came), what it holds, and what the relay's ask said.
    private struct Got: Sendable {
        var data: Data? = nil
        var held: TripLines.Held? = nil
        var timestamp: Double? = nil                    // its header time
        var verdict: TripLines.Verdict? = nil           // the relay's (nil: not asked)
        var notSeen = false                             // the relay's answer missed an asked bus and its line
        var paused = false                              // the relay was not asked: it failed a moment ago
        var absent: Set<String> = []
        var unsure: Set<String> = []
        var lines = 0                                   // lines asked of the relay
        var bytes = 0
    }

    /// (power P4) The asked buses as `TripLines` takes them: each one's OVapi trip key and line (`TripRoutes`; nil: not
    /// learned, or the whole feed files its bus under another route id).
    private func wants(_ keys: [String]) -> [TripLines.Want] {
        let now = Date()
        return keys.map { t in
            let l: String? = TripRoutes.shared.line(ofKey: t)
            let bad: Bool = l.flatMap { unsure[$0] }.map { now.timeIntervalSince($0) < 3600 } ?? false
            return TripLines.Want(trip: t, line: bad ? nil : l)
        }
    }

    /// (power P4) The kept feed answers these buses exactly as the whole feed would (`TripLines.covers`).
    private func covers(_ want: [TripLines.Want]) -> Bool {
        TripLines.covers(held, want: want, absent: absent, now: Date().timeIntervalSince1970)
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
        let want: [TripLines.Want] = wants(keyed.map(\.1))
        await fetchIfDue(want, pace: FedRecheck.pace(TripUpdatesPace.every(onScreen: onScreen, departIn: departIn), fedIn: fedIn))
        guard covers(want), let d = TripUpdatesKeep.usable(kept, now: Date()), let asOf = kept.asOf else { return [:] }
        let wantKeys = Set(keyed.map(\.1))
        let parsed: TripUpdates.Feed = await Task.detached(priority: .utility) { TripUpdates.parse(d, want: wantKeys) }.value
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
    /// alarm input (SPEC 2.1), stamped when it comes, so it reads exactly what it read before. (power P4) The relay's
    /// answer for its line is read exactly as the whole feed (the same parse), and only when it answers this bus as the
    /// whole feed would (`TripLines.covers`); else the whole feed is fetched in the same ask.
    func arrivals(_ asks: [Ask]) async -> [String: Date] {
        let keyed: [(Ask, String, String)] = asks.compactMap { a in
            guard let t = RealPositions.key(a.tripId), let s = TripUpdates.stopKey(a.stopId) else { return nil }
            return (a, t, s)
        }
        guard !keyed.isEmpty else { return [:] }
        let want: [TripLines.Want] = wants(keyed.map(\.1))
        await fetchIfDue(want)
        guard kept.fresh, covers(want), let d = kept.data else { return [:] }
        let wantKeys = Set(keyed.map(\.1))
        let parsed: TripUpdates.Feed = await Task.detached(priority: .utility) { TripUpdates.parse(d, want: wantKeys) }.value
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
        guard !keyed.isEmpty, covers(wants(keyed.map(\.1))), let d = TripUpdatesKeep.usable(kept, now: Date()),
              let asOf = kept.asOf else { return [:] }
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
    /// pace waits no longer than the kept good feed stays live (`TripRetry`). (power P4) A kept relay answer that doesn't
    /// answer `want` (other lines) is no feed for it: fetched now (the whole feed had every line at once), as the back-off
    /// allows.
    private func fetchIfDue(_ want: [TripLines.Want], pace: TimeInterval = 0) async {
        let now = Date()
        for w in want { if let l = w.line { recent[l] = now.timeIntervalSince1970 } }
        recent = recent.filter { now.timeIntervalSince1970 - $0.value <= TripLines.recentFor }
        let backoff: TimeInterval = failures == 0 ? TripUpdates.every : min(600, TripUpdates.every * pow(2, Double(failures - 1)))
        if covers(want) {
            let keptAge: TimeInterval? = kept.asOf.map { fetchedAt.timeIntervalSince($0) }
            let wait: TimeInterval = TripRetry.wait(backoff: backoff, pace: pace, failed: failures > 0, keptAge: keptAge)
            if now.timeIntervalSince(fetchedAt) < wait { return }
        } else if failures > 0, now.timeIntervalSince(fetchedAt) < backoff {
            return
        }
        if let f = fetching {
            let got: Got = await f.value
            if fetching == f { stored(got) }    // the caller that started it may not be back yet: stored once
            // (power P4) the fetch on its way was for other lines: one of its own, unless that one failed or another runs
            if covers(want) || failures > 0 || fetching != nil { return }
        }
        let task = fetchTask(want)
        fetching = task
        let got: Got = await task.value
        if fetching == task { stored(got) }     // once, by the first caller back
    }

    /// (power P4) One fetch: the relay's answer for the asked lines when it may be asked and every asked bus's line is
    /// known, else (or when it isn't good: `TripLines.verdict`, `TripLines.covers`) the whole feed, as before.
    private func fetchTask(_ want: [TripLines.Want]) -> Task<Got, Never> {
        let s = session, rs = relaySession
        let now: Double = Date().timeIntervalSince1970
        let ask: [String]? = Date() >= relayPausedUntil
            ? TripLines.ask(TripLines.set(want.map(\.line)), recent: recent, now: now) : nil
        let newestSeen: Double? = newest, absentNow = absent
        let paused: Bool = Date() < relayPausedUntil
        return Task<Got, Never> {
            var got = Got()
            got.paused = paused
            if let set = ask, let url = TripLines.url(relay: NSStore.relay, set) {
                got.lines = set.count
                var req = URLRequest(url: url)
                req.setValue(Transit.userAgent, forHTTPHeaderField: "User-Agent")
                let res: (Data, URLResponse)? = try? await rs.data(for: req)
                let http: HTTPURLResponse? = res?.1 as? HTTPURLResponse
                let d: Data? = res?.0
                if let d { BatteryLog.shared.request(.tripUpdates, body: d.count) }
                let type: String = http?.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
                let protobuf: Bool = type.contains("protobuf")
                var scan: TripLines.Scan?
                if let d, http?.statusCode == 200, protobuf, d.count < 4 << 20 {
                    scan = await Task.detached(priority: .utility) { TripLines.scan(d) }.value
                }
                let clock: Double = TripLines.httpDate(http?.value(forHTTPHeaderField: "Date")) ?? Date().timeIntervalSince1970
                let v: TripLines.Verdict = TripLines.verdict(status: http?.statusCode, protobuf: protobuf, bytes: d?.count ?? 0,
                                                             timestamp: scan?.timestamp, now: clock, newest: newestSeen)
                got.verdict = v
                if v == .use, let d, let scan {
                    let h = TripLines.Held(asked: Set(set), seen: scan.lines, trips: Set(scan.trips.keys))
                    if TripLines.covers(h, want: want, absent: absentNow, now: Date().timeIntervalSince1970) {
                        got.data = d
                        got.held = h
                        got.timestamp = scan.timestamp
                        got.bytes = d.count
                        return got
                    }
                    got.notSeen = true
                }
            }
            var req = URLRequest(url: TripUpdates.feedURL)
            req.setValue(Transit.userAgent, forHTTPHeaderField: "User-Agent")
            guard let res = try? await s.data(for: req) else { return got }
            let (d, r) = res
            BatteryLog.shared.request(.tripUpdates, body: d.count)     // (0.56.0, power P1: the 2 MB file on its own row)
            guard (r as? HTTPURLResponse)?.statusCode == 200, !d.isEmpty, d.count < 32 << 20 else { return got }
            got.data = d
            got.bytes = d.count
            got.timestamp = TripLines.headerTime(d)
            // (power P4) the relay's answer missed an asked bus and its line: which of those lines the whole feed has
            // nothing of (believed a while), and which it files their bus under another route id (the whole feed for them)
            if got.notSeen {
                let keys = Set(want.map(\.trip)), lines = Set(want.compactMap(\.line))
                let sc: TripLines.Scan = await Task.detached(priority: .utility) { TripLines.scan(d, lines: lines, trips: keys) }.value
                got.absent = TripLines.absent(want, scan: sc)
                got.unsure = TripLines.unsure(want, scan: sc)
            }
            return got
        }
    }

    /// A fetch is back: the good feed from now, or (failed) the last good one kept with its own time. (power P4) A relay
    /// answer older than the newest feed seen comes in that much earlier (its `asOf`), never fresher than it is.
    private func stored(_ got: Got) {
        fetching = nil
        fetchedAt = Date()
        let behind: TimeInterval = got.held != nil ? max(0, (newest ?? 0) - (got.timestamp ?? .infinity)) : 0
        kept = TripUpdatesKeep.keep(kept, fetched: got.data, now: fetchedAt.addingTimeInterval(-min(behind, TripLines.maxAge)))
        if got.data != nil { held = got.held }
        failures = got.data == nil ? failures + 1 : 0
        if let ts = got.timestamp { newest = max(newest ?? ts, ts) }
        let now: Double = fetchedAt.timeIntervalSince1970
        if let v = got.verdict, TripLines.pause(v) > 0 { relayPausedUntil = fetchedAt.addingTimeInterval(TripLines.pause(v)) }
        for l in got.absent { absent[l] = now }
        for l in got.unsure { unsure[l] = fetchedAt }
        absent = absent.filter { now - $0.value <= TripLines.absentFor }
        let way: String = TripLines.logLine(verdict: got.verdict, paused: got.paused, notSeen: got.notSeen, lines: got.lines,
                                            relay: got.held != nil, ok: got.data != nil, unsure: !got.unsure.isEmpty)
        if way != lastWay {
            lastWay = way
            FieldLog.shared.add(.net, way)
        }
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
