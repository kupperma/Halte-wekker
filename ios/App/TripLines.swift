import Foundation

/// (power P4, 3.1; DECISIONS D4, D21; Android `TripLines`, docs/trip-lines-vectors.json) OVapi's bus times for a few lines
/// only, through the app's own relay (`/ov/v1/tripupdates?lines=…`, relay/ov-lines.js): a GTFS-Realtime FeedMessage in
/// OVapi's own format (OVapi's header and its time as they came, then only the entities on those lines, byte for byte),
/// so it is read with exactly the code that reads the whole feed (`TripUpdates.parse`, an alarm input). A few KB instead
/// of about 2 MB.
///
/// The app asks by line only (OVapi's route id: what follows "nl-OpenOV_" in a Transitous routeId, learned only from the
/// same Transitous answer as the trip: `TripRoutes`), never by trip, stop or place: the relay learns which lines you
/// watch, nothing more. It takes OVapi's whole feed as before whenever it can't name the lines with certainty
/// (`lineSet`), the relay's answer is missing, fails, is not a feed (`wellFormed`) or is older than the whole feed would
/// be (`fresh`), and (D29, both apps: `answers`) when an asked bus is neither in the answer nor its line seen there.
/// Plain values (tested: TripLinesTests, against the shared vectors).
enum TripLines {
    /// The relay's route and its one parameter.
    static let path = "/ov/v1/tripupdates"
    static let param = "lines"
    /// The most lines one ask names (the relay's own limit); more: the whole feed.
    static let maxLines = 8
    /// s: a line asked for stays in the asks this long (so the dock's and the ride's asks share one relay ask).
    static let wantFor: TimeInterval = 600
    /// s: a relay answer's header time may be this old when the relay sent it…
    static let maxAge: TimeInterval = 120
    /// s: …and this far ahead of the relay's clock.
    static let ahead: TimeInterval = 60
    /// s: after a 400, 404, 410, 429 or 501 (no such route on today's relay, not set up, its day spent): the whole feed
    /// alone this long.
    static let pauseGone: TimeInterval = 21_600
    /// s: after any other failure (no answer, 5xx, not a feed, too old).
    static let pauseFail: TimeInterval = 600
    /// s: the relay ask's own time limit, so the whole feed still has time after it (in the same ask).
    static let relayWait: TimeInterval = 4

    private static let openOV = "nl-OpenOV_"
    private static let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._:-")

    /// Transitous's routeId → the OVapi route id the relay filters by: the text after the first "nl-OpenOV_", when it is
    /// 1 to 40 of A-Z a-z 0-9 . _ : - ; else nil (not an OVapi line, or not one the app can name).
    static func line(_ routeId: String?) -> String? {
        guard let r = routeId, let at = r.range(of: openOV) else { return nil }
        let k = String(r[at.upperBound...])
        guard !k.isEmpty, k.unicodeScalars.count <= 40, k.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return k
    }

    /// One ask of the feed: a Transitous trip, the routeId learned with that very trip (nil: none), when it asked.
    struct Ask: Equatable, Sendable {
        let trip: String
        let route: String?
        let at: Double
    }

    /// The key the relay is asked with ("7001,7002"); nil: ask OVapi's whole feed. Only asks of the last `wantFor` count
    /// (one from a little in the future too); a trip that is not OVapi's (`RealPositions.key`) never reads this feed and is
    /// left out. Any counted OVapi ask without a line: nil. Else its lines once each, sorted by their characters (byte
    /// order), joined by ","; none, or more than `maxLines`: nil.
    static func lineSet(_ asks: [Ask], now: Double) -> String? {
        var lines = Set<String>()
        for a in asks {
            if now - a.at > wantFor { continue }
            if RealPositions.key(a.trip) == nil { continue }
            guard let l = line(a.route) else { return nil }
            lines.insert(l)
        }
        guard !lines.isEmpty, lines.count <= maxLines else { return nil }
        return lines.sorted { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }.joined(separator: ",")
    }

    /// The feed kept (asked with `keptLines`; nil: OVapi's whole feed) can answer an ask for `need` (nil: not known). An
    /// ask it does not cover is fetched at once (a relay answer is a few KB), unless the last fetch failed and its
    /// back-off is not over.
    static func covers(keptLines: String?, need: String?) -> Bool {
        guard let k = keptLines else { return true }
        guard let n = need else { return false }
        return k.split(separator: ",", omittingEmptySubsequences: false).contains { $0 == n }
    }

    /// A relay answer is not older than the whole feed would be: its header time `feedTs` (nil: none), when the relay
    /// sent it (`servedAt`: its Date header, else the phone's clock when it came), the newest header time read from either
    /// feed (`newestSeen`, nil: none yet).
    static func fresh(feedTs: Double?, servedAt: Double, newestSeen: Double?) -> Bool {
        guard let t = feedTs else { return false }
        if servedAt - t > maxAge || t - servedAt > ahead { return false }
        return newestSeen.map { t >= $0 } ?? true
    }

    /// The answer is a FeedMessage the whole feed's parse can read: every top-level field reads exactly to the end (a
    /// field number of 1 or more; wire types 0, 1, 2 or 5 only; each length within the bytes), and a header (field 1)
    /// whose own fields read to its end holds a timestamp (field 3, a varint above 0 and below 2^40).
    static func wellFormed(_ data: Data) -> Bool {
        data.withUnsafeBytes { raw -> Bool in
            var hasTs = false
            var i = 0
            while i < raw.count {
                guard let key = varint(raw, i, raw.count) else { return false }
                i = key.next
                let f = key.value >> 3, w = key.value & 7
                guard f > 0 else { return false }
                if w == 2 {
                    guard let n = varint(raw, i, raw.count), n.value <= UInt64(raw.count - n.next) else { return false }
                    let e = n.next + Int(n.value)
                    if f == 1 { hasTs = header(raw, n.next, e) || hasTs }
                    i = e
                } else {
                    guard let j = skip(raw, i, raw.count, w) else { return false }
                    i = j
                }
            }
            return hasTs
        }
    }

    private static func header(_ raw: UnsafeRawBufferPointer, _ s: Int, _ e: Int) -> Bool {
        var ts = false
        var i = s
        while i < e {
            guard let key = varint(raw, i, e) else { return false }
            i = key.next
            let f = key.value >> 3, w = key.value & 7
            guard f > 0 else { return false }
            if f == 3, w == 0 {
                guard let v = varint(raw, i, e) else { return false }
                i = v.next
                if v.value > 0, v.value < 1 << 40 { ts = true }
            } else {
                guard let j = skip(raw, i, e, w) else { return false }
                i = j
            }
        }
        return ts
    }

    private static func varint(_ raw: UnsafeRawBufferPointer, _ start: Int, _ end: Int) -> (value: UInt64, next: Int)? {
        var r: UInt64 = 0, shift: UInt64 = 0
        var i = start
        while i < end, shift < 64 {
            let c = raw[i]; i += 1
            r |= UInt64(c & 0x7f) << shift
            if c < 0x80 { return (r, i) }
            shift += 7
        }
        return nil
    }

    private static func skip(_ raw: UnsafeRawBufferPointer, _ i: Int, _ end: Int, _ w: UInt64) -> Int? {
        switch w {
        case 0: return varint(raw, i, end)?.next
        case 1: return end - i >= 8 ? i + 8 : nil
        case 5: return end - i >= 4 ? i + 4 : nil
        case 2:
            guard let n = varint(raw, i, end), n.value <= UInt64(end - n.next) else { return nil }
            return n.next + Int(n.value)
        default: return nil
        }
    }

    /// What one relay ask leads to: use its answer, or OVapi's whole feed now and for `pause` s.
    struct After: Equatable, Sendable {
        let use: Bool
        let pause: Double
    }

    private static let gone: Set<Int> = [400, 404, 410, 429, 501]

    /// `status`: the HTTP status (-1: no answer, or its time limit passed). 200, well formed and fresh: use it. 400, 404,
    /// 410, 429 or 501: the whole feed now, and for `pauseGone`. Anything else: the whole feed now, and for `pauseFail`.
    static func after(status: Int, wellFormed: Bool, fresh: Bool) -> After {
        if status == 200, wellFormed, fresh { return After(use: true, pause: 0) }
        if gone.contains(status) { return After(use: false, pause: pauseGone) }
        return After(use: false, pause: pauseFail)
    }

    /// This fetch asks the relay first: a key, and no pause on (`pausedUntil`, nil: never paused).
    static func useRelay(key: String?, pausedUntil: Double?, now: Double) -> Bool {
        key != nil && (pausedUntil.map { now >= $0 } ?? true)
    }

    /// The relay's URL for a key ("7001,7002"); nil: no key.
    static func url(relay: String, key: String?) -> URL? {
        guard let k = key, !k.isEmpty else { return nil }
        return URL(string: relay + path + "?" + param + "=" + k)
    }

    /// (power P4 review, iPhone host; Android `fetchNow`) What one ask does about the feed: read the one kept, wait for the
    /// fetch on its way (`join`, then decide again with what it brought), or fetch.
    enum Next: Equatable, Sendable {
        case read, join, fetch
    }

    /// `covered`: the kept feed answers every asked bus (`covers` and `answers`; nothing kept counts as covered, as the
    /// whole feed); `failures`: fetches failed in a row; `since`: s since the last fetch came back; `wait`: the ask's own
    /// wait (`TripRetry.wait`: its pace and the failure back-off); `backoff`: the failure back-off alone; `inFlight`: a fetch
    /// is on its way. Covered: due once `wait` has passed, as before P4. Not covered (a kept relay answer for other lines,
    /// or one that lacks the bus): due at once (a few KB), unless the last fetch failed and `backoff` is not over. A due ask
    /// waits for a fetch on its way before it starts its own (the whole feed it may bring answers every bus).
    static func next(covered: Bool, failures: Int, since: Double, wait: Double, backoff: Double, inFlight: Bool) -> Next {
        let due: Bool = covered ? since >= wait : (failures == 0 || since >= backoff)
        guard due else { return .read }
        return inFlight ? .join : .fetch
    }

    // MARK: (D29, both apps) a relay answer answers a bus exactly as the whole feed would

    /// s: an asked bus's line not in the whole feed either (`absent`): the relay's "not in it" is believed this long.
    static let absentFor: TimeInterval = 300
    /// s: a line whose asked bus the whole feed files under another route id (`unsure`) counts as a line not known (the
    /// whole feed) this long (`route`).
    static let unsureFor: TimeInterval = 3600

    /// The routeId learned with a trip (nil: none) as the asks use it (`lineSet`, `line`): nil while its line is unsure
    /// (`unsure`: line -> when, less than `unsureFor` ago, or marked ahead of `now`), so the ask takes OVapi's whole feed;
    /// else as it is.
    static func route(_ learned: String?, unsure: [String: Double], now: Double) -> String? {
        guard let r = learned else { return nil }
        guard let l = line(r), let at = unsure[l] else { return r }
        return now - at < unsureFor ? nil : r
    }

    /// What a kept relay answer holds: the lines seen in it and the trips in it (OVapi trip keys).
    struct Held: Equatable, Sendable {
        var seen: Set<String>
        var trips: Set<String>
    }

    /// One asked bus: its OVapi trip key and its line (nil: not known).
    struct Want: Hashable, Sendable {
        let trip: String
        let line: String?
    }

    /// The kept answer answers `want` exactly as the whole feed would (with `covers` for its lines): the whole feed (`held`
    /// nil) answers everything; a relay answer a bus that is in it, or whose line is seen in it (other buses of that line
    /// are there: a bus missing from it is missing from the whole feed too), or whose line was found missing from the
    /// whole feed within `absentFor` (`absent`: line -> when). Otherwise the whole feed: a bus OVapi files under another
    /// route id than Transitous's would be lost here, and the alarm reads this feed.
    static func answers(_ held: Held?, want: [Want], absent: [String: Double], now: Double) -> Bool {
        guard let h = held else { return true }
        for w in want {
            guard let l = w.line else { return false }
            if h.trips.contains(w.trip) || h.seen.contains(l) { continue }
            guard let a = absent[l], now - a <= absentFor, now >= a - 1 else { return false }
        }
        return true
    }

    /// The feed kept (asked with `keptLines`, holding `held`; both nil: OVapi's whole feed) answers every one of `want`:
    /// each line is one it was asked for (`covers`) and `answers` (Android `answered`).
    static func answered(keptLines: String?, held: Held?, want: [Want], absent: [String: Double], now: Double) -> Bool {
        want.allSatisfy { covers(keptLines: keptLines, need: $0.line) } && answers(held, want: want, absent: absent, now: now)
    }

    /// After a whole feed (`scan` of it): the asked lines it has no entity of, none of their asked buses in it
    /// either (`want`'s line; a bus found there on another line makes its line unsure: `unsure`).
    static func absent(_ want: [Want], scan: Scan) -> Set<String> {
        var out = Set<String>()
        for w in want {
            guard let l = w.line, !scan.lines.contains(l), scan.trips[w.trip] == nil else { continue }
            out.insert(l)
        }
        return out.subtracting(unsure(want, scan: scan))
    }

    /// After a whole feed: the asked lines whose asked bus is in it on another route id (or none): the relay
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

    /// Why one fetch took the whole feed (or none: the relay's answer is the feed), for the field log.
    enum Why: Equatable, Sendable {
        case relay                  // the relay's answer is the feed
        case noKey                  // a line not known for sure, none, or more than `maxLines` (`lineSet`)
        case paused                 // the relay failed a while ago (`after`'s pause)
        case status(Int)            // the relay said no (-1: no answer, or its time limit passed)
        case notFeed                // a 200 that is not a feed (`wellFormed`)
        case old                    // a 200 older than the whole feed would be (`fresh`)
        case notSeen                // an asked bus and its line not in the relay's answer (`answers`)
        case unsure                 // ...and the whole feed has that bus under another line id
    }

    /// The field log's line for where the bus times came from: counts and reasons only (no line, trip or place).
    static func logLine(_ why: Why, lines: Int, ok: Bool) -> String {
        let text: String
        switch why {
        case .relay: return "bus times · from the relay, \(lines) line\(lines == 1 ? "" : "s")" + (ok ? "" : " · failed")
        case .noKey: text = "a line not known"
        case .paused: text = "the relay paused after a failure"
        case .status(let s): text = s < 0 ? "the relay didn't answer" : "the relay said \(s)"
        case .notFeed: text = "the relay's answer is not a feed"
        case .old: text = "the relay's answer is too old"
        case .notSeen: text = "a bus and its line not in the relay's answer"
        case .unsure: text = "a bus under another line id"
        }
        return "bus times · the whole feed (\(text))" + (ok ? "" : " · failed")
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

/// (power P4, 3.1; Android `TripRoutes`) Which line each trip is on, learned only where Transitous names both in the same
/// answer (a plan's leg, a board's departure, a trip, the map's trips when they say): `TripLines.Ask.route`. A trip never
/// learned has no line, and its ask goes to OVapi's whole feed. Bounded (the oldest go first); in memory only (a new start
/// learns again from the next plan, board or trip).
final class TripRoutes: @unchecked Sendable {
    static let shared = TripRoutes()
    static let cap = 4000

    private let lock = NSLock()
    private var routes: [String: String] = [:]      // Transitous trip id -> its Transitous routeId
    private var order: [String] = []

    /// From one Transitous object: its `tripId` and its `routeId` (either may be missing).
    func learn(_ o: [String: Any]) {
        note(tripId: o["tripId"] as? String, routeId: o["routeId"] as? String)
    }

    func note(tripId: String?, routeId: String?) {
        guard let t = tripId, !t.isEmpty, let r = routeId, !r.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        if routes[t] == r { return }
        if routes[t] == nil { order.append(t) }
        routes[t] = r
        if order.count > Self.cap {
            let drop = order.prefix(order.count - Self.cap * 3 / 4)
            for d in drop { routes[d] = nil }
            order.removeFirst(drop.count)
        }
    }

    /// The routeId learned with this Transitous trip; nil: none.
    func of(_ tripId: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return routes[tripId]
    }

    /// (tests) Forgets everything.
    func clear() {
        lock.lock(); defer { lock.unlock() }
        routes = [:]
        order = []
    }
}
