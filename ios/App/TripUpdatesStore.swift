import Foundation
import UIKit

/// (0.54.24) OVapi's trip updates (`TripUpdates`), fetched only when asked: while a first bus without a live time of
/// its own is close (`DueLeft.asks`), at most once a minute, gzipped (about 2 MB), never in Low Data Mode. The feed is
/// kept for that minute and read again for each ask (reading it takes milliseconds). No place of yours goes with it.
/// (power P4, 3.1; D4, D21) Asked first from the app's own relay for the lines asked lately only (`TripLines`: a few KB,
/// OVapi's own format, read with the same code); the whole feed from OVapi as before whenever a line isn't known for
/// sure, the relay's answer is missing, fails, is not a feed or is older than the whole feed would be, or (iPhone) an asked
/// bus is neither in it nor its line seen there. The relay learns which lines you watch: never the trip, the stop or
/// where you are.
@MainActor
final class TripUpdatesStore {
    static let shared = TripUpdatesStore()

    private let session: URLSession
    /// (power P4) The relay's ask: a few KB, cut off after `TripLines.relayWait` (then the whole feed in the same ask).
    private let relaySession: URLSession
    /// (travel S5, live-3) The last good feed with when it came in: a failed fetch keeps it (`TripUpdatesKeep`).
    private var kept = TripUpdatesKeep.Kept()
    /// (power P4) What `kept` holds: nil, the whole feed; else the relay's answer, asked with this key (`TripLines.covers`),
    /// and what is in it (`held`: `TripLines.answers`).
    private var keptLines: String?
    private var held: TripLines.Held?
    private var fetchedAt: Date = .distantPast
    private var failures = 0
    private var fetching: Task<Got, Never>?
    private var logged: [String: String] = [:]          // trip key → the line last logged for it
    /// (power P4) The relay is not asked before this (s since 1970, `TripLines.after`'s pause; nil: never paused).
    private var relayPausedUntil: Double?
    /// (power P4) The newest feed header time read from either source (s since 1970), for `TripLines.fresh`.
    private var newest: Double?
    /// (power P4) The asks of the last `TripLines.wantFor` by Transitous trip id, with the line learned with each
    /// (`TripLines.lineSet`): the dock's and the ride's asks share one relay ask.
    private var asked: [String: TripLines.Ask] = [:]
    /// (power P4, iPhone) Asked lines the whole feed had nothing of (line -> when): the relay's "not in it" is believed a while.
    private var absent: [String: Double] = [:]
    /// (power P4, iPhone) Lines whose asked bus the whole feed files under another route id (line -> when): their asks
    /// count as lines not known (the whole feed) for an hour.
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
        r.timeoutIntervalForRequest = TripLines.relayWait
        r.timeoutIntervalForResource = TripLines.relayWait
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

    /// (power P4) What one fetch brought: the feed (nil: none came), what it holds, and why it is the relay's or the whole.
    private struct Got: Sendable {
        var data: Data? = nil
        var keptLines: String? = nil                    // the relay's key when its answer is the feed (nil: the whole feed)
        var held: TripLines.Held? = nil
        var timestamp: Double? = nil                    // its header time
        var why: TripLines.Why = .noKey
        var pause: Double = 0                           // the relay's pause after this ask (`TripLines.after`)
        var absent: Set<String> = []
        var unsure: Set<String> = []
        var lines = 0                                   // lines asked of the relay
    }

    /// (power P4) The routeId learned with a Transitous trip (`TripRoutes`), nil while its line is unsure (the whole feed
    /// files its bus under another route id: an hour).
    private func route(of tripId: String) -> String? {
        guard let r = TripRoutes.shared.of(tripId) else { return nil }
        if let l = TripLines.line(r), let at = unsure[l], Date().timeIntervalSince(at) < 3600 { return nil }
        return r
    }

    /// (power P4) The asked buses as `TripLines` takes them (each one's OVapi trip key and line), noting each ask for
    /// `TripLines.lineSet` (`record`: the dock's and the ride's asks; the core's copy reads only).
    private func wants(_ keyed: [(Ask, String, String)], record: Bool) -> [TripLines.Want] {
        let now: Double = Date().timeIntervalSince1970
        return keyed.map { (a, t, _) in
            let r: String? = route(of: a.tripId)
            if record { asked[a.tripId] = TripLines.Ask(trip: a.tripId, route: r, at: now) }
            return TripLines.Want(trip: t, line: TripLines.line(r))
        }
    }

    /// (power P4) The kept feed answers these buses exactly as the whole feed would: each one's line is one it was asked
    /// for (`TripLines.covers`) and (iPhone) it is in it or its line is seen there (`TripLines.answers`).
    private func covers(_ want: [TripLines.Want]) -> Bool {
        want.allSatisfy { TripLines.covers(keptLines: keptLines, need: $0.line) }
            && TripLines.answers(held, want: want, absent: absent, now: Date().timeIntervalSince1970)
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
        let want: [TripLines.Want] = wants(keyed, record: true)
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
        let want: [TripLines.Want] = wants(keyed, record: true)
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
        guard !keyed.isEmpty, covers(wants(keyed, record: false)), let d = TripUpdatesKeep.usable(kept, now: Date()),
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
        asked = asked.filter { now.timeIntervalSince1970 - $0.value.at <= TripLines.wantFor }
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

    /// (power P4) One fetch: the relay's answer for the lines asked lately (`TripLines.lineSet`) when it may be asked
    /// (`TripLines.useRelay`), else (or when it isn't good: `TripLines.after`, `TripLines.answers`) the whole feed, as before.
    private func fetchTask(_ want: [TripLines.Want]) -> Task<Got, Never> {
        let s = session, rs = relaySession
        let now: Double = Date().timeIntervalSince1970
        let key: String? = TripLines.lineSet(Array(asked.values), now: now)
        let relay: Bool = TripLines.useRelay(key: key, pausedUntil: relayPausedUntil, now: now)
        let newestSeen: Double? = newest, absentNow = absent
        return Task<Got, Never> {
            var got = Got()
            got.why = key == nil ? .noKey : .paused
            if relay, let key, let url = TripLines.url(relay: NSStore.relay, key: key) {
                got.lines = key.split(separator: ",").count
                var req = URLRequest(url: url)
                req.setValue(Transit.userAgent, forHTTPHeaderField: "User-Agent")
                let res: (Data, URLResponse)? = try? await rs.data(for: req)
                let http: HTTPURLResponse? = res?.1 as? HTTPURLResponse
                let status: Int = http?.statusCode ?? -1
                let d: Data = res?.0 ?? Data()
                if res != nil { BatteryLog.shared.request(.tripLines, body: d.count) }     // (a few KB, its own row)
                let wf: Bool = status == 200 && TripLines.wellFormed(d)
                let ts: Double? = wf ? TripLines.headerTime(d) : nil
                let servedAt: Double = TripLines.httpDate(http?.value(forHTTPHeaderField: "Date")) ?? Date().timeIntervalSince1970
                let fresh: Bool = TripLines.fresh(feedTs: ts, servedAt: servedAt, newestSeen: newestSeen)
                let after: TripLines.After = TripLines.after(status: status, wellFormed: wf, fresh: fresh)
                got.pause = after.pause
                got.why = status != 200 ? .status(status) : !wf ? .notFeed : !fresh ? .old : .relay
                if after.use {
                    let scan: TripLines.Scan = await Task.detached(priority: .utility) { TripLines.scan(d) }.value
                    let h = TripLines.Held(seen: scan.lines, trips: Set(scan.trips.keys))
                    let all: Bool = want.allSatisfy { TripLines.covers(keptLines: key, need: $0.line) }
                    if all, TripLines.answers(h, want: want, absent: absentNow, now: Date().timeIntervalSince1970) {
                        got.data = d
                        got.keptLines = key
                        got.held = h
                        got.timestamp = ts
                        return got
                    }
                    got.why = .notSeen
                }
            }
            var req = URLRequest(url: TripUpdates.feedURL)
            req.setValue(Transit.userAgent, forHTTPHeaderField: "User-Agent")
            guard let res = try? await s.data(for: req) else { return got }
            let (d, r) = res
            BatteryLog.shared.request(.tripUpdates, body: d.count)     // (0.56.0, power P1: the 2 MB file on its own row)
            guard (r as? HTTPURLResponse)?.statusCode == 200, !d.isEmpty, d.count < 32 << 20 else { return got }
            got.data = d
            got.timestamp = TripLines.headerTime(d)
            // (power P4, iPhone) the relay's answer missed an asked bus and its line: which of those lines the whole feed
            // has nothing of (believed a while), and which it files their bus under another route id (the whole feed)
            if got.why == .notSeen {
                let keys = Set(want.map(\.trip)), lines = Set(want.compactMap(\.line))
                let sc: TripLines.Scan = await Task.detached(priority: .utility) { TripLines.scan(d, lines: lines, trips: keys) }.value
                got.absent = TripLines.absent(want, scan: sc)
                got.unsure = TripLines.unsure(want, scan: sc)
                if !got.unsure.isEmpty { got.why = .unsure }
            }
            return got
        }
    }

    /// A fetch is back: the good feed from now, or (failed) the last good one kept with its own time.
    private func stored(_ got: Got) {
        fetching = nil
        fetchedAt = Date()
        kept = TripUpdatesKeep.keep(kept, fetched: got.data, now: fetchedAt)
        if got.data != nil {
            keptLines = got.keptLines
            held = got.held
        }
        failures = got.data == nil ? failures + 1 : 0
        if let ts = got.timestamp { newest = max(newest ?? ts, ts) }
        let now: Double = fetchedAt.timeIntervalSince1970
        if got.pause > 0 { relayPausedUntil = now + got.pause }
        for l in got.absent { absent[l] = now }
        for l in got.unsure { unsure[l] = fetchedAt }
        absent = absent.filter { now - $0.value <= TripLines.absentFor }
        let way: String = TripLines.logLine(got.why, lines: got.lines, ok: got.data != nil)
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
