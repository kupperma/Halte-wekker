import XCTest

/// S5 (plan-18, SPEC 3.2, 3.8): the core's `ride plan ·` lines reach the field log and its Memo reaches
/// `TravelMemoStore`, through `TravelHost.send` (`TravelRoute`, tested here); the Memo comes back for `restore` at launch.
final class TravelHostTests: XCTestCase {
    private func trip(_ id: String, dep: Double) -> TC.DoorTripIn {
        TC.DoorTripIn(rides: [TC.DoorTripIn.Ride(trip: id, line: "L", kind: "bus", from: "S1", dep: dep, arr: dep + 900)])
    }

    /// plan-18: an ask, Plan's answer (once, however often the same answer comes) and the take each write one
    /// `ride plan ·` line as `.log` effects that `TravelHost` writes to the field log; the Memo after the take holds the
    /// taken key and goes to `TravelMemoStore`.
    func test_logEffectsWritten() throws {
        var s = TC.State()
        let t0: Double = 30_000
        var lines: [String] = []
        var memos: [TC.Memo] = []
        func run(_ e: TC.Event) {
            let o: TravelRoute.Out = TravelRoute.split(TC.step(&s, e).effects)
            lines += o.logs.filter { $0.kind == .ride }.map(\.line)
            if let m = o.memo { memos.append(m) }
            XCTAssertTrue(o.rest.allSatisfy { if case .log = $0 { return false }; if case .memo = $0 { return false }; return true })
        }
        let a = trip("A", dep: t0 + 2400), b = trip("B", dep: t0 + 3000)
        run(.user(TC.UserIn(t: t0, ask: TC.UserIn.Ask(mode: "leave", at: t0 + 1800), tz: 0)))
        run(.dock(TC.DockIn(t: t0 + 5, tz: 0, trips: [a, b], best: 0, source: "plan")))
        run(.dock(TC.DockIn(t: t0 + 6, tz: 0, trips: [a, b], best: 0, source: "plan")))
        run(.user(TC.UserIn(t: t0 + 10, take: b, tz: 0)))
        let plan: [String] = lines.filter { $0.hasPrefix("ride plan · ") }
        XCTAssertEqual(plan.count, 3, "\(plan)")
        if plan.count == 3 {
            XCTAssertTrue(plan[0].hasPrefix("ride plan · ask leave "), plan[0])
            XCTAssertTrue(plan[1].hasPrefix("ride plan · answer 2 trips · best " + TC.Keys.short(a) + " "), plan[1])
            XCTAssertTrue(plan[2].hasPrefix("ride plan · take " + TC.Keys.short(b) + " "), plan[2])
            XCTAssertTrue(plan[2].hasSuffix(" · docked as watch"), plan[2])
        }
        XCTAssertEqual(memos.last?.tripKey, TC.Keys.tripKey(b))
        XCTAssertEqual(memos.last?.version, 1)
        // (S6a, dock-19) the dock's look (`GoStore.sendLook`, no trips): one `ride dock ·` line per change of state,
        // verdict or ask, written as the other ride lines are; an unchanged look writes none
        func look(_ m: Double) -> TC.DockLookIn { TC.DockLookIn(fixes: [TC.DockLookIn.Fix(metres: m, acc: 10, age: 2)]) }
        run(.dock(TC.DockIn(t: t0 + 2300, tz: 0, answer: false, look: look(600))))
        run(.dock(TC.DockIn(t: t0 + 2310, tz: 0, answer: false, look: look(590))))
        run(.dock(TC.DockIn(t: t0 + 2320, tz: 0, answer: false, look: look(90))))
        let dock: [String] = lines.filter { $0.hasPrefix("ride dock · ") }
        XCTAssertEqual(dock.count, 2, "\(dock)")
        if dock.count == 2 {
            XCTAssertTrue(dock[0].hasPrefix("ride dock · none → watching · L·B "), dock[0])
            XCTAssertTrue(dock[0].hasSuffix(" · you 600 m (fix 2 s)"), dock[0])
            XCTAssertTrue(dock[1].hasPrefix("ride dock · watching → atStop · "), dock[1])
        }
        XCTAssertEqual(lines.filter { $0.hasPrefix("ride plan · ") }.count, 3, "a look is no answer: no plan line")

        // TravelHost.send hands every log line to the field log and the Memo to its store; launch restores it first.
        let host: String = try TravelFiles.source("ios/App/TravelHost.swift")
        let send: [String: Any] = ["method": "send", "file": "ios/App/TravelHost.swift", "within": "func send\\(",
                                   "mustContain": ["TravelRoute\\.split\\(r\\.effects\\)",
                                                   "for l in o\\.logs \\{ FieldLog\\.shared\\.add\\(",
                                                   "if let m = o\\.memo \\{ TravelMemoStore\\.save\\(m\\) \\}",
                                                   "for w in o\\.wants \\{ GoStore\\.shared\\.want\\(w\\) \\}",
                                                   "for n in o\\.notices \\{ GoStore\\.shared\\.notice\\(n\\) \\}",
                                                   "return o\\.rest"],
                                   "mustNotContain": ["UserDefaults"]]
        XCTAssertEqual(try HostGrepTests.problems(send, host), [])
        let launch: [String: Any] = ["method": "init", "file": "ios/App/TravelHost.swift", "within": "private init\\(",
                                     "mustContain": ["TravelMemoStore\\.load\\(\\)", "send\\(\\.restore\\(TC\\.RestoreIn\\("],
                                     "mustNotContain": [String]()]
        XCTAssertEqual(try HostGrepTests.problems(launch, host), [])
    }

    /// The split keeps the order of lines, the last Memo of a step and every want; (S6b) the dock's notices go to
    /// GoStore's notice path, a ride's own notice (way on) back to its sender; other effects come back unchanged.
    func test_routeSplit() {
        let m1 = TC.Memo(version: 1), m2 = TC.Memo(tripKey: "k", version: 2)
        let w = TC.WantIn(what: "tripAnswer", rideKey: "r")
        let go: TC.Effect = .notice(id: "dock.timeToGo|T|1|s", kind: "go", title: "Time to go", body: "b")
        let wayOn: TC.Effect = .notice(id: "wayOn|k", kind: "wayOn", title: "t", body: "b")
        let o = TravelRoute.split([.log(kind: .ride, line: "a"), .memo(m1), .stopWatching(why: "x"), .want(w),
                                   .log(kind: .match, line: "b"), .memo(m2), go, wayOn])
        XCTAssertEqual(o.logs.map(\.line), ["a", "b"])
        XCTAssertEqual(o.logs.map(\.kind), [.ride, .match])
        XCTAssertEqual(o.memo, m2)
        XCTAssertEqual(o.wants, [w])
        XCTAssertEqual(o.notices, [go])
        XCTAssertEqual(o.rest, [.stopWatching(why: "x"), wayOn])
    }

    /// The Memo survives the store (the relaunch input): every field, the snapshot's rides included; nothing kept and
    /// an unreadable value read as none.
    func test_memoStoreRoundTrip() throws {
        let name = "TravelHostTests.memo"
        let d = try XCTUnwrap(UserDefaults(suiteName: name))
        d.removePersistentDomain(forName: name)
        defer { d.removePersistentDomain(forName: name) }
        XCTAssertNil(TravelMemoStore.load(from: d))
        let tr = TC.DoorTripIn(rides: [TC.DoorTripIn.Ride(trip: "T1", line: "L1", kind: "train", from: "S1", dep: 1000, at: 1060, arr: 2000),
                                   TC.DoorTripIn.Ride(trip: "T2", line: "L2", from: "S2", dep: 2400)],
                           start: 700, end: nil)
        let snap = TC.TripSnap(tr)
        let m = TC.Memo(tripKey: snap.key, snap: snap, planned: true, remind: snap.key, version: 3, plannedBy: ["user", "user"],
                        told: ["n1", "n2"], once: ["guard|INV-02|k"])
        TravelMemoStore.save(m, to: d)
        XCTAssertEqual(TravelMemoStore.load(from: d), m)
        XCTAssertEqual(TravelMemoStore.load(from: d)?.snap?.rides.last?.arr, nil)
        d.set(Data("x".utf8), forKey: TravelMemoStore.key)
        XCTAssertNil(TravelMemoStore.load(from: d))
    }
}
