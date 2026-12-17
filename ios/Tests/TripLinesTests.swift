import XCTest

/// A tiny protobuf writer for trip-update feeds (made-up ids and times only; TripFeedTests uses it too).
enum FeedPB {
    static func varint(_ v: UInt64) -> [UInt8] {
        var v = v, out: [UInt8] = []
        repeat {
            var b = UInt8(v & 0x7f); v >>= 7
            if v != 0 { b |= 0x80 }
            out.append(b)
        } while v != 0
        return out
    }
    static func key(_ n: UInt64, _ wire: UInt64) -> [UInt8] { varint(n << 3 | wire) }
    static func uint(_ n: UInt64, _ v: UInt64) -> [UInt8] { key(n, 0) + varint(v) }
    static func bytes(_ n: UInt64, _ b: [UInt8]) -> [UInt8] { key(n, 2) + varint(UInt64(b.count)) + b }
    static func string(_ n: UInt64, _ s: String) -> [UInt8] { bytes(n, Array(s.utf8)) }

    static func header(ts: UInt64) -> [UInt8] {
        bytes(1, string(1, "1.0") + uint(2, 0) + uint(3, ts) + bytes(1000, uint(1, 7) + uint(2, 60)))
    }

    /// A FeedEntity with a TripUpdate: `trip` on `route` (nil: none), one stop `stop` with a delay and a time.
    static func entity(trip: String, route: String?, stop: String, delay: Int, time: UInt64) -> [UInt8] {
        var td = string(1, trip) + string(2, "10:00:00") + string(3, "20260101") + uint(4, 0)
        if let route { td += string(5, route) }
        td += uint(6, 0) + bytes(1003, [])
        let ev = uint(1, UInt64(bitPattern: Int64(delay))) + uint(2, time)
        let stu = uint(1, 3) + bytes(2, ev) + bytes(3, ev) + string(4, stop)
        let tu = bytes(1, td) + bytes(2, stu)
        return bytes(2, string(1, "2026-01-01:OP:1:\(trip)") + bytes(3, tu))
    }
}

/// (power P4, 3.1; D4, D21) The bus times for a few lines through the relay (`TripLines`), with made-up ids and times:
/// the iPhone's own cases next to the shared vectors (TripLinesVectorTests), and (iPhone) when a relay answer answers a
/// bus exactly as the whole feed would. The relay's answer is the whole feed's header and only some of its entities, byte
/// for byte: `TripUpdates.parse` reads an asked bus from it exactly as from the whole feed.
final class TripLinesTests: XCTestCase {
    private let t0: Double = 1_800_000_000

    private func feed(_ ts: UInt64, _ entities: [[UInt8]]) -> Data { Data(FeedPB.header(ts: ts) + entities.flatMap { $0 }) }

    // MARK: the shared rule, a few cases of its own

    func test_lineKey() {
        XCTAssertEqual(TripLines.line("nl-OpenOV_100001"), "100001")
        XCTAssertEqual(TripLines.line("nl-OpenOV_OP:9"), "OP:9")
        XCTAssertNil(TripLines.line(nil))
        XCTAssertNil(TripLines.line(""))
        XCTAssertNil(TripLines.line("nl-OpenOV_"))
        XCTAssertNil(TripLines.line("de-OTHER_100001"), "not an OpenOV line: OVapi's feed doesn't have it")
        XCTAssertNil(TripLines.line("nl-OpenOV_1,2"), "a comma would split the ask")
        XCTAssertNil(TripLines.line("nl-OpenOV_1 2"))
        XCTAssertNil(TripLines.line("nl-OpenOV_1é"))
        XCTAssertNil(TripLines.line("nl-OpenOV_" + String(repeating: "1", count: 41)))
        XCTAssertEqual(TripLines.line("nl-OpenOV_" + String(repeating: "1", count: 40))?.count, 40)
    }

    func test_lineSetAndUrl() {
        let now = t0
        func ask(_ trip: String, _ route: String?, _ ago: Double = 0) -> TripLines.Ask {
            TripLines.Ask(trip: "20260101_10:00_nl-OpenOV_\(trip)", route: route, at: now - ago)
        }
        XCTAssertEqual(TripLines.lineSet([ask("9002", "nl-OpenOV_200002"), ask("9001", "nl-OpenOV_100001")], now: now), "100001,200002")
        XCTAssertNil(TripLines.lineSet([ask("9001", "nl-OpenOV_100001"), ask("9002", nil, 30)], now: now),
                     "a bus whose line is not known, asked lately: the whole feed")
        XCTAssertEqual(TripLines.lineSet([ask("9001", "nl-OpenOV_100001"), ask("9002", nil, TripLines.wantFor + 1)], now: now), "100001")
        XCTAssertNil(TripLines.lineSet([], now: now))
        let key = TripLines.lineSet([ask("9001", "nl-OpenOV_100001"), ask("9002", "nl-OpenOV_200002")], now: now)
        XCTAssertEqual(TripLines.url(relay: "https://relay.invalid", key: key)?.absoluteString,
                       "https://relay.invalid/ov/v1/tripupdates?lines=100001,200002")
        XCTAssertNil(TripLines.url(relay: "https://relay.invalid", key: nil))
        XCTAssertTrue(TripLines.covers(keptLines: key, need: "200002"))
        XCTAssertFalse(TripLines.covers(keptLines: key, need: "00002"))
        XCTAssertTrue(TripLines.covers(keptLines: nil, need: nil), "the whole feed answers every ask")
    }

    func test_afterAndPause() {
        XCTAssertEqual(TripLines.after(status: 200, wellFormed: true, fresh: true), TripLines.After(use: true, pause: 0))
        XCTAssertEqual(TripLines.after(status: 404, wellFormed: false, fresh: false).pause, TripLines.pauseGone,
                       "a relay without the route: the whole feed for hours")
        XCTAssertEqual(TripLines.after(status: -1, wellFormed: false, fresh: false).pause, TripLines.pauseFail)
        XCTAssertEqual(TripLines.after(status: 200, wellFormed: true, fresh: false), TripLines.After(use: false, pause: TripLines.pauseFail))
        XCTAssertLessThanOrEqual(TripLines.relayWait, 5, "a failed relay ask holds the whole feed back no more than this")
        XCTAssertTrue(TripLines.useRelay(key: "100001", pausedUntil: nil, now: t0))
        XCTAssertFalse(TripLines.useRelay(key: "100001", pausedUntil: t0 + 1, now: t0))
        XCTAssertFalse(TripLines.useRelay(key: nil, pausedUntil: nil, now: t0))
    }

    /// Today's relay has no such route: its fall-through answers a text page with a 200, which is not a feed (the pause and
    /// the whole feed in the same ask: TripFeedTests.test_oldRelayText_pausesAndTakesTheWholeFeed).
    func test_oldRelayTextIsNotAFeed() {
        XCTAssertFalse(TripLines.wellFormed(Data("Haltewekker relay is running.".utf8)))
        XCTAssertFalse(TripLines.wellFormed(Data()))
        let e1 = FeedPB.entity(trip: "9001", route: "100001", stop: "s1", delay: 60, time: 1_800_000_600)
        XCTAssertTrue(TripLines.wellFormed(feed(1_800_000_000, [e1])))
        XCTAssertTrue(TripLines.wellFormed(feed(1_800_000_000, [])), "a line with no bus running now")
        XCTAssertFalse(TripLines.wellFormed(Data(e1)), "entities without a header")
    }

    func test_fresh() {
        XCTAssertTrue(TripLines.fresh(feedTs: t0, servedAt: t0 + TripLines.maxAge, newestSeen: nil))
        XCTAssertFalse(TripLines.fresh(feedTs: t0, servedAt: t0 + TripLines.maxAge + 1, newestSeen: nil))
        XCTAssertFalse(TripLines.fresh(feedTs: nil, servedAt: t0, newestSeen: nil))
        XCTAssertFalse(TripLines.fresh(feedTs: t0, servedAt: t0 + 30, newestSeen: t0 + 1), "older than a feed already read")
        XCTAssertTrue(TripLines.fresh(feedTs: t0, servedAt: t0 + 30, newestSeen: t0))
    }

    /// (P4 review, iPhone host; Android `fetchNow`) When an ask fetches: a covered ask at its own wait, as before P4; an
    /// ask the kept relay answer doesn't answer at once (unless a failure's back-off holds); a due ask waits for a fetch on
    /// its way first, then decides again (TripFeedTests drives the flow).
    func test_next() {
        typealias N = TripLines.Next
        XCTAssertEqual(TripLines.next(covered: true, failures: 0, since: 60, wait: 60, backoff: 60, inFlight: false), N.fetch)
        XCTAssertEqual(TripLines.next(covered: true, failures: 0, since: 59, wait: 60, backoff: 60, inFlight: false), N.read)
        XCTAssertEqual(TripLines.next(covered: true, failures: 0, since: 100, wait: 180, backoff: 60, inFlight: false), N.read,
                       "the dock's pace")
        XCTAssertEqual(TripLines.next(covered: false, failures: 0, since: 0, wait: 180, backoff: 60, inFlight: false), N.fetch,
                       "a kept answer for other lines: at once")
        XCTAssertEqual(TripLines.next(covered: false, failures: 1, since: 30, wait: 180, backoff: 60, inFlight: false), N.read,
                       "a failure's back-off holds")
        XCTAssertEqual(TripLines.next(covered: false, failures: 1, since: 60, wait: 180, backoff: 60, inFlight: false), N.fetch)
        XCTAssertEqual(TripLines.next(covered: true, failures: 0, since: 60, wait: 60, backoff: 60, inFlight: true), N.join)
        XCTAssertEqual(TripLines.next(covered: false, failures: 0, since: 0, wait: 60, backoff: 60, inFlight: true), N.join,
                       "waits for the fetch on its way, then decides again")
        XCTAssertEqual(TripLines.next(covered: false, failures: 2, since: 10, wait: 120, backoff: 120, inFlight: true), N.read)
        XCTAssertEqual(TripLines.next(covered: true, failures: 0, since: 10, wait: 60, backoff: 60, inFlight: true), N.read,
                       "the kept feed is new enough: no wait")
        // a kept relay answer of the right line that lacks the bus, nor its line seen: at once (as Android's fetchNow)
        let h = TripLines.Held(seen: ["7002"], trips: ["900002"])
        let notThere: Bool = TripLines.answered(keptLines: "7001,7002", held: h, want: [TripLines.Want(trip: "900001", line: "7001")],
                                                absent: [:], now: 0)
        XCTAssertFalse(notThere)
        XCTAssertEqual(TripLines.next(covered: notThere, failures: 0, since: 5, wait: 180, backoff: 60, inFlight: false), N.fetch)
        XCTAssertTrue(TripLines.answered(keptLines: nil, held: nil, want: [TripLines.Want(trip: "900001", line: nil)], absent: [:], now: 0))
    }

    // MARK: (D29) answers a bus as the whole feed would

    func test_answers() {
        let h = TripLines.Held(seen: ["100001"], trips: ["9001"])
        let now = t0
        typealias W = TripLines.Want
        XCTAssertTrue(TripLines.answers(nil, want: [W(trip: "9001", line: nil)], absent: [:], now: now), "the whole feed answers all")
        XCTAssertTrue(TripLines.answers(h, want: [W(trip: "9001", line: "100001")], absent: [:], now: now))
        XCTAssertTrue(TripLines.answers(h, want: [W(trip: "9002", line: "100001")], absent: [:], now: now),
                      "its line is there: a bus missing from it is missing from the whole feed too")
        XCTAssertFalse(TripLines.answers(h, want: [W(trip: "9003", line: "200002")], absent: [:], now: now),
                       "neither the bus nor its line: maybe filed under another route id")
        XCTAssertTrue(TripLines.answers(h, want: [W(trip: "9003", line: "200002")], absent: ["200002": now - 60], now: now),
                      "its line not in the whole feed either, a minute ago")
        XCTAssertFalse(TripLines.answers(h, want: [W(trip: "9003", line: "200002")],
                                         absent: ["200002": now - TripLines.absentFor - 1], now: now))
        XCTAssertFalse(TripLines.answers(h, want: [W(trip: "9001", line: nil)], absent: [:], now: now), "its line not known")
        XCTAssertFalse(TripLines.answers(h, want: [W(trip: "9001", line: "100001"), W(trip: "9003", line: "200002")],
                                         absent: [:], now: now), "every bus")
        XCTAssertTrue(TripLines.answers(h, want: [], absent: [:], now: now))
    }

    func test_absentAndUnsure() {
        typealias W = TripLines.Want
        let want = [W(trip: "9001", line: "100001"), W(trip: "9002", line: "200002"), W(trip: "9003", line: "300003"),
                    W(trip: "9004", line: nil)]
        let scan = TripLines.Scan(timestamp: t0, lines: ["100001", "400004"], trips: ["9002": "400004"])
        XCTAssertEqual(TripLines.absent(want, scan: scan), ["300003"], "100001 is there; 9002 is there on another line")
        XCTAssertEqual(TripLines.unsure(want, scan: scan), ["200002"])
        let none = TripLines.Scan(timestamp: t0, lines: [], trips: ["9001": ""])
        XCTAssertEqual(TripLines.unsure([W(trip: "9001", line: "100001")], scan: none), ["100001"], "its bus has no route id there")
        XCTAssertEqual(TripLines.absent([W(trip: "9001", line: "100001")], scan: none), [])
    }

    // MARK: reading feeds

    func test_scanAndHeader() {
        let e1 = FeedPB.entity(trip: "9001", route: "100001", stop: "s1", delay: 60, time: 1_800_000_600)
        let e2 = FeedPB.entity(trip: "9002", route: "200002", stop: "s2", delay: 120, time: 1_800_000_700)
        let e3 = FeedPB.entity(trip: "9003", route: nil, stop: "s3", delay: 0, time: 1_800_000_800)
        let d = feed(1_800_000_000, [e1, e2, e3])
        let all = TripLines.scan(d)
        XCTAssertEqual(all.timestamp, 1_800_000_000)
        XCTAssertEqual(all.lines, ["100001", "200002"])
        XCTAssertEqual(all.trips, ["9001": "100001", "9002": "200002", "9003": ""])
        let some = TripLines.scan(d, lines: ["200002"], trips: ["9001"])
        XCTAssertEqual(some.lines, ["200002"])
        XCTAssertEqual(some.trips, ["9001": "100001"])
        XCTAssertEqual(TripLines.headerTime(d), 1_800_000_000)
        let text = Data("Haltewekker relay is running.".utf8)
        XCTAssertNil(TripLines.headerTime(text))
        XCTAssertNil(TripLines.scan(text).timestamp)
        XCTAssertNil(TripLines.scan(Data()).timestamp)
        XCTAssertEqual(TripLines.scan(Data(d.prefix(d.count - 5))).timestamp, 1_800_000_000, "cut short: what was whole is read")
        XCTAssertFalse(TripLines.wellFormed(Data(d.prefix(d.count - 5))), "but it is no feed to use")
    }

    /// The relay's answer (the header and only the asked line's entities, byte for byte) gives the asked bus exactly what
    /// the whole feed gives it: the same parse, the same departure and arrival (an alarm input).
    func test_answerReadsAsTheWholeFeed() {
        let e1 = FeedPB.entity(trip: "9001", route: "100001", stop: "s1", delay: 60, time: 1_800_000_600)
        let e2 = FeedPB.entity(trip: "9002", route: "200002", stop: "s2", delay: 120, time: 1_800_000_700)
        let loose = FeedPB.entity(trip: "9003", route: nil, stop: "s3", delay: 0, time: 1_800_000_800)
        let whole = feed(1_800_000_000, [e1, e2, loose])
        let answer = feed(1_800_000_000, [e1, loose])
        XCTAssertTrue(TripLines.wellFormed(answer))
        let a = TripUpdates.parse(answer, want: ["9001"]), w = TripUpdates.parse(whole, want: ["9001"])
        XCTAssertEqual(a, w)
        XCTAssertEqual(TripUpdates.arrival(a.trips["9001"], stopKey: "s1", scheduled: 1_800_000_540),
                       TripUpdates.arrival(w.trips["9001"], stopKey: "s1", scheduled: 1_800_000_540))
        XCTAssertEqual(TripUpdates.arrival(a.trips["9001"], stopKey: "s1", scheduled: 1_800_000_540), 1_800_000_600)
        XCTAssertNil(TripUpdates.parse(answer, want: ["9002"]).trips["9002"], "another line's bus is not in it")
    }

    func test_httpDate() {
        XCTAssertEqual(TripLines.httpDate("Thu, 01 Jan 2026 00:00:10 GMT"), 1_767_225_610)
        XCTAssertNil(TripLines.httpDate(nil))
        XCTAssertNil(TripLines.httpDate(""))
        XCTAssertNil(TripLines.httpDate("yesterday"))
    }

    /// The log line says where the times came from and why, with counts only: no line, trip or place.
    func test_logLine() {
        XCTAssertEqual(TripLines.logLine(.relay, lines: 2, ok: true), "bus times · from the relay, 2 lines")
        XCTAssertEqual(TripLines.logLine(.relay, lines: 1, ok: true), "bus times · from the relay, 1 line")
        XCTAssertEqual(TripLines.logLine(.noKey, lines: 0, ok: true), "bus times · the whole feed (a line not known)")
        XCTAssertEqual(TripLines.logLine(.paused, lines: 0, ok: false), "bus times · the whole feed (the relay paused after a failure) · failed")
        XCTAssertEqual(TripLines.logLine(.status(404), lines: 1, ok: true), "bus times · the whole feed (the relay said 404)")
        XCTAssertEqual(TripLines.logLine(.status(-1), lines: 1, ok: true), "bus times · the whole feed (the relay didn't answer)")
        XCTAssertEqual(TripLines.logLine(.notFeed, lines: 1, ok: true), "bus times · the whole feed (the relay's answer is not a feed)")
        XCTAssertEqual(TripLines.logLine(.old, lines: 1, ok: true), "bus times · the whole feed (the relay's answer is too old)")
        XCTAssertEqual(TripLines.logLine(.notSeen, lines: 1, ok: true), "bus times · the whole feed (a bus and its line not in the relay's answer)")
        XCTAssertEqual(TripLines.logLine(.unsure, lines: 1, ok: true), "bus times · the whole feed (a bus under another line id)")
    }

    // MARK: each trip's line, learned from Transitous

    func test_tripRoutes() {
        let r = TripRoutes()
        r.learn(["tripId": "20260101_10:00_nl-OpenOV_9001", "routeId": "nl-OpenOV_100001"])
        XCTAssertEqual(r.of("20260101_10:00_nl-OpenOV_9001"), "nl-OpenOV_100001")
        r.learn(["tripId": "20260101_10:00_nl-OpenOV_9003"])
        XCTAssertNil(r.of("20260101_10:00_nl-OpenOV_9003"), "no routeId: not learned (the whole feed)")
        r.note(tripId: "20260101_10:00_nl-OpenOV_9001", routeId: "nl-OpenOV_200002")
        XCTAssertEqual(r.of("20260101_10:00_nl-OpenOV_9001"), "nl-OpenOV_200002", "the newest answer wins")
        r.note(tripId: "", routeId: "nl-OpenOV_200002")
        XCTAssertNil(r.of(""))
        for i in 0..<(TripRoutes.cap + 1) { r.note(tripId: "t\(i)", routeId: "nl-OpenOV_100001") }
        XCTAssertNil(r.of("20260101_10:00_nl-OpenOV_9001"), "the oldest go first")
        XCTAssertEqual(r.of("t\(TripRoutes.cap)"), "nl-OpenOV_100001")
        r.clear()
        XCTAssertNil(r.of("t\(TripRoutes.cap)"))
    }
}
