import XCTest

/// (travel S1a, SPEC 4.4; dock-6, dock-8) The look Fastest trip gives the travel core's watch (`GoWatch`): it is about
/// the ride docked NOW, so the watch follows a follow-switch, Take next and choose, and a late bus's own live time; once
/// the docked one has left while you wait at the stop, about the next one watched (the dock keeps the one that left);
/// and Watch again / another destination let go of the ride that had gone. Host tests named in docs/travel/tc-claims.json.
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

    /// The dock after a plan look picks `next` while `docked` is in it, as `GoStore.apply` moves it (night fix, dock-2):
    /// it follows unless the docked one has left by `DockHold.follows`, which is what `dockedLeft` asks
    /// (`test_hostRules` pins that), so the tests derive the dock from the same inputs as the host.
    private func dock(_ docked: GoWatch.Ride, after next: GoWatch.Ride, metres: Double?, at t: Double) -> GoWatch.Docked {
        let follows: Bool = DockHold.follows(old: GoWatch.hold(docked, metres: metres, speed: 0, now: t))
        let r: GoWatch.Ride = follows ? next : docked
        return GoWatch.Docked(trip: r.tripId, departure: r.live ?? r.scheduled)
    }

    /// The ride the watch is about, as `GoStore.watchInput` asks for it: every ride's stop `metres` away.
    private func watched(_ d: GoWatch.Docked, best: GoWatch.Ride?, seen: GoWatch.Ride?, metres: Double?,
                         accuracy: Double = 10, at t: Double) -> GoWatch.Ride? {
        GoWatch.watched(docked: d, best: best, seen: seen, metres: { _ in metres }, accuracy: accuracy, speed: 0, now: t)
    }

    /// dock-6: the anchor is the ride docked now (`GoWatch.current`), with its own live time; the departure watched
    /// first (`watchedFirst`, gone) no longer stops the watching while the late or the next bus still comes.
    func test_inputFollowsDocked() {
        let a = ride("T305a", t0)
        let b = ride("T305b", t0 + 1800)
        // a plan look switches to the next run while the docked one is still to come: the dock follows (night fix),
        // and the watch is about that one
        let docked = dock(a, after: b, metres: 40, at: t0 - 600)
        XCTAssertEqual(docked, GoWatch.Docked(trip: "T305b", departure: t0 + 1800))
        let cur = watched(docked, best: b, seen: a, metres: 40, at: t0 + 1260)
        XCTAssertEqual(cur, b)
        XCTAssertEqual(GoWatch.current(docked: docked, best: b, seen: a), b)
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

    /// dock-6 on iOS, the morning shape (F9): the docked run A has no live time (no OVapi match), you wait 40 m from
    /// its stop, and it counts as left 5 minutes after its time. The dock does NOT follow then (night fix: "Your HH:MM
    /// has left · Take"), so the watch judged A and stopped at A + 20 min while run B, which you then boarded, still came.
    /// Now the watch goes on with the next one Fastest trip watches (`GoWatch.watched`), as Android's first way not left:
    /// no stop at A + 20 min; one only 20 minutes after B, once B has left too and you are still there.
    func test_leftDockedWatchesNext() {
        let a = ride("T305a", t0)
        let b = ride("T305b", t0 + 1800)
        var s = TC.State()
        var stops: [Double] = []
        var keys: [Double: String] = [:]
        var docked = GoWatch.Docked(trip: "T305a", departure: t0)       // A taken: the dock's own trip
        var t: Double = t0 - 600
        while t <= t0 + 3300 {
            // the plan look: A while it may still come (DockHold holds it), then B; the dock moves by the host's rule
            let best: GoWatch.Ride = DockHold.verdict(GoWatch.hold(a, metres: 40, speed: 0, now: t)) == .left ? b : a
            if best != a { docked = dock(a, after: best, metres: 40, at: t) }
            let r: GoWatch.Ride? = watched(docked, best: best, seen: a, metres: 40, at: t)
            let w: TC.WatchIn = look(r, metres: 40, at: t)
            let step: TC.Step = TC.step(&s, .watch(w))
            XCTAssertEqual(step.violations, [], "at \(t)")
            if step.effects.contains(where: TC.Inv.isStop) { stops.append(t) }
            keys[t] = w.dockedKey
            t += 60
        }
        XCTAssertEqual(docked, GoWatch.Docked(trip: "T305a", departure: t0), "the dock stays on the one that left")
        XCTAssertEqual(keys[t0 + 240], "T305a|1797000000", "may be late: still A")
        XCTAssertEqual(keys[t0 + 300], "T305b|1797001800", "A has left: the watch goes on with B")
        XCTAssertEqual(keys[t0 + 1200], "T305b|1797001800")
        XCTAssertEqual(stops, [t0 + 1800 + 1200], "no stop at A + 20 min; B gone 20 min and you still there: it stops")

        // at A + 20 min, step by step: about B, to come, nothing to stop (the old rule stopped here)
        let at = look(watched(docked, best: b, seen: a, metres: 40, at: t0 + 1200), metres: 40, at: t0 + 1200)
        XCTAssertEqual(at.dockedKey, "T305b|1797001800")
        XCTAssertEqual(at.anchor, t0 + 1800)
        XCTAssertEqual(at.verdict, .toCome)
        XCTAssertFalse(TC.Watch.mayStop(at))
        XCTAssertTrue(TC.Watch.oldRuleStops(at, first: t0))
        // at the next one's stop only (B from another stop than A): the same
        let byStop: (GoWatch.Ride) -> Double? = { r in r.tripId == "T305b" ? 60 : 900 }
        let other = GoWatch.watched(docked: docked, best: b, seen: a, metres: byStop, accuracy: 10, speed: 0, now: t0 + 1200)
        XCTAssertEqual(other, b)
        // one rough fix by the stop (260 m off, ±120 m) does not end it; a fix 450 m off counts as away however rough
        // (the slack is at most `DueLeft.nearMetres`)
        XCTAssertEqual(watched(docked, best: b, seen: a, metres: 260, accuracy: 120, at: t0 + 1200), b)
        XCTAssertEqual(watched(docked, best: b, seen: a, metres: 260, accuracy: 30, at: t0 + 1200), a)
        XCTAssertEqual(watched(docked, best: b, seen: a, metres: 450, accuracy: 1000, at: t0 + 1200), a)
        XCTAssertEqual(watched(docked, best: b, seen: a, metres: 210, accuracy: -1, at: t0 + 1200), a, "no accuracy: none")

        // a watching left behind, away from both stops (and no fix at all): it stays on the docked one and stops 20
        // minutes after it, as before (every look brings a new answer, so there is always a next run to come)
        XCTAssertEqual(watched(docked, best: b, seen: a, metres: 1500, at: t0 + 1200), a)
        XCTAssertEqual(watched(docked, best: b, seen: a, metres: nil, at: t0 + 1200), a)
        XCTAssertTrue(TC.Watch.mayStop(look(watched(docked, best: b, seen: a, metres: 1500, at: t0 + 1200),
                                            metres: 1500, at: t0 + 1200)))
        // not left yet (may be late): still the docked one, whatever is best
        XCTAssertEqual(watched(docked, best: b, seen: a, metres: 40, at: t0 + 240), a)
        // nothing docked, or best is the docked one: as before
        XCTAssertEqual(watched(.none, best: b, seen: a, metres: 40, at: t0 + 1200), b)
        XCTAssertEqual(watched(docked, best: a, seen: nil, metres: 40, at: t0 + 1200), a)
        XCTAssertNil(watched(.none, best: nil, seen: nil, metres: 40, at: t0 + 1200))
    }

    /// The host's rules these tests model: the dock follows by `DockHold.follows` (`dockedLeft`), and the watch look is
    /// `GoWatch.watched` with the dock's own trip, the answer's first ride and the one last seen.
    func test_hostRules() throws {
        let text = try TravelFiles.source("ios/App/Go.swift")
        let left = try XCTUnwrap(try SourceScan.body(text, "private func dockedLeft\\("), "dockedLeft")
        XCTAssertNotNil(try SourceScan.finds("DockHold\\.follows\\(", left))
        let input = try XCTUnwrap(try SourceScan.body(text, "private func watchInput\\("), "watchInput")
        XCTAssertNotNil(try SourceScan.finds("GoWatch\\.watched\\(docked:", input))
        XCTAssertNil(try SourceScan.finds("GoWatch\\.current\\(", input), "the docked one alone stops at A + 20 min")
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
