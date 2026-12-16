import Foundation

/// (0.54.24) OVapi's GTFS-Realtime trip updates (https://gtfs.ovapi.nl/nl/tripUpdates.pb, from KV6): the predicted
/// time of a bus at each of its stops. Transitous often has no live time for city buses (Breda's Arriva 5 and 1 on
/// 8 Dec) while this feed has them to the second, keyed by the same OVapi trip_id (`RealPositions.key`) and stop id
/// (what follows "nl-OpenOV_" in Transitous's stop id). Read only for the trips asked about (`want`); the rest of the
/// feed (about 12,000 trips, 5.6 MB, 2 MB gzipped) is skipped over. Never crashes, as `RealPositions.parse`.
enum TripUpdates {
    static let feedURL = URL(string: "https://gtfs.ovapi.nl/nl/tripUpdates.pb")!
    /// Fetched at most this often (and only while a first bus without a live time is close, `DueLeft.asks`).
    static let every: TimeInterval = 60

    struct Event: Equatable, Sendable {
        var delay: Int? = nil           // seconds (negative: early)
        var time: Double? = nil         // seconds since 1970
    }

    struct Stop: Equatable, Sendable {
        var seq: Int? = nil
        var stopId: String = ""
        var arrival: Event? = nil
        var departure: Event? = nil
        var skipped: Bool = false
    }

    struct Trip: Equatable, Sendable {
        var stops: [Stop] = []
        var cancelled: Bool = false
    }

    struct Feed: Equatable, Sendable {
        var timestamp: Double? = nil
        var trips: [String: Trip] = [:]
    }

    /// The trips of `want` (OVapi trip_ids) in the feed.
    static func parse(_ data: Data, want: Set<String>) -> Feed {
        data.withUnsafeBytes { raw -> Feed in
            var feed = Feed()
            guard !want.isEmpty else { return feed }
            var top = ProtoReader(raw, 0, raw.count)
            while let f = top.next() {
                guard case .bytes(let s, let e) = f.value else { continue }
                if f.number == 1 {
                    var h = ProtoReader(raw, s, e)
                    while let g = h.next() {
                        if g.number == 3, case .varint(let v) = g.value, v > 0, v < 1 << 40 { feed.timestamp = Double(v) }
                    }
                } else if f.number == 2 {
                    var ent = ProtoReader(raw, s, e)
                    while let g = ent.next() {
                        guard g.number == 3, case .bytes(let a, let b) = g.value else { continue }
                        if let (id, t) = trip(raw, a, b, want: want) { feed.trips[id] = t }
                    }
                }
            }
            return feed
        }
    }

    /// One TripUpdate, when its trip_id is wanted (looked at first: the stops are read only then).
    private static func trip(_ raw: UnsafeRawBufferPointer, _ s: Int, _ e: Int, want: Set<String>) -> (String, Trip)? {
        var id: String?
        var cancelled = false
        var stops: [(Int, Int)] = []
        var r = ProtoReader(raw, s, e)
        while let f = r.next() {
            guard case .bytes(let a, let b) = f.value else { continue }
            if f.number == 1 {
                var d = ProtoReader(raw, a, b)
                while let g = d.next() {
                    if g.number == 1, case .bytes(let x, let y) = g.value { id = ProtoReader.string(raw, x, y) }
                    if g.number == 4, case .varint(let v) = g.value { cancelled = v == 3 }
                }
                guard let i = id, want.contains(i) else { return nil }
            } else if f.number == 2 {
                stops.append((a, b))
            }
        }
        guard let i = id, want.contains(i) else { return nil }
        return (i, Trip(stops: stops.map { stop(raw, $0.0, $0.1) }, cancelled: cancelled))
    }

    private static func stop(_ raw: UnsafeRawBufferPointer, _ s: Int, _ e: Int) -> Stop {
        var out = Stop()
        var r = ProtoReader(raw, s, e)
        while let f = r.next() {
            switch (f.number, f.value) {
            case (1, .varint(let v)): out.seq = v < 100_000 ? Int(v) : nil
            case (2, .bytes(let a, let b)): out.arrival = event(raw, a, b)
            case (3, .bytes(let a, let b)): out.departure = event(raw, a, b)
            case (4, .bytes(let a, let b)): out.stopId = ProtoReader.string(raw, a, b) ?? ""
            case (5, .varint(let v)): out.skipped = v == 1
            default: continue
            }
        }
        return out
    }

    private static func event(_ raw: UnsafeRawBufferPointer, _ s: Int, _ e: Int) -> Event {
        var out = Event()
        var r = ProtoReader(raw, s, e)
        while let f = r.next() {
            guard case .varint(let v) = f.value else { continue }
            if f.number == 1 { out.delay = Int(Int32(truncatingIfNeeded: Int64(bitPattern: v))) }
            if f.number == 2, v > 0, v < 1 << 40 { out.time = Double(v) }
        }
        return out
    }

    /// OVapi's stop id for a Transitous one: "4268125" of "nl-OpenOV_4268125". Nil: not an OpenOV stop.
    static func stopKey(_ transitousStopId: String) -> String? { RealPositions.key(transitousStopId) }

    /// Its predicted departure at the stop `stopKey` (its time, else the timetable's plus its delay; the arrival when
    /// the stop has no departure). Nil: the trip isn't in it, is cancelled, skips the stop, or says nothing there.
    /// (travel S8b) The stop's own update only, main's rule (docs/due-left-vectors.json; `TC.Feed.propagate`'s own part).
    static func departure(_ t: Trip?, stopKey: String, scheduled: Double) -> Double? {
        guard let p = predicted(t, stopKey: stopKey, scheduled: scheduled), p.how == "own" else { return nil }
        return p.at
    }

    /// (travel S8b, live-2) Its predicted departure at `stopKey` for the dock: the stop's own update as `departure`,
    /// else the delay of the nearest earlier stop (GTFS-RT delay propagation, `TC.Feed.propagate`: the trip's other
    /// updates by their own timetable time, strictly before, as the asked stop's sequence is not known here). `how`
    /// says which ("own", "earlier", "none"). No alarm input reads it (rule A0). Nil: no trip.
    static func predicted(_ t: Trip?, stopKey: String, scheduled: Double) -> TC.Feed.Propagated? {
        guard let t else { return nil }
        let ups: [TC.Feed.Update] = t.stops.map { Self.update($0) }
        return TC.Feed.propagate(ups, cancelled: t.cancelled, stopKey: stopKey, seq: nil,
                                 scheduled: scheduled, kind: .dep)
    }

    /// (travel S8b) One stop update as the core's (`TC.Feed`).
    static func update(_ s: Stop) -> TC.Feed.Update {
        TC.Feed.Update(seq: s.seq, stopKey: s.stopId, arr: s.arrival.map { event($0) }, dep: s.departure.map { event($0) },
                       skipped: s.skipped)
    }

    private static func event(_ e: Event) -> TC.Feed.Event {
        TC.Feed.Event(time: e.time, delay: e.delay.map(Double.init))
    }

    /// (0.54.25) Its predicted arrival at the stop `stopKey`, for the ride you're on (`RideEta.Trust`): its arrival
    /// (time, else the timetable's plus its delay), else its departure. Nil as `departure`.
    static func arrival(_ t: Trip?, stopKey: String, scheduled: Double) -> Double? {
        guard let t, !t.cancelled, let s = t.stops.first(where: { $0.stopId == stopKey }), !s.skipped else { return nil }
        for ev in [s.arrival, s.departure] {
            guard let ev else { continue }
            if let time = ev.time { return time }
            if let d = ev.delay { return scheduled + Double(d) }
        }
        return nil
    }

    /// The log line: "trip update · bus 5·6856 · +3 min at your stop", "… · not in it" (trip id only its last 4).
    static func logLine(line: String, tripKey: String, delay: Double?) -> String {
        let what: String = "trip update · bus \(line)·\(tripKey.suffix(4))"
        guard let d = delay else { return "\(what) · not in it" }
        let m: Int = Int((d / 60).rounded())
        return "\(what) · \(m >= 0 ? "+" : "")\(m) min at your stop"
    }
}

/// (travel S5, live-3, SPEC 4.11 "feed keep-last-good") The last good trip-updates feed, kept with its own time (`asOf`,
/// when it came in): one failed fetch no longer drops the whole feed. A failed fetch keeps the last good one as it was
/// (same data, same `asOf`: it ages, it is never made new); a good one replaces it. The ages are the core's
/// (`TC.Time`): a kept time is live while `asOf` is at most `RideEta.ovFresh` old, may lend its delay up to
/// `maxAge`, and is gone after that. Plain values, so the rule is tested (TripUpdatesKeepTests).
enum TripUpdatesKeep {
    struct Kept: Equatable {
        var data: Data? = nil
        /// When the kept data came in (nil: nothing kept).
        var asOf: Date? = nil
        /// The last fetch gave this very data (false: it failed and this is the one kept from before).
        var fresh: Bool = false
    }

    /// The most a kept feed is read at all: the core's last-live limit (SPEC 4.2).
    static let maxAge: TimeInterval = 900

    /// After a fetch: a good answer (`fetched`) is the feed from `now`; a failed one (nil) keeps the last good one.
    static func keep(_ old: Kept, fetched: Data?, now: Date) -> Kept {
        if let d = fetched { return Kept(data: d, asOf: now, fresh: true) }
        return Kept(data: old.data, asOf: old.asOf, fresh: false)
    }

    /// The kept data while it may still be read (at most `maxAge` old); nil: none, or too old.
    static func usable(_ k: Kept, now: Date) -> Data? {
        guard let d = k.data, let a = k.asOf, now.timeIntervalSince(a) <= maxAge else { return nil }
        return d
    }

    /// A time read from a feed that came in at `asOf` is live at `now` (OVapi's limit, `RideEta.ovFresh`, inclusive).
    static func live(asOf: Date, now: Date) -> Bool {
        now.timeIntervalSince(asOf) <= RideEta.ovFresh
    }
}

/// (power P2, ios-net-L1 / miss-L4; Android `TripUpdatesPace`, docs/power-save-vectors.json `tripUpdatesPace`) How often
/// the dock and the watch ask OVapi's bus times for the whole country (`TripUpdates`, about 2 MB each) for a first bus
/// with no live time of its own (`DueLeft.asks`): every minute with the app in front and the bus at most 5 minutes off,
/// else every 3 minutes (about 15 MB less per wait behind the screen). The dock's "may be late" time can then be up to 3
/// minutes old. The ride's own arrival ask (`TripUpdatesStore.arrivals`, an alarm input) is not paced by this: it keeps
/// `TripUpdates.every`, exactly as before.
enum TripUpdatesPace {
    static let near: TimeInterval = 60
    static let far: TimeInterval = 180
    static let nearIn: TimeInterval = 5 * 60

    /// `onScreen`: the app is in front (active); `departIn`: the bus's best known time (OVapi's own when it gave one,
    /// else the timetable's) less now, in seconds (past its time: near; nil: not known).
    static func every(onScreen: Bool, departIn: Double?) -> TimeInterval {
        guard onScreen else { return far }
        guard let d = departIn else { return near }
        return d <= nearIn ? near : far
    }

    /// An ask now: none yet, or `every` since the last one.
    static func due(lastAsk: Double?, now: Double, onScreen: Bool, departIn: Double?) -> Bool {
        guard let l = lastAsk else { return true }
        return now - l >= every(onScreen: onScreen, departIn: departIn)
    }
}

/// (power P2 review, iPhone) The guard on top of `TripUpdatesPace`: an OVapi time is taken as the truth (`DueLeft`, the
/// core's `Reach`: "left" `DueLeft.passGrace` after it, however late, and with no hold at the stop), so the feed is asked
/// again before a kept OVapi time can turn a bus "left". While an asked bus's kept OVapi time is `soonIn` or less away (or
/// past), the feed is asked every `TripUpdatesPace.near` whatever the screen, as before P2: a bus getting later as it
/// comes is seen before the dock says it has gone. Further off, and for a bus with no OVapi time (its timetable time has
/// the dock's own "may be late" hold at the stop), the shared pace holds. Plain values (tested: PowerSaveTests).
enum FedRecheck {
    /// The longest a kept OVapi time can wait for the next ask without passing `DueLeft.passGrace` first: 120 s.
    static let soonIn: TimeInterval = TripUpdatesPace.far - DueLeft.passGrace

    /// The wait before the next ask: `shared` (`TripUpdatesPace.every`), but never more than `near` while `fedIn` (the
    /// soonest kept OVapi time less now, in seconds; nil: none kept) is `soonIn` or less.
    static func pace(_ shared: TimeInterval, fedIn: Double?) -> TimeInterval {
        guard let f = fedIn, f.isFinite, f <= soonIn else { return shared }
        return min(shared, TripUpdatesPace.near)
    }

    /// The pace's inputs from the asked buses: `departIn` for `TripUpdatesPace` (the soonest of each one's best known time:
    /// its kept OVapi time when it has one, else its planned time; as Android's `l?.fed ?: f.departure`), and `fedIn`
    /// for `pace` (the soonest kept OVapi time alone). Seconds since 1970 in, seconds from `now` out.
    static func inputs(_ asked: [(planned: Double, fed: Double?)], now: Double) -> (departIn: Double?, fedIn: Double?) {
        let best: [Double] = asked.map { ($0.fed ?? $0.planned) - now }.filter(\.isFinite)
        let fed: [Double] = asked.compactMap { $0.fed.map { $0 - now } }.filter(\.isFinite)
        return (best.min(), fed.min())
    }

    /// (P2 review, docs/power-save-vectors.json `tripUpdatesPace.fedRecheck.dueFor`; Android `TripUpdatesPace.dueFor`) An
    /// ask now: none yet, or `pace(TripUpdatesPace.every(onScreen, departIn), fedIn)` since the last one.
    static func due(lastAsk: Double?, now: Double, onScreen: Bool, departIn: Double?, fedIn: Double?) -> Bool {
        guard let l = lastAsk else { return true }
        return now - l >= pace(TripUpdatesPace.every(onScreen: onScreen, departIn: departIn), fedIn: fedIn)
    }
}

/// (P2 review, iPhone) The wait before the next fetch of the 2 MB file after the last one came back (`fetchedAt`): the
/// asker's pace (`TripUpdatesPace`, `FedRecheck`) and the failure back-off (`backoff`: 1, 2, 4… minutes, at most 10), as
/// `max(backoff, pace)`. After a failed fetch, though, the pace never waits past the moment the kept good feed stops being
/// live (`RideEta.ovFresh` after it came in, less `margin`), so one dropped fetch on the 3-minute pace doesn't leave the
/// dock without its OVapi times for a minute or more (before P2 the next try came a minute later). The back-off still
/// holds: never sooner than before P2. The ride's arrival ask (pace 0) gets the back-off alone, exactly as before.
enum TripRetry {
    /// s before the kept feed stops being live: the dock asks about every half minute while it waits.
    static let margin: TimeInterval = 30

    /// `failed`: the last fetch failed; `keptAge`: how old the kept good feed was when that fetch came back (nil: none
    /// kept).
    static func wait(backoff: TimeInterval, pace: TimeInterval, failed: Bool, keptAge: TimeInterval?) -> TimeInterval {
        guard failed, let age = keptAge, age.isFinite else { return max(backoff, pace) }
        let liveLeft: TimeInterval = RideEta.ovFresh - age - margin
        return max(backoff, min(pace, liveLeft))
    }
}
