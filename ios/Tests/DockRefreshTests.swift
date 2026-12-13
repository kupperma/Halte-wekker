import XCTest

/// (travel S5 review fix) The docked trip's own times while the dock holds it by its whole TripKey (SPEC 4.11): an
/// answer that pairs its first bus with another onward ride still brings that bus's live time (`ChosenRide.asAnswered`,
/// `DoorTrip.answered`, used by `GoStore.heldTrip` and the chosen ride in `apply`); its own trip answer (`GoStore.want`,
/// for the ride you chose or the one the dock follows) brings it too, also back to the timetable's time
/// (`ChosenRide.ownDeparture`). The core's plan lines print their clock times rounded first, as Android's.
final class DockRefreshTests: XCTestCase {
    private let t0: Double = 1_797_000_000

    private func ride(_ trip: String, line: String, from: String, dep: Double, late: Double = 0) -> TC.DoorTripIn.Ride {
        TC.DoorTripIn.Ride(trip: trip, line: line, kind: line == "IC" ? "train" : "bus", from: from, dep: dep, at: dep + late,
                           arr: dep + 900)
    }

    /// `DoorTrip.answered` on the core's trip value: whole key, else the first ride by its RideKey with the rest kept
    /// (as `DoorTrip.withFirst(of:)`: the answer's first ride and door start, the docked rides after it and end).
    private static func withFirst(_ docked: TC.DoorTripIn, _ o: TC.DoorTripIn) -> TC.DoorTripIn {
        var x: TC.DoorTripIn = docked
        x.rides[0] = o.rides[0]
        x.start = o.start
        return x
    }

    private static func firstKey(_ t: TC.DoorTripIn) -> String {
        guard let f = t.rides.first else { return "" }
        return TC.Keys.rideKey(f)
    }

    private func answered(_ d: TC.DoorTripIn, in list: [TC.DoorTripIn]) -> TC.DoorTripIn? {
        ChosenRide.asAnswered(d, in: list, key: { (t: TC.DoorTripIn) -> String in TC.Keys.tripKey(t) },
                              firstKey: Self.firstKey, withFirst: Self.withFirst)
    }

    /// The review's case (evening bus 5, then the IC): docked bus A + IC1 from the home's dock (no Take). Bus A goes
    /// late, so the planner pairs it with IC2 and A + IC1 is in no answer. The held trip takes A's live time (+3 min)
    /// from A + IC2 and keeps IC1 and its key; it used to keep the old snapshot (the dock's time and Time to go froze).
    func test_heldTripTakesFirstRideTimesFromAnotherPairing() throws {
        let busDep: Double = t0 + 600
        let docked = TC.DoorTripIn(rides: [ride("TBUS5A", line: "5", from: "stop:a", dep: busDep, late: 360),
                                           ride("TIC1", line: "IC", from: "stop:bd", dep: busDep + 1500)],
                                   start: busDep + 360 - 300, end: busDep + 3000)
        let answer = TC.DoorTripIn(rides: [ride("TBUS5A", line: "5", from: "stop:a", dep: busDep, late: 180),
                                           ride("TIC2", line: "IC", from: "stop:bd", dep: busDep + 3300)],
                                   start: busDep + 180 - 300, end: busDep + 4800)
        let other = TC.DoorTripIn(rides: [ride("TBUS5B", line: "5", from: "stop:a", dep: busDep + 1800)])
        let held = try XCTUnwrap(answered(docked, in: [other, answer]))
        XCTAssertEqual(held.rides[0].current, busDep + 180, "the first bus's live time from the answer (+3 min)")
        XCTAssertEqual(held.startAt, busDep + 180 - 300, "the door start moves with it")
        XCTAssertEqual(TC.Keys.tripKey(held), TC.Keys.tripKey(docked), "the docked key is unchanged")
        XCTAssertEqual(held.rides[1].trip, "TIC1", "the onward ride stays the docked one")
        XCTAssertEqual(held.end, docked.end)
    }

    /// The whole key wins over a pairing; another run of the same line (another scheduled departure, another RideKey)
    /// or an answer without the bus brings nothing (the docked trip is kept as it was, and its own trip asked).
    func test_wholeKeyFirstAndNothingFromAnotherRun() throws {
        let dep: Double = t0 + 600
        let docked = TC.DoorTripIn(rides: [ride("TBUS5A", line: "5", from: "stop:a", dep: dep), ride("TIC1", line: "IC", from: "stop:bd", dep: dep + 1500)])
        let pairing = TC.DoorTripIn(rides: [ride("TBUS5A", line: "5", from: "stop:a", dep: dep, late: 120), ride("TIC2", line: "IC", from: "stop:bd", dep: dep + 3300)])
        let whole = TC.DoorTripIn(rides: [ride("TBUS5A", line: "5", from: "stop:a", dep: dep, late: 60), ride("TIC1", line: "IC", from: "stop:bd", dep: dep + 1500, late: 60)])
        XCTAssertEqual(answered(docked, in: [pairing, whole]), whole)
        let nextRun = TC.DoorTripIn(rides: [ride("TBUS5A", line: "5", from: "stop:a", dep: dep + 86_400), ride("TIC1", line: "IC", from: "stop:bd", dep: dep + 1500)])
        let otherStop = TC.DoorTripIn(rides: [ride("TBUS5A", line: "5", from: "stop:b", dep: dep), ride("TIC2", line: "IC", from: "stop:bd", dep: dep + 3300)])
        XCTAssertNil(answered(docked, in: [nextRun, otherStop]))
        XCTAssertNil(answered(docked, in: []))
    }

    /// The medium: the ride's own trip answer while its delay drops back to 0. It was taken only when it was later
    /// than the timetable, so the dock kept +4 (and "to come" until that stale time + 60 s).
    func test_ownDepartureTakesTheTimetableTimeWhenTheDelayIsGone() {
        let sched = Date(timeIntervalSince1970: t0 + 600)
        let shown = sched.addingTimeInterval(240)
        XCTAssertEqual(ChosenRide.ownDeparture(shown: shown, shownLive: true, stopLive: true, stopDeparture: sched), sched)
        XCTAssertEqual(ChosenRide.ownDeparture(shown: sched, shownLive: true, stopLive: true, stopDeparture: shown), shown)
        XCTAssertNil(ChosenRide.ownDeparture(shown: shown, shownLive: true, stopLive: true, stopDeparture: shown), "nothing new")
        XCTAssertNil(ChosenRide.ownDeparture(shown: shown, shownLive: true, stopLive: false, stopDeparture: sched),
                     "a timetable-only answer never replaces a live time")
        XCTAssertNil(ChosenRide.ownDeparture(shown: shown, shownLive: true, stopLive: true, stopDeparture: nil))
        XCTAssertEqual(ChosenRide.ownDeparture(shown: sched, shownLive: false, stopLive: true, stopDeparture: sched), sched,
                       "on time by a live answer: now live")
    }

    /// The host uses both rules: the held trip and the ride you chose by `answered`, the want for the docked trip
    /// whichever holds it, with `ownDeparture` and the stop's own live flag.
    func test_hostUsesTheRules() throws {
        let go: String = try TravelFiles.source("ios/App/Go.swift")
        let held: [String: Any] = ["method": "heldTrip", "file": "ios/App/Go.swift", "within": "private func heldTrip\\(",
                                   "mustContain": ["let same: DoorTrip\\? = cur0\\.answered\\(in: list\\)"],
                                   "mustNotContain": ["ChosenRide\\.match\\("]]
        XCTAssertEqual(try HostGrepTests.problems(held, go), [])
        let apply: [String: Any] = ["method": "apply", "file": "ios/App/Go.swift", "within": "private func apply\\(",
                                    "mustContain": ["if let k = c\\.answered\\(in: list\\) \\{ chosen = k \\}"],
                                    "mustNotContain": ["ChosenRide\\.match\\("]]
        XCTAssertEqual(try HostGrepTests.problems(apply, go), [])
        let want: [String: Any] = ["method": "want", "file": "ios/App/Go.swift", "within": "func want\\(_ w: TC\\.WantIn\\)",
                                   "mustContain": ["let c = chosen \\?\\? best, c\\.first\\.key == w\\.rideKey",
                                                   "let cur = self\\.chosen \\?\\? self\\.best, cur\\.key == key",
                                                   "ChosenRide\\.ownDeparture\\(shown: cur\\.first\\.departure, shownLive: cur\\.first\\.live, stopLive: at\\.live",
                                                   "if self\\.chosen\\?\\.key == key \\{ self\\.chosen = fresh \\}",
                                                   "if self\\.best\\?\\.key == key \\{ self\\.best = fresh \\}"],
                                   "mustNotContain": ["dep != sched"]]
        XCTAssertEqual(try HostGrepTests.problems(want, go), [])
        let store: String = try TravelFiles.source("ios/App/TripUpdatesStore.swift")
        let first: [String: Any] = ["method": "withFirst", "file": "ios/App/TripUpdatesStore.swift", "within": "func withFirst\\(of o: DoorTrip\\)",
                                    "mustContain": ["DoorTrip\\(rides: \\[o\\.first\\] \\+ rides\\.dropFirst\\(\\), start: o\\.start, end: end\\)"],
                                    "mustNotContain": [String]()]
        XCTAssertEqual(try HostGrepTests.problems(first, store), [])
        let answeredIn: [String: Any] = ["method": "answered", "file": "ios/App/TripUpdatesStore.swift", "within": "func answered\\(in list",
                                         "mustContain": ["ChosenRide\\.asAnswered\\(self, in: list, key: \\\\\\.key, firstKey: \\\\\\.first\\.key"],
                                         "mustNotContain": [String]()]
        XCTAssertEqual(try HostGrepTests.problems(answeredIn, store), [])
        let transit: String = try TravelFiles.source("ios/App/Transit.swift")
        let stops: [String: Any] = ["method": "boardStops", "file": "ios/App/Transit.swift", "within": "static func boardStops\\(",
                                    "mustContain": ["let rt: Bool = \\(l\\[\"realTime\"\\] as\\? Bool\\) \\?\\? false", "s\\.live = live"],
                                    "mustNotContain": [String]()]
        XCTAssertEqual(try HostGrepTests.problems(stops, transit), [])
    }

    /// Plan lines print their clock times rounded to the whole second first (`TC.Dock.hhmm`), as Android's Keys.kt:
    /// a start at x:59.6 s is the next minute on both platforms.
    func test_planLinesRoundTheirTimes() {
        var s = TC.State()
        let tr = TC.DoorTripIn(rides: [TC.DoorTripIn.Ride(trip: "TBUS5A", line: "5", kind: "bus", from: "stop:a", dep: t0 + 300,
                                                          arr: t0 + 959.5)],
                               start: t0 + 59.6)
        func lines(_ e: TC.Event) -> [String] {
            TC.step(&s, e).effects.compactMap { if case .log(_, let l) = $0 { return l }; return nil }
        }
        let ask: [String] = lines(.user(TC.UserIn(t: t0, ask: TC.UserIn.Ask(mode: "leave", at: t0 + 59.5), tz: 3600)))
        XCTAssertEqual(ask, ["ride plan · ask leave 15:41"])
        let answer: [String] = lines(.dock(TC.DockIn(t: t0 + 1, tz: 3600, trips: [tr], best: 0, source: "plan")))
        XCTAssertEqual(answer, ["ride plan · answer 1 trip · best 5·US5A 15:41"])
        let take: [String] = lines(.user(TC.UserIn(t: t0 + 2, take: tr, tz: 3600)))
        XCTAssertEqual(take, ["ride plan · take 5·US5A 15:41→15:56 · docked as watch"])
        XCTAssertEqual(TC.Dock.hhmm(t0 + 59.4, 3600), "15:40")
        XCTAssertEqual(TC.Dock.hhmm(t0 + 59.5, 3600), "15:41")
    }
}
