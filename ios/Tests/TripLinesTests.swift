import XCTest

/// A tiny protobuf writer for trip-update feeds (made-up ids and times only).
private enum FeedPB {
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
/// the line key, the line set, the fallback rule and the age rule, and (iPhone) when a relay answer answers a bus exactly
/// as the whole feed would. The relay's answer is the whole feed's header and only some of its entities, byte for byte:
/// `TripUpdates.parse` reads an asked bus from it exactly as from the whole feed.
final class TripLinesTests: XCTestCase {
    private let t0: Double = 1_800_000_000

    private func feed(_ ts: UInt64, _ entities: [[UInt8]]) -> Data { Data(FeedPB.header(ts: ts) + entities.flatMap { $0 }) }

    // MARK: the line key and the set

    func test_lineKey() {
        XCTAssertEqual(TripLines.line("nl-OpenOV_100001"), "100001")
        XCTAssertEqual(TripLines.line("nl-OpenOV_OP:9"), "OP:9")
        XCTAssertNil(TripLines.line(nil))
        XCTAssertNil(TripLines.line(""))
        XCTAssertNil(TripLines.line("nl-OpenOV_"))
        XCTAssertNil(TripLines.line("de-OTHER_100001"), "not an OpenOV line: OVapi's feed doesn't have it")
        XCTAssertNil(TripLines.line("nl-OpenOV_1,2"), "a comma would split the ask")
        XCTAssertNil(TripLines.line("nl-OpenOV_1 2"))
        XCTAssertNil(TripLines.line("nl-OpenOV_" + String(repeating: "1", count: 41)))
        XCTAssertEqual(TripLines.line("nl-OpenOV_" + String(repeating: "1", count: 40))?.count, 40)
    }

    func test_lineSet() {
        XCTAssertEqual(TripLines.set(["200002", "100001", "200002"]), ["100001", "200002"])
        XCTAssertNil(TripLines.set([]), "nothing asked")
        XCTAssertNil(TripLines.set(["100001", nil]), "one bus's line not known: the whole feed")
        XCTAssertNil(TripLines.set(["1,2"]))
        let eight: [String?] = (1...8).map { "10000\($0)" }
        XCTAssertEqual(TripLines.set(eight)?.count, 8)
        XCTAssertNil(TripLines.set(eight + ["100009"]), "more than the relay takes: the whole feed")
        XCTAssertEqual(TripLines.query(["100001", "200002"]), "lines=100001,200002")
        XCTAssertEqual(TripLines.url(relay: "https://relay.invalid", ["100001"])?.absoluteString,
                       "https://relay.invalid/ov/v1/tripupdates?lines=100001")
        XCTAssertNil(TripLines.url(relay: "https://relay.invalid", []))
    }

    /// Lines asked lately ride along (the most recent first) while the set stays within 8; older ones don't.
    func test_askAddsRecentLines() {
        let now = t0
        let recent: [String: Double] = ["300003": now - 10, "400004": now - 200, "500005": now - TripLines.recentFor - 1]
        XCTAssertEqual(TripLines.ask(["100001"], recent: recent, now: now), ["100001", "300003", "400004"])
        XCTAssertNil(TripLines.ask(nil, recent: recent, now: now))
        let seven: [String] = (1...7).map { "10000\($0)" }
        XCTAssertEqual(TripLines.ask(seven, recent: recent, now: now), (seven + ["300003"]).sorted(), "room for one: the newest")
        let eight: [String] = (1...8).map { "10000\($0)" }
        XCTAssertEqual(TripLines.ask(eight, recent: recent, now: now), eight)
    }

    // MARK: the fallback rule and the age rule

    /// The fallback rule with made-up times: an answer from `ts` 30 s before `now` unless said.
    private func verdict(_ s: Int?, protobuf: Bool = true, bytes: Int = 500, ts: Double? = 1_800_000_000,
                         now: Double = 1_800_000_030, newest: Double? = nil) -> TripLines.Verdict {
        TripLines.verdict(status: s, protobuf: protobuf, bytes: bytes, timestamp: ts, now: now, newest: newest)
    }

    func test_verdict() {
        let ts: Double = 1_800_000_000
        XCTAssertEqual(verdict(200), .use)
        XCTAssertEqual(verdict(nil), .failed, "no answer (offline, a timeout)")
        XCTAssertEqual(verdict(500), .failed)
        XCTAssertEqual(verdict(502), .failed, "the relay couldn't get OVapi's feed")
        XCTAssertEqual(verdict(503), .failed)
        XCTAssertEqual(verdict(404), .notFeed)
        XCTAssertEqual(verdict(400), .notFeed)
        XCTAssertEqual(verdict(429), .notFeed, "the relay's asks of the day are spent")
        XCTAssertEqual(verdict(501), .notFeed, "the relay is not set up for it")
        XCTAssertEqual(verdict(200, protobuf: false), .notFeed, "a relay without the route answers its text page")
        XCTAssertEqual(verdict(200, ts: nil), .notFeed, "no header time: not a feed")
        XCTAssertEqual(verdict(200, bytes: 0), .notFeed)
        XCTAssertEqual(verdict(200, now: ts + TripLines.maxAge), .use)
        XCTAssertEqual(verdict(200, now: ts + TripLines.maxAge + 1), .old)
        XCTAssertEqual(verdict(200, newest: ts + TripLines.maxAge + 1), .old, "older than a feed already seen")
        XCTAssertEqual(verdict(200, newest: ts + 60), .use)
        XCTAssertEqual(verdict(200, newest: ts - 600), .use)
    }

    func test_pause() {
        XCTAssertEqual(TripLines.pause(.use), 0)
        XCTAssertEqual(TripLines.pause(.failed), TripLines.pauseShort)
        XCTAssertEqual(TripLines.pause(.old), TripLines.pauseShort)
        XCTAssertEqual(TripLines.pause(.notFeed), TripLines.pauseLong)
        XCTAssertLessThanOrEqual(TripLines.timeout, 5, "a failed relay ask holds the whole feed back no more than this")
    }

    // MARK: (iPhone) answers a bus as the whole feed would

    func test_covers() {
        let h = TripLines.Held(asked: ["100001", "200002"], seen: ["100001"], trips: ["9001"])
        let now = t0
        typealias W = TripLines.Want
        XCTAssertTrue(TripLines.covers(nil, want: [W(trip: "9001", line: nil)], absent: [:], now: now), "the whole feed answers all")
        XCTAssertTrue(TripLines.covers(h, want: [W(trip: "9001", line: "100001")], absent: [:], now: now))
        XCTAssertTrue(TripLines.covers(h, want: [W(trip: "9002", line: "100001")], absent: [:], now: now),
                      "its line is there: a bus missing from it is missing from the whole feed too")
        XCTAssertFalse(TripLines.covers(h, want: [W(trip: "9003", line: "200002")], absent: [:], now: now),
                       "neither the bus nor its line: maybe filed under another route id")
        XCTAssertTrue(TripLines.covers(h, want: [W(trip: "9003", line: "200002")], absent: ["200002": now - 60], now: now),
                      "its line not in the whole feed either, a minute ago")
        XCTAssertFalse(TripLines.covers(h, want: [W(trip: "9003", line: "200002")],
                                        absent: ["200002": now - TripLines.absentFor - 1], now: now))
        XCTAssertFalse(TripLines.covers(h, want: [W(trip: "9001", line: "300003")], absent: [:], now: now), "not asked for")
        XCTAssertFalse(TripLines.covers(h, want: [W(trip: "9001", line: nil)], absent: [:], now: now), "its line not known")
        XCTAssertFalse(TripLines.covers(h, want: [W(trip: "9001", line: "100001"), W(trip: "9003", line: "200002")],
                                        absent: [:], now: now), "every bus")
        XCTAssertTrue(TripLines.covers(h, want: [], absent: [:], now: now))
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
    }

    /// The relay's answer (the header and only the asked line's entities, byte for byte) gives the asked bus exactly what
    /// the whole feed gives it: the same parse, the same departure and arrival (an alarm input).
    func test_answerReadsAsTheWholeFeed() {
        let e1 = FeedPB.entity(trip: "9001", route: "100001", stop: "s1", delay: 60, time: 1_800_000_600)
        let e2 = FeedPB.entity(trip: "9002", route: "200002", stop: "s2", delay: 120, time: 1_800_000_700)
        let loose = FeedPB.entity(trip: "9003", route: nil, stop: "s3", delay: 0, time: 1_800_000_800)
        let whole = feed(1_800_000_000, [e1, e2, loose])
        let answer = feed(1_800_000_000, [e1, loose])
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
        XCTAssertEqual(TripLines.logLine(verdict: .use, paused: false, notSeen: false, lines: 2, relay: true, ok: true, unsure: false),
                       "bus times · from the relay, 2 lines")
        XCTAssertEqual(TripLines.logLine(verdict: .use, paused: false, notSeen: false, lines: 1, relay: true, ok: true, unsure: false),
                       "bus times · from the relay, 1 line")
        XCTAssertEqual(TripLines.logLine(verdict: nil, paused: false, notSeen: false, lines: 0, relay: false, ok: true, unsure: false),
                       "bus times · the whole feed (a line not known)")
        XCTAssertEqual(TripLines.logLine(verdict: nil, paused: true, notSeen: false, lines: 0, relay: false, ok: false, unsure: false),
                       "bus times · the whole feed (the relay paused after a failure) · failed")
        XCTAssertEqual(TripLines.logLine(verdict: .notFeed, paused: false, notSeen: false, lines: 1, relay: false, ok: true, unsure: false),
                       "bus times · the whole feed (the relay's answer is not a feed)")
        XCTAssertEqual(TripLines.logLine(verdict: .use, paused: false, notSeen: true, lines: 1, relay: false, ok: true, unsure: false),
                       "bus times · the whole feed (a bus and its line not in the relay's answer)")
        XCTAssertEqual(TripLines.logLine(verdict: .use, paused: false, notSeen: true, lines: 1, relay: false, ok: true, unsure: true),
                       "bus times · the whole feed (a bus under another line id)")
        XCTAssertEqual(TripLines.logLine(verdict: .old, paused: false, notSeen: false, lines: 1, relay: false, ok: true, unsure: false),
                       "bus times · the whole feed (the relay's answer is too old)")
        XCTAssertEqual(TripLines.logLine(verdict: .failed, paused: false, notSeen: false, lines: 1, relay: false, ok: true, unsure: false),
                       "bus times · the whole feed (the relay failed)")
    }

    // MARK: (iPhone) each trip's line, learned from Transitous

    func test_tripRoutes() {
        let r = TripRoutes()
        r.learn(["tripId": "20260101_10:00_nl-OpenOV_9001", "routeId": "nl-OpenOV_100001"])
        XCTAssertEqual(r.line(ofKey: "9001"), "100001")
        r.learn(["tripId": "20260101_10:00_de-OTHER_9002", "routeId": "nl-OpenOV_100001"])
        XCTAssertNil(r.line(ofKey: "9002"), "not an OpenOV trip")
        r.learn(["tripId": "20260101_10:00_nl-OpenOV_9003"])
        XCTAssertNil(r.line(ofKey: "9003"), "no routeId: not learned (the whole feed)")
        r.learn(tripId: "20260101_10:00_nl-OpenOV_9001", routeId: "nl-OpenOV_200002")
        XCTAssertEqual(r.line(ofKey: "9001"), "200002", "the newest answer wins")
        for i in 0..<(TripRoutes.cap + 1) { r.learn(tripId: "x_nl-OpenOV_t\(i)", routeId: "nl-OpenOV_100001") }
        XCTAssertNil(r.line(ofKey: "9001"), "the oldest go first")
        XCTAssertEqual(r.line(ofKey: "t\(TripRoutes.cap)"), "100001")
        r.reset()
        XCTAssertNil(r.line(ofKey: "t\(TripRoutes.cap)"))
    }
}
