import Foundation

/// (power P4, 3.1; DECISIONS D4, D21; Android `TripLines`, docs/trip-lines-vectors.json) OVapi's bus times for a few lines
/// only, through the app's own relay (`/ov/v1/tripupdates?lines=…`): a GTFS-Realtime FeedMessage in OVapi's own format
/// (OVapi's header and its time as they came, then only the entities on those lines, byte for byte), so it is read with
/// exactly the code that reads the whole feed (`TripUpdates.parse`, an alarm input). A few KB instead of about 2 MB.
///
/// The app asks by line only (OVapi's route id: what follows "nl-OpenOV_" in a Transitous routeId), never by trip, stop
/// or place: the relay learns which lines you watch, nothing more. It takes OVapi's whole feed as before whenever it can't
/// name every asked bus's line for sure, the relay's answer is missing, fails, is not a feed or is older than the whole
/// feed would be (`verdict`), and (iPhone, `covers`) when an asked bus is neither in the answer nor its line seen there.
/// Plain values (tested: TripLinesTests, against the shared vectors).
enum TripLines {
    /// The relay's route.
    static let path = "/ov/v1/tripupdates"
    /// The most lines in one ask (the relay's own limit); more: the whole feed.
    static let maxLines = 8
    /// s: the relay ask's own timeout; then the whole feed in the same ask (so it is never much later).
    static let timeout: TimeInterval = 4
    /// s: the most the relay's answer may be older than the whole feed would be: its header time no more than this before
    /// the newest whole feed's header time seen, and no more than `maxAge` before now (OVapi writes its feed about once a
    /// minute; the relay checks it again after 15 s and keeps a copy at most 60 s).
    static let maxAge: TimeInterval = 120
    /// s: after the relay failed, the whole feed only, for this long (`pause`).
    static let pauseShort: TimeInterval = 120
    /// s: after the relay gave something that is not a feed (a relay without the route), the whole feed only this long.
    static let pauseLong: TimeInterval = 1800
    /// s: an asked bus's line not in the whole feed either (`absent`): the relay's "not in it" is believed this long.
    static let absentFor: TimeInterval = 300
    /// s: lines asked this recently go into the next ask too (up to `maxLines`), so the dock's and the ride's asks share one.
    static let recentFor: TimeInterval = 300

    private static let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._:-")

    /// The line key of a Transitous route id: "167860" of "nl-OpenOV_167860"; nil: not an OpenOV line, empty, longer than
    /// 40 or with a character the relay doesn't take.
    static func line(_ transitousRouteId: String?) -> String? {
        guard let r = transitousRouteId, let at = r.range(of: "nl-OpenOV_") else { return nil }
        let k = String(r[at.upperBound...])
        guard !k.isEmpty, k.count <= 40, k.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return k
    }

    /// The line set of an ask: sorted, each once. Nil (the whole feed): no lines, one not known for sure, or more than
    /// `maxLines`.
    static func set(_ lines: [String?]) -> [String]? {
        guard !lines.isEmpty else { return nil }
        var out = Set<String>()
        for l in lines {
            guard let l, line("nl-OpenOV_" + l) == l else { return nil }
            out.insert(l)
        }
        guard out.count <= maxLines else { return nil }
        return out.sorted()
    }

    /// The set to ask: `want` with the lines asked within `recentFor` before `now` (`recent`: line → when last asked), the
    /// most recent first, while it stays within `maxLines`; `want` alone when it is full. Nil: `want` is nil.
    static func ask(_ want: [String]?, recent: [String: Double], now: Double) -> [String]? {
        guard let want else { return nil }
        var out = Set(want)
        let others = recent.filter { !out.contains($0.key) && now - $0.value <= recentFor && now >= $0.value - 1 }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        for (l, _) in others where out.count < maxLines { out.insert(l) }
        return out.sorted()
    }

    /// The query of a line set: "lines=167811,167860".
    static func query(_ set: [String]) -> String { "lines=" + set.joined(separator: ",") }

    /// The relay's URL for a line set; nil: no relay address, or an empty set.
    static func url(relay: String, _ set: [String]) -> URL? {
        guard !set.isEmpty else { return nil }
        return URL(string: relay + path + "?" + query(set))
    }

    /// What to do with the relay's answer.
    enum Verdict: String, Equatable, Sendable {
        case use                // read it as the feed
        case failed             // no answer, a timeout, a 5xx: the whole feed, and only it for `pauseShort`
        case notFeed            // a 200 that is no feed (a relay without the route), 400, 404, 429 (the relay's asks of
                                // the day are spent), 501 (not set up): the whole feed, `pauseLong`
        case old                // older than the whole feed would be: the whole feed, `pauseShort`
    }

    /// The fallback rule (D21). `status`: the HTTP status (nil: no answer); `protobuf`: its Content-Type says protobuf;
    /// `bytes`: its size; `timestamp`: its header time (s since 1970; nil: none, or not a feed); `now`: the relay's own
    /// clock when it gave one (its Date header), else the phone's; `newest`: the newest whole feed's header time seen (nil:
    /// none yet).
    static func verdict(status: Int?, protobuf: Bool, bytes: Int, timestamp: Double?, now: Double, newest: Double?) -> Verdict {
        guard let s = status else { return .failed }
        if s == 400 || s == 404 || s == 429 || s == 501 { return .notFeed }
        guard s == 200 else { return .failed }
        guard protobuf, bytes > 0, bytes < 4 << 20, let ts = timestamp, ts.isFinite, ts > 0 else { return .notFeed }
        if now - ts > maxAge { return .old }
        if let n = newest, n - ts > maxAge { return .old }
        return .use
    }

    /// How long the whole feed alone is taken after a verdict (0: ask the relay again next time).
    static func pause(_ v: Verdict) -> TimeInterval {
        switch v {
        case .use: return 0
        case .failed, .old: return pauseShort
        case .notFeed: return pauseLong
        }
    }

    /// (iPhone) What a kept relay answer holds: the lines it was asked for, the lines seen in it, the trips in it.
    struct Held: Equatable, Sendable {
        var asked: Set<String>
        var seen: Set<String>
        var trips: Set<String>
    }

    /// One asked bus: its OVapi trip key and its line (nil: not known).
    struct Want: Hashable, Sendable {
        let trip: String
        let line: String?
    }

    /// (iPhone, on top of the shared rule) The kept answer answers `want` exactly as the whole feed would: the whole feed
    /// (`held` nil) answers everything; a relay answer only buses on lines it was asked for, each in it, or with its line
    /// seen in it (other buses of that line are there: a bus missing from it is missing from the whole feed too), or with
    /// its line found missing from the whole feed within `absentFor` (`absent`: line → when). Otherwise the whole feed:
    /// a line OVapi files under another route id than Transitous's would lose its bus here, never at the alarm.
    static func covers(_ held: Held?, want: [Want], absent: [String: Double], now: Double) -> Bool {
        guard let h = held else { return true }
        for w in want {
            guard let l = w.line, h.asked.contains(l) else { return false }
            if h.trips.contains(w.trip) || h.seen.contains(l) { continue }
            guard let a = absent[l], now - a <= absentFor, now >= a - 1 else { return false }
        }
        return true
    }

    /// (iPhone) After a whole feed (`scan` of it): the asked lines it has no entity of, none of their asked buses in it
    /// either (`want`'s line; a bus found there on another line makes its line unsure: `unsure`).
    static func absent(_ want: [Want], scan: Scan) -> Set<String> {
        var out = Set<String>()
        for w in want {
            guard let l = w.line, !scan.lines.contains(l), scan.trips[w.trip] == nil else { continue }
            out.insert(l)
        }
        return out.subtracting(unsure(want, scan: scan))
    }

    /// (iPhone) After a whole feed: the asked lines whose asked bus is in it on another route id (or none): the relay
    /// can't answer for them, so their buses take the whole feed.
    static func unsure(_ want: [Want], scan: Scan) -> Set<String> {
        var out = Set<String>()
        for w in want {
            guard let l = w.line, let r = scan.trips[w.trip], r != l else { continue }
            out.insert(l)
        }
        return out
    }

    /// The header time of a feed (s since 1970), read up to its header only; nil: none (not a feed).
    static func headerTime(_ data: Data) -> Double? {
        data.withUnsafeBytes { raw -> Double? in
            var top = ProtoReader(raw, 0, raw.count)
            while let f = top.next() {
                guard f.number == 1, case .bytes(let s, let e) = f.value else { continue }
                var h = ProtoReader(raw, s, e)
                while let g = h.next() {
                    if g.number == 3, case .varint(let v) = g.value, v > 0, v < 1 << 40 { return Double(v) }
                }
                return nil
            }
            return nil
        }
    }

    private static let httpFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f
    }()

    /// An HTTP Date header ("Thu, 01 Jan 2026 10:00:00 GMT") in s since 1970: the relay's own clock for the age rule (the
    /// phone's may be off); nil: none or not readable.
    static func httpDate(_ s: String?) -> Double? {
        guard let s, !s.isEmpty, let d = httpFormat.date(from: s) else { return nil }
        return d.timeIntervalSince1970
    }

    /// The field log's line for where the bus times came from (no lines, trips or places: counts and reasons only).
    /// `verdict`: the relay's (nil: not asked); `paused`: it was not asked because it failed a moment ago; `notSeen`: its
    /// answer missed an asked bus and its line; `relay`: its answer is the feed now; `ok`: a feed came at all.
    static func logLine(verdict: Verdict?, paused: Bool, notSeen: Bool, lines: Int, relay: Bool, ok: Bool, unsure: Bool) -> String {
        if relay { return "bus times · from the relay, \(lines) line\(lines == 1 ? "" : "s")" }
        let why: String
        switch verdict {
        case nil: why = paused ? "the relay paused after a failure" : "a line not known"
        case .use?: why = unsure ? "a bus under another line id" : notSeen ? "a bus and its line not in the relay's answer" : "the relay"
        case .failed?: why = "the relay failed"
        case .notFeed?: why = "the relay's answer is not a feed"
        case .old?: why = "the relay's answer is too old"
        }
        return "bus times · the whole feed (\(why))" + (ok ? "" : " · failed")
    }

    /// What a light read of a feed finds: its header time, the route ids of its trip updates (`lines`) and, by trip key,
    /// each one's route id ("" for none).
    struct Scan: Equatable, Sendable {
        var timestamp: Double? = nil
        var lines: Set<String> = []
        var trips: [String: String] = [:]
    }

    /// The light read: only the header time and each trip update's trip id and route id (never the stops: the times are
    /// `TripUpdates.parse`'s). `lines`/`trips`: keep only these (nil: all). Never crashes (`ProtoReader`).
    static func scan(_ data: Data, lines: Set<String>? = nil, trips: Set<String>? = nil) -> Scan {
        data.withUnsafeBytes { raw -> Scan in
            var out = Scan()
            var top = ProtoReader(raw, 0, raw.count)
            while let f = top.next() {
                guard case .bytes(let s, let e) = f.value else { continue }
                if f.number == 1 {
                    var h = ProtoReader(raw, s, e)
                    while let g = h.next() {
                        if g.number == 3, case .varint(let v) = g.value, v > 0, v < 1 << 40 { out.timestamp = Double(v) }
                    }
                } else if f.number == 2 {
                    var ent = ProtoReader(raw, s, e)
                    while let g = ent.next() {
                        guard g.number == 3, case .bytes(let a, let b) = g.value else { continue }
                        var tu = ProtoReader(raw, a, b)
                        while let t = tu.next() {
                            guard t.number == 1, case .bytes(let x, let y) = t.value else { continue }
                            var id: String?, rid: String?          // its trip id and route id
                            var d = ProtoReader(raw, x, y)
                            while let k = d.next() {
                                guard case .bytes(let p, let q) = k.value else { continue }
                                if k.number == 1 { id = ProtoReader.string(raw, p, q) }
                                if k.number == 5 { rid = ProtoReader.string(raw, p, q) }
                            }
                            if let r = rid, !r.isEmpty, lines?.contains(r) ?? true { out.lines.insert(r) }
                            if let i = id, !i.isEmpty, trips?.contains(i) ?? true { out.trips[i] = rid ?? "" }
                            break
                        }
                    }
                }
            }
            return out
        }
    }
}

/// (power P4, 3.1, iPhone) Each OpenOV trip's line as Transitous named it (its routeId), learned wherever the app reads a
/// Transitous trip (plans, boards, the map's trips), so the trip-updates ask can name its lines (`TripLines.line`). Kept in
/// memory only (at most `cap` trips, the oldest go first); a trip never learned asks the whole feed.
final class TripRoutes: @unchecked Sendable {
    static let shared = TripRoutes()
    static let cap = 4000

    private let lock = NSLock()
    private var lines: [String: String] = [:]       // OVapi trip key → line key
    private var order: [String] = []

    /// Learns a Transitous trip's line from its JSON object (`tripId` and `routeId`, both OpenOV's); anything else is left.
    func learn(_ o: [String: Any]) {
        learn(tripId: o["tripId"] as? String, routeId: o["routeId"] as? String)
    }

    func learn(tripId: String?, routeId: String?) {
        guard let t = tripId, let k = RealPositions.key(t), let l = TripLines.line(routeId) else { return }
        lock.lock(); defer { lock.unlock() }
        if lines[k] == l { return }
        if lines[k] == nil { order.append(k) }
        lines[k] = l
        if order.count > Self.cap {
            let drop = order.prefix(order.count - Self.cap * 3 / 4)
            for d in drop { lines[d] = nil }
            order.removeFirst(drop.count)
        }
    }

    /// The line of an OVapi trip key; nil: not learned.
    func line(ofKey k: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return lines[k]
    }

    /// (tests) Forgets everything.
    func reset() {
        lock.lock(); defer { lock.unlock() }
        lines = [:]
        order = []
    }
}
