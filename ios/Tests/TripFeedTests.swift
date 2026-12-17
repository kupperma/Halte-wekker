import XCTest

/// The phone's clock in these tests (s since 1970), moved by hand.
private final class FeedClock: @unchecked Sendable {
    var t: Double
    init(_ t: Double) { self.t = t }
}

/// The net log lines a `TripFeed` wrote.
private final class NetLines {
    var lines: [String] = []
}

/// One made-up bus in OVapi's whole feed: its entity and the route id in its own trip update (nil: none).
private struct FakeBus: Sendable {
    let route: String?
    let bytes: [UInt8]
}

/// The network a `TripFeed` sees in these tests: OVapi's whole feed made of `buses` (its header 10 s behind the clock),
/// the relay filtering it by route id as relay/ov-lines.js does (an entity without a route id goes into every answer), or
/// failing as told. Every request is noted (`trail`); `hold` keeps the answers back until `release`.
private actor FakeNet {
    enum Relay: Sendable {
        case filter, silent, text, old
        case status(Int)
    }

    private let clock: FeedClock
    private var asked: [String] = []
    private var buses: [FakeBus] = []
    private var relay: Relay = .filter
    private var wholeUp = true
    private var holding = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(_ clock: FeedClock) { self.clock = clock }

    func set(buses: [FakeBus]) { self.buses = buses }
    func set(relay: Relay) { self.relay = relay }
    func set(wholeUp: Bool) { self.wholeUp = wholeUp }
    func hold() { holding = true }

    func release() {
        holding = false
        let w = waiting
        waiting = []
        for c in w { c.resume() }
    }

    /// The requests so far: "relay <key>" or "whole".
    func trail() -> [String] { asked }
    func count() -> Int { asked.count }

    func get(_ s: TripFeed.Source) async -> TripFeed.Answer? {
        switch s {
        case .whole: asked.append("whole")
        case .relay(let u): asked.append("relay " + Self.key(u))
        }
        if holding {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in waiting.append(c) }
        }
        let ts: Double = clock.t - 10
        switch s {
        case .whole:
            guard wholeUp else { return nil }
            return TripFeed.Answer(status: 200, body: Self.feed(ts, buses.map { $0.bytes }), date: nil)
        case .relay(let u):
            switch relay {
            case .silent:
                return nil
            case .status(let code):
                return TripFeed.Answer(status: code, body: Data("not_found".utf8), date: nil)
            case .text:
                return TripFeed.Answer(status: 200, body: Data("Haltewekker relay is running.".utf8), date: nil)
            case .old:
                return TripFeed.Answer(status: 200, body: Self.feed(clock.t - TripLines.maxAge - 1, []), date: nil)
            case .filter:
                let lines = Set(Self.key(u).split(separator: ",").map { String($0) })
                let picked: [[UInt8]] = buses.filter { b in b.route.map { lines.contains($0) } ?? true }.map { $0.bytes }
                return TripFeed.Answer(status: 200, body: Self.feed(ts, picked), date: nil)
            }
        }
    }

    static func feed(_ ts: Double, _ entities: [[UInt8]]) -> Data {
        Data(FeedPB.header(ts: UInt64(ts)) + entities.flatMap { $0 })
    }

    /// The asked key: the URL's only parameter.
    static func key(_ u: URL) -> String {
        let items: [URLQueryItem] = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return items.count == 1 && items[0].name == "lines" ? (items[0].value ?? "") : "?" + (u.query ?? "")
    }
}

/// (power P4 review: ios-correct-1, ios-correct-2, ios-safety-1, ios-safety-3) The fetch flow behind `TripUpdatesStore`
/// (`TripFeed`) with made-up feeds, buses and times: the relay first by its line key only, OVapi's whole feed in the same
/// ask whenever the relay's answer fails, is not a feed, is too old or doesn't answer the bus, the pauses, the lines
/// OVapi has nothing of or files under another id, a failed fetch that keeps the buses the kept answer has, and asks that
/// wait for a fetch for other lines and then get one that holds theirs. Plus the store's own reading, pinned.
@MainActor
final class TripFeedTests: XCTestCase {
    private let t0: Double = 1_893_492_000
    private let base = "https://relay.invalid"
    /// Made-up Transitous trips (their OVapi trip key is what follows nl-OpenOV_) with the routeId learned with each.
    private let trip1 = "20300101_10:00_nl-OpenOV_900001"
    private let trip2 = "20300101_10:05_nl-OpenOV_900002"
    private let trip3 = "20300101_10:10_nl-OpenOV_900003"
    private let trip4 = "20300101_10:15_nl-OpenOV_900004"
    private let trip5 = "20300101_10:20_nl-OpenOV_900005"
    private var routes: [String: String] {
        [trip1: "nl-OpenOV_7001", trip2: "nl-OpenOV_7002", trip3: "nl-OpenOV_7003", trip4: "nl-OpenOV_7004", trip5: "nl-OpenOV_7005"]
    }

    /// OVapi's whole feed: buses 1-3 on their own lines, bus 5 filed under another route id (7099); nothing of line 7004.
    private var buses: [FakeBus] {
        [FakeBus(route: "7001", bytes: FeedPB.entity(trip: "900001", route: "7001", stop: "s1", delay: 60, time: UInt64(t0 + 600))),
         FakeBus(route: "7002", bytes: FeedPB.entity(trip: "900002", route: "7002", stop: "s2", delay: 120, time: UInt64(t0 + 700))),
         FakeBus(route: "7003", bytes: FeedPB.entity(trip: "900003", route: "7003", stop: "s3", delay: 0, time: UInt64(t0 + 800))),
         FakeBus(route: "7099", bytes: FeedPB.entity(trip: "900005", route: "7099", stop: "s5", delay: 0, time: UInt64(t0 + 900)))]
    }

    private func make(_ net: FakeNet, _ clock: FeedClock, _ log: NetLines, routes known: [String: String]? = nil) -> TripFeed {
        let r: [String: String] = known ?? routes
        return TripFeed(relay: base, get: { await net.get($0) }, clock: { Date(timeIntervalSince1970: clock.t) },
                        routeOf: { r[$0] }, logNet: { log.lines.append($0) })
    }

    private func network(_ clock: FeedClock) async -> FakeNet {
        let net = FakeNet(clock)
        await net.set(buses: buses)
        return net
    }

    /// One ask as the store makes it: noted, then fetched if due. Returns the asked buses.
    @discardableResult
    private func ask(_ feed: TripFeed, _ trips: [String], pace: TimeInterval = 0) async -> [TripLines.Want] {
        let want: [TripLines.Want] = feed.wants(trips, record: true)
        await feed.fetchIfDue(want, pace: pace)
        return want
    }

    /// The kept feed's predicted time for `key` at `stop`, read as the store reads it (`TripUpdates.parse`).
    private func arrival(_ feed: TripFeed, _ key: String, _ stop: String) -> Double? {
        guard let d = feed.kept.data else { return nil }
        return TripUpdates.arrival(TripUpdates.parse(d, want: [key]).trips[key], stopKey: stop, scheduled: t0 + 540)
    }

    private func until(_ what: String, _ cond: () async -> Bool) async {
        for _ in 0..<20_000 {
            if await cond() { return }
            await Task.yield()
        }
        XCTFail("never: " + what)
    }

    // MARK: the relay first, by line only

    func test_relayFirst_readsTheBusAsTheWholeFeed() async {
        let clock = FeedClock(t0), log = NetLines()
        let net = await network(clock)
        let feed = make(net, clock, log)
        let want = await ask(feed, [trip1])
        XCTAssertEqual(want, [TripLines.Want(trip: "900001", line: "7001")])
        let trail = await net.trail()
        XCTAssertEqual(trail, ["relay 7001"], "its line only, never the trip, the stop or a place; no whole feed")
        XCTAssertEqual(feed.keptLines, "7001")
        XCTAssertTrue(feed.kept.fresh)
        XCTAssertTrue(feed.covers(want))
        XCTAssertEqual(arrival(feed, "900001", "s1"), t0 + 600, "the same time the whole feed gives")
        XCTAssertEqual(log.lines, ["bus times · from the relay, 1 line"])
        // the next ask within the minute reads the kept answer
        clock.t += 30
        await ask(feed, [trip1])
        let again = await net.trail()
        XCTAssertEqual(again, ["relay 7001"])
    }

    func test_aLineNotKnown_takesTheWholeFeedOnly() async {
        let clock = FeedClock(t0), log = NetLines()
        let net = await network(clock)
        let feed = make(net, clock, log, routes: [:])
        let want = await ask(feed, [trip1])
        let trail = await net.trail()
        XCTAssertEqual(trail, ["whole"])
        XCTAssertNil(feed.keptLines)
        XCTAssertTrue(feed.covers(want))
        XCTAssertEqual(arrival(feed, "900001", "s1"), t0 + 600)
        XCTAssertEqual(log.lines, ["bus times · the whole feed (a line not known)"])
    }

    // MARK: the whole feed in the same ask, and the pauses

    /// Today's relay has no such route: its 200 text page is not a feed. The whole feed in the same ask, the relay paused
    /// for `pauseFail`, and no log line of its own for the pause.
    func test_oldRelayText_pausesAndTakesTheWholeFeed() async {
        let clock = FeedClock(t0), log = NetLines()
        let net = await network(clock)
        await net.set(relay: .text)
        let feed = make(net, clock, log)
        let want = await ask(feed, [trip1])
        var trail = await net.trail()
        XCTAssertEqual(trail, ["relay 7001", "whole"])
        XCTAssertTrue(feed.kept.fresh)
        XCTAssertNil(feed.keptLines)
        XCTAssertTrue(feed.covers(want))
        XCTAssertEqual(arrival(feed, "900001", "s1"), t0 + 600)
        clock.t += 61
        await ask(feed, [trip1])
        trail = await net.trail()
        XCTAssertEqual(trail, ["relay 7001", "whole", "whole"], "paused: the whole feed alone")
        XCTAssertEqual(log.lines, ["bus times · the whole feed (the relay's answer is not a feed)"])
        await net.set(relay: .filter)
        clock.t = t0 + TripLines.pauseFail + 1
        await ask(feed, [trip1])
        trail = await net.trail()
        XCTAssertEqual(trail, ["relay 7001", "whole", "whole", "relay 7001"])
        XCTAssertEqual(log.lines.last, "bus times · from the relay, 1 line")
    }

    func test_relay404_pausesForHours() async {
        let clock = FeedClock(t0), log = NetLines()
        let net = await network(clock)
        await net.set(relay: .status(404))
        let feed = make(net, clock, log)
        await ask(feed, [trip1])
        var trail = await net.trail()
        XCTAssertEqual(trail, ["relay 7001", "whole"])
        XCTAssertEqual(log.lines, ["bus times · the whole feed (the relay said 404)"])
        clock.t = t0 + TripLines.pauseFail + 1
        await ask(feed, [trip1])
        trail = await net.trail()
        XCTAssertEqual(trail.last, "whole")
        XCTAssertEqual(trail.count, 3)
        await net.set(relay: .filter)
        clock.t = t0 + TripLines.pauseGone + 1
        await ask(feed, [trip1])
        trail = await net.trail()
        XCTAssertEqual(trail.last, "relay 7001")
    }

    /// The ride's arrival ask: the relay doesn't answer, so the whole feed comes in the same ask and is read as before.
    func test_relayNoAnswer_theWholeFeedInTheSameAsk() async {
        let clock = FeedClock(t0), log = NetLines()
        let net = await network(clock)
        await net.set(relay: .silent)
        let feed = make(net, clock, log)
        let want = await ask(feed, [trip1])
        let trail = await net.trail()
        XCTAssertEqual(trail, ["relay 7001", "whole"])
        XCTAssertTrue(feed.kept.fresh && feed.covers(want))
        XCTAssertEqual(arrival(feed, "900001", "s1"), t0 + 600)
        XCTAssertEqual(log.lines, ["bus times · the whole feed (the relay didn't answer)"])
    }

    func test_relayTooOld_theWholeFeed() async {
        let clock = FeedClock(t0), log = NetLines()
        let net = await network(clock)
        await net.set(relay: .old)
        let feed = make(net, clock, log)
        let want = await ask(feed, [trip1])
        let trail = await net.trail()
        XCTAssertEqual(trail, ["relay 7001", "whole"])
        XCTAssertNil(feed.keptLines)
        XCTAssertTrue(feed.covers(want))
        XCTAssertEqual(log.lines, ["bus times · the whole feed (the relay's answer is too old)"])
    }

    // MARK: asks for other lines

    /// A kept relay answer for other lines is no feed for a new line: fetched at once (a few KB), whatever the pace, with
    /// every line asked lately in one key. An ask it answers keeps its pace.
    func test_anAskForOtherLines_fetchesAtOnce() async {
        let clock = FeedClock(t0), log = NetLines()
        let net = await network(clock)
        let feed = make(net, clock, log)
        await ask(feed, [trip1], pace: TripUpdatesPace.far)
        clock.t += 10
        let w2 = await ask(feed, [trip2], pace: TripUpdatesPace.far)
        var trail = await net.trail()
        XCTAssertEqual(trail, ["relay 7001", "relay 7001,7002"])
        XCTAssertTrue(feed.covers(w2))
        XCTAssertEqual(arrival(feed, "900002", "s2"), t0 + 700)
        clock.t += 10
        await ask(feed, [trip1], pace: TripUpdatesPace.far)
        trail = await net.trail()
        XCTAssertEqual(trail.count, 2, "answered by the kept answer: its pace holds")
    }

    /// A line OVapi has nothing of: the relay's empty answer is checked once against the whole feed, then believed
    /// `absentFor`; after that the whole feed again (about one 2 MB file per 5 minutes for such a line).
    func test_aLineOVapiHasNothingOf_isCheckedEveryFiveMinutes() async {
        let clock = FeedClock(t0), log = NetLines()
        let net = await network(clock)
        let feed = make(net, clock, log)
        let want = await ask(feed, [trip4])
        var trail = await net.trail()
        XCTAssertEqual(trail, ["relay 7004", "whole"])
        XCTAssertNil(feed.keptLines, "the whole feed is kept")
        XCTAssertTrue(feed.covers(want))
        XCTAssertNil(arrival(feed, "900004", "s4"), "not in it: no time, as before")
        XCTAssertEqual(log.lines, ["bus times · the whole feed (a bus and its line not in the relay's answer)"])
        clock.t += 60
        await ask(feed, [trip4])
        trail = await net.trail()
        XCTAssertEqual(trail, ["relay 7004", "whole", "relay 7004"], "its line missing from the whole feed too: believed")
        XCTAssertEqual(feed.keptLines, "7004")
        XCTAssertEqual(log.lines.last, "bus times · from the relay, 1 line")
        clock.t = t0 + TripLines.absentFor + 70
        await ask(feed, [trip4], pace: TripUpdatesPace.far)
        trail = await net.trail()
        XCTAssertEqual(trail, ["relay 7004", "whole", "relay 7004", "relay 7004", "whole"], "checked again once absentFor is over")
    }

    /// A bus OVapi files under another route id than Transitous's: the relay can't answer it, so its line counts as not
    /// known (the whole feed) for `unsureFor`.
    func test_aBusUnderAnotherLineId_takesTheWholeFeedForAnHour() async {
        let clock = FeedClock(t0), log = NetLines()
        let net = await network(clock)
        let feed = make(net, clock, log)
        let want = await ask(feed, [trip5])
        var trail = await net.trail()
        XCTAssertEqual(trail, ["relay 7005", "whole"])
        XCTAssertTrue(feed.covers(want))
        XCTAssertEqual(arrival(feed, "900005", "s5"), t0 + 900, "the whole feed has it")
        XCTAssertEqual(log.lines, ["bus times · the whole feed (a bus under another line id)"])
        clock.t += 61
        let later = await ask(feed, [trip5])
        XCTAssertEqual(later, [TripLines.Want(trip: "900005", line: nil)], "its line is unsure: not known")
        trail = await net.trail()
        XCTAssertEqual(trail, ["relay 7005", "whole", "whole"])
        XCTAssertEqual(log.lines.last, "bus times · the whole feed (a line not known)")
        clock.t = t0 + TripLines.unsureFor + 1
        await ask(feed, [trip5])
        trail = await net.trail()
        XCTAssertEqual(Array(trail.suffix(2)), ["relay 7005", "whole"], "after an hour the relay is tried again")
    }

    // MARK: (ios-safety-1) a failed fetch keeps the buses the kept answer has

    func test_aFailedFetch_keepsTheBusesTheKeptAnswerHas() async throws {
        let clock = FeedClock(t0), log = NetLines()
        let net = await network(clock)
        let feed = make(net, clock, log)
        await ask(feed, [trip1], pace: TripUpdatesPace.far)
        await net.set(relay: .silent)
        await net.set(wholeUp: false)
        clock.t += 30
        let want = await ask(feed, [trip1, trip3], pace: TripUpdatesPace.far)
        var trail = await net.trail()
        XCTAssertEqual(trail, ["relay 7001", "relay 7001,7003", "whole"], "a new line: at once; both failed")
        XCTAssertEqual(feed.failures, 1)
        XCTAssertFalse(feed.kept.fresh)
        XCTAssertFalse(feed.covers(want))
        let answered: Set<String> = feed.answered(want)
        XCTAssertEqual(answered, ["900001"], "the kept answer still answers bus 1")
        let d = try XCTUnwrap(TripUpdatesKeep.usable(feed.kept, now: Date(timeIntervalSince1970: clock.t)))
        let asOf = try XCTUnwrap(feed.kept.asOf)
        XCTAssertEqual(asOf.timeIntervalSince1970, t0, "with its own time")
        let parsed = TripUpdates.parse(d, want: answered)
        XCTAssertEqual(TripUpdates.predicted(parsed.trips["900001"], stopKey: "s1", scheduled: t0 + 540)?.at, t0 + 600)
        XCTAssertTrue(TripUpdatesKeep.live(asOf: asOf, now: Date(timeIntervalSince1970: t0 + RideEta.ovFresh)), "live until ovFresh")
        XCTAssertEqual(log.lines.last, "bus times · the whole feed (the relay didn't answer) · failed")
        // the back-off holds for the bus not answered
        clock.t += 10
        await ask(feed, [trip1, trip3], pace: TripUpdatesPace.far)
        trail = await net.trail()
        XCTAssertEqual(trail.count, 3)
        clock.t += 60
        await net.set(wholeUp: true)
        await ask(feed, [trip1, trip3], pace: TripUpdatesPace.far)
        trail = await net.trail()
        XCTAssertEqual(trail.last, "whole", "after the back-off: paused relay, the whole feed")
        XCTAssertTrue(feed.covers(want))
    }

    // MARK: (ios-correct-1, ios-safety-3) asks that wait for a fetch for other lines

    /// The dock's fetch for line 7001 is on its way when the ride's arrival ask (7002) and the watch (7003) come. Both
    /// wait for it, and then each gets a feed that answers its bus (one fetch for both): never no feed at all.
    func test_asksThatWaitForAFetchForOtherLines_getOneThatHoldsTheirs() async {
        let clock = FeedClock(t0), log = NetLines()
        let net = await network(clock)
        let feed = make(net, clock, log)
        await net.hold()
        let dock = Task { () -> Bool in
            let w = await self.ask(feed, [self.trip1], pace: TripUpdatesPace.far)
            return feed.kept.fresh && feed.covers(w)
        }
        await until("the dock's relay ask is on its way") { await net.count() >= 1 }
        let ride = Task { () -> Bool in
            let w = await self.ask(feed, [self.trip2])
            return feed.kept.fresh && feed.covers(w) && self.arrival(feed, "900002", "s2") == self.t0 + 700
        }
        let watch = Task { () -> Bool in
            let w = await self.ask(feed, [self.trip3], pace: TripUpdatesPace.far)
            return feed.kept.fresh && feed.covers(w)
        }
        await until("both wait for it") { feed.joining >= 2 }
        await net.release()
        let d = await dock.value, r = await ride.value, w = await watch.value
        XCTAssertTrue(d)
        XCTAssertTrue(r, "the ride's arrival: its OVapi time, read from a feed that answers its bus")
        XCTAssertTrue(w)
        let trail = await net.trail()
        XCTAssertEqual(trail, ["relay 7001", "relay 7001,7002,7003"], "one more fetch holds both new lines")
        XCTAssertEqual(feed.joining, 0)
    }

    /// The whole feed on its way answers every bus: an ask that waits for it reads it, no fetch of its own.
    func test_anAskThatWaitsForTheWholeFeed_readsIt() async {
        let clock = FeedClock(t0), log = NetLines()
        let net = await network(clock)
        let feed = make(net, clock, log, routes: [trip2: "nl-OpenOV_7002"])
        await net.hold()
        let first = Task { () -> Bool in
            let w = await self.ask(feed, [self.trip1])
            return feed.covers(w)
        }
        await until("the whole feed is on its way") { await net.count() >= 1 }
        let second = Task { () -> Bool in
            let w = await self.ask(feed, [self.trip2])
            return feed.kept.fresh && feed.covers(w)
        }
        await until("it waits") { feed.joining >= 1 }
        await net.release()
        let a = await first.value, b = await second.value
        XCTAssertTrue(a)
        XCTAssertTrue(b)
        let trail = await net.trail()
        XCTAssertEqual(trail, ["whole"])
    }

    // MARK: the store's own reading, pinned (it needs UIKit and the network)

    private static func hostBody(_ text: String, _ decl: String) throws -> String {
        let r = try XCTUnwrap(try SourceScan.bodyRange(text, decl), decl)
        return SourceScan.code(SourceScan.slice(text, r), keepStrings: true)
    }

    /// The ride's arrival (an alarm input) reads only a feed its own last fetch gave, that answers its bus, with the whole
    /// feed's parse; the dock and the core's copy read each bus on its own; the relay is asked by its line key only, then
    /// the whole feed in the same fetch.
    func test_theStoreReadsAsBefore() throws {
        let store: String = try TravelFiles.source("ios/App/TripUpdatesStore.swift")
        let arr: String = try Self.hostBody(store, #"func arrivals\("#)
        XCTAssertTrue(arr.contains("await feed.fetchIfDue(want)"), "the ride's ask has no pace of the dock's")
        XCTAssertTrue(arr.contains("guard kept.fresh, feed.covers(want), let d = kept.data else { return [:] }"))
        XCTAssertTrue(arr.contains("TripUpdates.parse(d, want: wantKeys)"))
        XCTAssertTrue(arr.contains("TripUpdates.arrival(parsed.trips[t], stopKey: s, scheduled: sched)"))
        let deps: String = try Self.hostBody(store, #"func departures\("#)
        XCTAssertTrue(deps.contains("let answered: Set<String> = feed.answered(want)"))
        XCTAssertTrue(deps.contains("for (a, t, s) in keyed where answered.contains(t)"))
        XCTAssertFalse(deps.contains("covers("), "each bus on its own")
        let fedArr: String = try Self.hostBody(store, #"func fedArrivals\("#)
        XCTAssertTrue(fedArr.contains("record: false") && fedArr.contains("where answered.contains(t)"))
        XCTAssertFalse(fedArr.contains("fetchIfDue"), "no fetch of its own")
        let start: String = try Self.hostBody(store, #"private init\(\)"#)
        XCTAssertTrue(start.contains("case .relay(let u): url = u") && start.contains("case .whole: url = TripUpdates.feedURL"))
        XCTAssertTrue(start.contains("c.allowsConstrainedNetworkAccess = false") && start.contains("r.allowsConstrainedNetworkAccess = false"),
                      "neither in Low Data Mode")
        XCTAssertTrue(start.contains("r.timeoutIntervalForResource = TripLines.relayWait"))
        let feed: String = try TravelFiles.source("ios/App/TripFeed.swift")
        let task: String = try Self.hostBody(feed, #"private func fetchTask\("#)
        XCTAssertTrue(task.contains("TripLines.url(relay: relay, key: key)"), "the relay's URL: its line key only")
        XCTAssertEqual(task.components(separatedBy: "await get(").count - 1, 2)
        let relayAsk = try XCTUnwrap(task.range(of: "await get(.relay(url))"))
        let wholeAsk = try XCTUnwrap(task.range(of: "await get(.whole)"))
        XCTAssertLessThan(relayAsk.lowerBound, wholeAsk.lowerBound, "the whole feed after the relay, in the same fetch")
        for word in ["tripId", "stopId", "stopKey", "coordinate", "GeoPoint", "Place"] {
            XCTAssertFalse(task.contains(word), "the relay never gets " + word)
        }
        XCTAssertFalse(feed.contains("import UIKit"), "Foundation only (the test target builds it)")
    }
}
