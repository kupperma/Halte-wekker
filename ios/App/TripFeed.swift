import Foundation

/// (power P4 review, PLAN 3.1; D4, D21, D29) The fetch flow behind `TripUpdatesStore`, without UIKit or the network, so it
/// is tested with made-up feeds (TripFeedTests): which feed is kept (the relay's answer for the lines asked lately, or
/// OVapi's whole feed), when an ask fetches (`TripLines.next`: an ask waits for a fetch on its way, then fetches its own
/// when that one didn't answer its buses), the relay first and OVapi's whole feed in the same fetch whenever the relay's
/// answer is missing, fails, is not a feed, is too old or doesn't answer an asked bus as the whole feed would
/// (`TripLines.answers`), and which asked buses the kept feed answers, each on its own (`answered`). The store reads the
/// times from `kept` with exactly the code that reads the whole feed (`TripUpdates.parse`). The relay is asked by its line
/// key only (`TripLines.url`): never a trip, a stop or a place.
@MainActor
final class TripFeed {
    /// One HTTP answer: its status, its body, its Date header (nil: none).
    struct Answer: Sendable {
        let status: Int
        let body: Data
        let date: String?
    }

    /// What one request asks: the relay for the lines in its URL (`TripLines.url`), or OVapi's whole feed.
    enum Source: Equatable, Sendable {
        case relay(URL)
        case whole
    }

    /// One request; nil: no answer (no network, or its time limit passed). The store's goes through URLSession and is
    /// counted in Battery & data.
    typealias Get = @Sendable (Source) async -> Answer?

    /// s: the most one ask waits on relay asks: the fetch on its way (for other lines), then its own. The ride's and the
    /// dock's bounds grow by this, so the whole feed after them keeps the time it always had.
    nonisolated static let relayWaits: TimeInterval = 2 * TripLines.relayWait

    private let relay: String
    private let get: Get
    private let clock: @Sendable () -> Date
    private let routeOf: @Sendable (String) -> String?
    private let logNet: @MainActor (String) -> Void

    /// (travel S5, live-3) The last good feed with when it came in: a failed fetch keeps it (`TripUpdatesKeep`).
    private(set) var kept = TripUpdatesKeep.Kept()
    /// What `kept` holds: nil, OVapi's whole feed (it answers every ask); else the relay's answer, asked with this key
    /// (`TripLines.covers`), and what is in it (`held`: `TripLines.answers`).
    private(set) var keptLines: String?
    private(set) var held: TripLines.Held?
    private(set) var fetchedAt: Date = .distantPast
    private(set) var failures = 0
    /// (tests) Asks waiting for a fetch that another ask started.
    private(set) var joining = 0
    private var fetching: Task<Got, Never>?
    /// The asks of the last `TripLines.wantFor` by Transitous trip id, with the line learned with each
    /// (`TripLines.lineSet`): the dock's and the ride's asks share one relay ask.
    private var asked: [String: TripLines.Ask] = [:]
    /// The relay is not asked before this (s since 1970, `TripLines.after`'s pause; nil: never paused).
    private var relayPausedUntil: Double?
    /// The newest feed header time read from either source (s since 1970), for `TripLines.fresh`.
    private var newest: Double?
    /// Asked lines the whole feed had nothing of (line -> when): the relay's "not in it" is believed `TripLines.absentFor`.
    private var absent: [String: Double] = [:]
    /// Lines whose asked bus the whole feed files under another route id (line -> when): their asks count as lines not
    /// known (the whole feed) for `TripLines.unsureFor` (`TripLines.route`).
    private var unsure: [String: Double] = [:]
    private var lastWay = ""                            // the relay/whole-feed line last logged

    /// `relay`: the relay's base URL; `get`: one request; `routeOf`: the Transitous routeId learned with a Transitous trip
    /// (`TripRoutes`); `logNet`: the net log.
    init(relay: String, get: @escaping Get, clock: @escaping @Sendable () -> Date = { Date() },
         routeOf: @escaping @Sendable (String) -> String?, logNet: @escaping @MainActor (String) -> Void = { _ in }) {
        self.relay = relay
        self.get = get
        self.clock = clock
        self.routeOf = routeOf
        self.logNet = logNet
    }

    /// What one fetch brought: the feed (nil: none came), what it holds, and why it is the relay's or the whole.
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

    /// The asked buses as `TripLines` takes them (each one's OVapi trip key and line), by Transitous trip id. `record`:
    /// each ask is noted for `TripLines.lineSet` (the dock's and the ride's asks; the core's copy reads only). A trip that
    /// is not OVapi's is left out; a line that is unsure has no line (`TripLines.route`: the whole feed).
    func wants(_ tripIds: [String], record: Bool) -> [TripLines.Want] {
        let now: Double = clock().timeIntervalSince1970
        var out: [TripLines.Want] = []
        for id in tripIds {
            guard let t = RealPositions.key(id) else { continue }
            let r: String? = TripLines.route(routeOf(id), unsure: unsure, now: now)
            if record { asked[id] = TripLines.Ask(trip: id, route: r, at: now) }
            out.append(TripLines.Want(trip: t, line: TripLines.line(r)))
        }
        return out
    }

    /// The kept feed answers this asked bus exactly as the whole feed would (`TripLines.answered`): its line is one the
    /// kept answer was asked for, and it is in it, or its line is seen there, or lately missing from the whole feed too.
    /// The whole feed answers every bus.
    func answers(_ w: TripLines.Want) -> Bool {
        TripLines.answered(keptLines: keptLines, held: held, want: [w], absent: absent, now: clock().timeIntervalSince1970)
    }

    /// The kept feed answers every one of `want`.
    func covers(_ want: [TripLines.Want]) -> Bool {
        want.allSatisfy { answers($0) }
    }

    /// (review, ios-safety-1) The OVapi trip keys of `want` that the kept feed answers, each bus on its own: a kept answer
    /// that lacks one asked bus (a new line, a fetch that failed) still answers the others, as the whole feed kept through
    /// a failed fetch did before P4 (SPEC 4.11 keep-last-good).
    func answered(_ want: [TripLines.Want]) -> Set<String> {
        Set(want.filter { answers($0) }.map(\.trip))
    }

    /// The feed, fetched again once it's `TripUpdates.every` old (after failures: 1, 2, 4… minutes, at most 10). (travel
    /// S5, live-3) A failed fetch keeps the last good feed with its own `asOf` (`TripUpdatesKeep.keep`). (power P2, 1.3)
    /// `pace`: the dock's and the watch's own wait (`TripUpdatesPace`), never shorter than the above; the ride's arrival
    /// ask (an alarm input) passes none: exactly as before. (review) After a failed fetch the pace waits no longer than the
    /// kept good feed stays live (`TripRetry`). (power P4) A kept relay answer that doesn't answer `want` (other lines, or
    /// a bus not in it) is no feed for it: fetched now, as the back-off allows (`TripLines.next`). (P4 review, ios-correct-1)
    /// An ask waits for the fetch on its way, then decides again with what it brought: a fetch for other lines is followed
    /// by one of its own (or by the one another ask started meanwhile, which holds its lines), never by no feed at all.
    func fetchIfDue(_ want: [TripLines.Want], pace: TimeInterval = 0) async {
        for _ in 0..<4 {    // at most: the fetch on its way, the one after it, then its own (a bound, never reached)
            let now: Date = clock()
            asked = asked.filter { now.timeIntervalSince1970 - $0.value.at <= TripLines.wantFor }
            let backoff: TimeInterval = failures == 0 ? TripUpdates.every : min(600, TripUpdates.every * pow(2, Double(failures - 1)))
            let keptAge: TimeInterval? = kept.asOf.map { fetchedAt.timeIntervalSince($0) }
            let wait: TimeInterval = TripRetry.wait(backoff: backoff, pace: pace, failed: failures > 0, keptAge: keptAge)
            let next: TripLines.Next = TripLines.next(covered: covers(want), failures: failures, since: now.timeIntervalSince(fetchedAt),
                                                      wait: wait, backoff: backoff, inFlight: fetching != nil)
            switch next {
            case .read:
                return
            case .join:
                guard let f = fetching else { continue }
                joining += 1
                let got: Got = await f.value
                joining -= 1
                if fetching == f { stored(got) }    // the ask that started it may not be back yet: stored once
            case .fetch:
                let task: Task<Got, Never> = fetchTask(want)
                fetching = task
                let got: Got = await task.value
                if fetching == task { stored(got) }     // once, by the first ask back
                return
            }
        }
    }

    /// One fetch: the relay's answer for the lines asked lately (`TripLines.lineSet`) when it may be asked
    /// (`TripLines.useRelay`), else (or when it isn't good: `TripLines.after`, `TripLines.answered`) OVapi's whole feed, as
    /// before, in the same fetch.
    private func fetchTask(_ want: [TripLines.Want]) -> Task<Got, Never> {
        let get: Get = self.get
        let clock: @Sendable () -> Date = self.clock
        let now: Double = clock().timeIntervalSince1970
        let key: String? = TripLines.lineSet(Array(asked.values), now: now)
        let useRelay: Bool = TripLines.useRelay(key: key, pausedUntil: relayPausedUntil, now: now)
        let url: URL? = useRelay ? TripLines.url(relay: relay, key: key) : nil
        let newestSeen: Double? = newest
        let absentNow: [String: Double] = absent
        return Task<Got, Never> {
            var got = Got()
            got.why = key == nil ? .noKey : .paused
            if let url, let key {
                got.lines = key.split(separator: ",").count
                let a: Answer? = await get(.relay(url))
                let status: Int = a?.status ?? -1
                let d: Data = a?.body ?? Data()
                let wf: Bool = status == 200 && TripLines.wellFormed(d)
                let ts: Double? = wf ? TripLines.headerTime(d) : nil
                let servedAt: Double = TripLines.httpDate(a?.date) ?? clock().timeIntervalSince1970
                let fresh: Bool = TripLines.fresh(feedTs: ts, servedAt: servedAt, newestSeen: newestSeen)
                let after: TripLines.After = TripLines.after(status: status, wellFormed: wf, fresh: fresh)
                got.pause = after.pause
                got.why = status != 200 ? .status(status) : !wf ? .notFeed : !fresh ? .old : .relay
                if after.use {
                    let scan: TripLines.Scan = await Task.detached(priority: .utility) { TripLines.scan(d) }.value
                    let h = TripLines.Held(seen: scan.lines, trips: Set(scan.trips.keys))
                    if TripLines.answered(keptLines: key, held: h, want: want, absent: absentNow, now: clock().timeIntervalSince1970) {
                        got.data = d
                        got.keptLines = key
                        got.held = h
                        got.timestamp = ts
                        return got
                    }
                    got.why = .notSeen
                }
            }
            guard let a = await get(.whole), a.status == 200, !a.body.isEmpty, a.body.count < 32 << 20 else { return got }
            let d: Data = a.body
            got.data = d
            got.timestamp = TripLines.headerTime(d)
            // the relay's answer missed an asked bus and its line: which of those lines the whole feed has nothing of
            // (believed a while), and which it files their bus under another route id (the whole feed for an hour)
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
        fetchedAt = clock()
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
        for l in got.unsure { unsure[l] = now }
        absent = absent.filter { now - $0.value <= TripLines.absentFor && now >= $0.value - 1 }
        unsure = unsure.filter { now - $0.value < TripLines.unsureFor }
        // (D29, as Android) one net-log line when the way changes (counts and reasons only: no line, trip or place), and
        // none of its own for a pause that went well: the failure that started the pause is the line
        let way: String = TripLines.logLine(got.why, lines: got.lines, ok: got.data != nil)
        if way != lastWay, !(got.why == .paused && got.data != nil) {
            lastWay = way
            logNet(way)
        }
    }
}
