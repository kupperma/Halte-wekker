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
    /// (travel S8b, live-2) A stop without an update of its own takes the delay of the nearest one before it on the
    /// trip (`TC.Feed.propagate`, GTFS-Realtime: a delay carries forward), when `order` (the trip's own OVapi stop
    /// ids, in order) says where the stop is; without it, as before.
    static func departure(_ t: Trip?, stopKey: String, scheduled: Double, order: [String]? = nil) -> Double? {
        guard let t, !t.cancelled else { return nil }
        return TC.Feed.propagate(feedStops(t), stopId: stopKey, scheduled: scheduled, kind: .dep, order: order)
    }

    /// (travel S8b, live-2) Its predicted arrival at `stopKey` with the delay carried forward as `departure` does: the
    /// travel core's copy of the ride's OVapi time (the alarm keeps reading `arrival`, rule A0).
    static func carriedArrival(_ t: Trip?, stopKey: String, scheduled: Double, order: [String]?) -> Double? {
        guard let t, !t.cancelled else { return nil }
        return TC.Feed.propagate(feedStops(t), stopId: stopKey, scheduled: scheduled, kind: .arr, order: order)
    }

    /// (travel S8b) The trip's stop updates as the core reads them.
    static func feedStops(_ t: Trip) -> [TC.Feed.StopUpdate] {
        t.stops.map { s in
            TC.Feed.StopUpdate(seq: s.seq, stopId: s.stopId, arr: s.arrival.map(feedEvent), dep: s.departure.map(feedEvent),
                               skipped: s.skipped)
        }
    }

    private static func feedEvent(_ e: Event) -> TC.Feed.Event {
        TC.Feed.Event(delay: e.delay.map(Double.init), time: e.time)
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
