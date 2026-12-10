import XCTest

/// (travel S1a, SPEC 4.4; dock-6, dock-8) The look Fastest trip gives the travel core's watch (`GoWatch`): it is about
/// the ride docked NOW, so the watch follows a follow-switch, Take next and choose, and a late bus's own live time; and
/// Watch again / another destination let go of the ride that had gone. Host tests named in docs/travel/tc-claims.json.
final class GoWatchTests: XCTestCase {
    private let t0: Double = 1_797_000_000
    private let stopLat = 51.6
    private let stopLon = 5.5

    private func ride(_ id: String, _ scheduled: Double, live: Double? = nil, line: String = "305") -> GoWatch.Ride {
        GoWatch.Ride(tripId: id, line: line, scheduled: scheduled, live: live, lat: stopLat, lon: stopLon)
    }

    private func look(_ r: GoWatch.Ride?, metres: Double?, at t: Double, watching: Bool = true, idle: Bool = true,
                      moved: Double = 0, deadline: Double? = nil) -> TC.WatchIn {
        GoWatch.input(ride: r, metres: metres, speed: 0, now: t, tz: 3600, watching: watching, idle: idle,
                      movedMax: moved, deadline: deadline)
    }

    /// dock-6: the anchor is the ride docked now (`GoWatch.current`), with its own live time; the departure watched
    /// first (`watchedFirst`, gone) no longer stops the watching while the late or the next bus still comes.
    func test_inputFollowsDocked() {
        let a = ride("T305a", t0)
        let b = ride("T305b", t0 + 1800)
        // the follow-switch moved the dock to the next run: the watch is about that one
        let docked = GoWatch.Docked(trip: "T305b", departure: t0 + 1800)
        let cur = GoWatch.current(docked: docked, best: b, seen: a)
        XCTAssertEqual(cur, b)
        let w = look(cur, metres: 40, at: t0 + 1260)
        XCTAssertEqual(w.dockedKey, "T305b|1797001800")
        XCTAssertEqual(w.line, "305·305b")
        XCTAssertEqual(w.anchor, t0 + 1800)
        XCTAssertEqual(w.verdict, .toCome)
        XCTAssertEqual(w.hold, .waiting, "40 m from its stop, 9 minutes before it")
        XCTAssertFalse(TC.Watch.mayStop(w))
        XCTAssertTrue(TC.Watch.oldRuleStops(w, first: t0), "the old rule (first anchor + 20 min) stopped here")

        // a late bus by its own live time (Transitous's, else OVapi's trip updates): the anchor is that time
        let late = ride("T305a", t0, live: t0 + 1500)
        let lw = look(GoWatch.current(docked: GoWatch.Docked(trip: "T305a", departure: t0 + 1500), best: late, seen: nil),
                      metres: 40, at: t0 + 1260)
        XCTAssertEqual(lw.anchor, t0 + 1500)
        XCTAssertEqual(lw.verdict, .toCome)
        XCTAssertFalse(TC.Watch.mayStop(lw))
        // …and 20 minutes after that live time, gone, nothing holding it, still where you were: it stops
        let gone = look(late, metres: 1500, at: t0 + 1500 + 1200)
        XCTAssertEqual(gone.verdict, .left)
        XCTAssertEqual(gone.hold, DockHold.Why.none)
        XCTAssertTrue(TC.Watch.mayStop(gone))

        // the answer on screen is another trip: the docked one as last seen (its live time kept)
        let c = ride("T157x", t0 + 600, line: "157")
        XCTAssertEqual(GoWatch.current(docked: GoWatch.Docked(trip: "T305a", departure: t0 + 1500), best: c, seen: late), late)
        // nothing seen of it: by the dock's departure alone
        let bare = GoWatch.current(docked: GoWatch.Docked(trip: "T305a", departure: t0 + 1500), best: c, seen: b)
        XCTAssertEqual(bare?.tripId, "T305a")
        XCTAssertEqual(bare?.scheduled, t0 + 1500)
        XCTAssertNil(bare?.live)
        XCTAssertNil(GoWatch.current(docked: GoWatch.Docked(trip: "T305a", departure: nil), best: c, seen: nil))
        // nothing docked (the whole screen): the one watched
        XCTAssertEqual(GoWatch.current(docked: .none, best: c, seen: late), c)

        // no ride: no anchor, so nothing stops, however long
        let none = look(nil, metres: nil, at: t0 + 7200)
        XCTAssertNil(none.anchor)
        XCTAssertNil(none.dockedKey)
        XCTAssertFalse(TC.Watch.mayStop(none))

        // the docked ride has really left and you are far from its stop: it stops at its own anchor + 20 min, not before
        XCTAssertFalse(TC.Watch.mayStop(look(a, metres: 1500, at: t0 + 1199)))
        XCTAssertTrue(TC.Watch.mayStop(look(a, metres: 1500, at: t0 + 1200)))
        XCTAssertFalse(TC.Watch.mayStop(look(a, metres: 1500, at: t0 + 1200, moved: 300)), "moved 300 m: it happened")
        XCTAssertFalse(TC.Watch.mayStop(look(a, metres: 1500, at: t0 + 1200, idle: false)), "on board")
        XCTAssertFalse(TC.Watch.mayStop(look(a, metres: 1500, at: t0 + 1200, deadline: t0 + 1800)), "a deadline ahead")
    }

    /// dock-8: Watch again (`again()`) and another destination (`retarget(_:)`) let go of the docked ride before the
    /// watching begins again, so the first answer docks the next one to come and the watch is about that one (it judged
    /// the one that had gone and stopped again 20 minutes after it).
    func test_againClearsDocked() throws {
        let gone = ride("T305a", t0)
        let next = ride("T305b", t0 + 1800)
        // before: the dock held the one that had gone, and the watch went on judging it
        let before = look(GoWatch.current(docked: GoWatch.Docked(trip: "T305a", departure: t0), best: next, seen: gone),
                          metres: 1500, at: t0 + 1300)
        XCTAssertEqual(before.dockedKey, "T305a|1797000000")
        XCTAssertTrue(TC.Watch.mayStop(before))
        // after again(): nothing docked until the first answer docks the next one: the watch is about that one
        let after = look(GoWatch.current(docked: .none, best: next, seen: nil), metres: 40, at: t0 + 1300)
        XCTAssertEqual(after.dockedKey, "T305b|1797001800")
        XCTAssertEqual(after.verdict, .toCome)
        XCTAssertFalse(TC.Watch.mayStop(after))

        // through the core: one stop for the one that had gone; Watch again (a look with the watching off, as
        // `GoStore.begin` sends); then the next run is watched to its own anchor + 20 min
        var s = TC.State()
        var stops: [Double] = []
        func send(_ w: TC.WatchIn) {
            let r = TC.step(&s, .watch(w))
            XCTAssertEqual(r.violations, [], "at \(w.t)")
            if r.effects.contains(where: TC.Inv.isStop) { stops.append(w.t) }
        }
        send(look(gone, metres: 1500, at: t0 + 60))
        send(before)
        send(look(nil, metres: nil, at: t0 + 1310, watching: false, idle: false))
        var t = t0 + 1320
        while t <= t0 + 1800 + 1200 {
            send(look(next, metres: 1500, at: t))
            t += 60
        }
        XCTAssertEqual(stops, [t0 + 1300, t0 + 1800 + 1200])

        // the host: both clear the dock before `begin`
        let text = try TravelFiles.source("ios/App/Go.swift")
        for decl in ["func again\\(\\)", "func retarget\\("] {
            let body = try XCTUnwrap(try SourceScan.body(text, decl), decl)
            let begin = try XCTUnwrap(body.range(of: "begin("), decl + ": begin(")
            for clear in ["dockedTrip = nil", "dockedDeparture = nil"] {
                let at = try XCTUnwrap(body.range(of: clear), decl + ": " + clear)
                XCTAssertTrue(at.lowerBound < begin.lowerBound, decl + ": " + clear + " before begin(")
            }
        }
        // and the departure watched first is gone for good
        XCTAssertNil(try SourceScan.finds("\\bwatchedFirst\\b", SourceScan.code(text)))
    }

    /// The host only asks: Fastest trip's "has gone" stop is the core's (`stopIfMissed` sends the look and runs a
    /// `stopWatching` effect; it no longer judges by `GoPace.autoStop` itself), and the detect pass looks too (SPEC 3.4).
    func test_stopOnlyFromCore() throws {
        let text = try TravelFiles.source("ios/App/Go.swift")
        let stop = try XCTUnwrap(try SourceScan.body(text, "func stopIfMissed\\("), "stopIfMissed")
        XCTAssertNotNil(try SourceScan.finds("TravelHost\\.shared\\.send\\(\\.watch\\(", stop))
        XCTAssertNotNil(try SourceScan.finds("stopWatching\\(why:", stop))
        XCTAssertNil(try SourceScan.finds("GoPace\\.autoStop", stop), "the rule is the core's")
        let begin = try XCTUnwrap(try SourceScan.body(text, "private func begin\\("), "begin")
        let detect = try XCTUnwrap(begin.range(of: "detect = Task"), "the detect task")
        XCTAssertNotNil(try SourceScan.finds("stopIfMissed\\(now:", String(begin[detect.lowerBound...])),
                        "every detect pass is a look of the watch")
        XCTAssertNil(try SourceScan.finds("GoPace\\.autoStop\\(", SourceScan.code(text)), "Go.swift never stops by the old rule")
    }

    /// The key and the log's short form of a ride.
    func test_keyAndLine() {
        let r = ride("NL:T:123:X9A7", t0 + 0.4, line: "IC")
        XCTAssertEqual(GoWatch.key(r), "NL:T:123:X9A7|1797000000")
        XCTAssertEqual(GoWatch.line(r), "IC·X9A7")
    }
}
