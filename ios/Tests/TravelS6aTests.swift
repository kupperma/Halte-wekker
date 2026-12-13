import XCTest

/// S6a's dock machine (SPEC 4.12, 4.7) run through `TC.step`: the best fix, the at-stop bit, one state for the dock
/// and the chosen page, "gone" only when Reach says left (INV-25), no location never "ended" (INV-28), one
/// `ride dock ·` line per change (dock-19), and the dock's own look never taken as an answer.
final class TravelS6aTests: XCTestCase {
    private let t0: Double = 1_797_000_000
    private var dep: Double { t0 + 1_800 }
    private var door: TC.DoorTripIn {
        TC.DoorTripIn(rides: [TC.DoorTripIn.Ride(trip: "T305", line: "305", kind: "bus", from: "S1", dep: dep, arr: dep + 900)],
                      start: dep - 600, end: dep + 1_200)
    }

    private func live(metres: Double?, acc: Double = 10, age: Double = 5, permission: String = "always", ended: Bool = false,
                      liveAt: Double? = nil, asOf: Double? = nil) -> TC.DockLive {
        let time = TC.TimeIn(owner: "T305", stopKey: "S1", at: liveAt ?? dep, scheduled: dep, kind: .dep,
                             source: .transitous, asOf: liveAt != nil ? asOf : nil)
        let ride = TC.DockLive.Ride(key: TC.Keys.rideKey(trip: "T305", dep: dep, from: "S1"), line: "305", kind: .bus,
                                    from: TC.ChangeIn.Stop(name: "Plein", key: "S1"), depTimes: [time], arrSched: dep + 900)
        let fixes: [TC.DockLive.Fix] = metres.map { [TC.DockLive.Fix(metres: $0, acc: acc, age: age)] } ?? []
        return TC.DockLive(tripKey: TC.Keys.tripKey(door), rides: [ride], end: dep + 1_200, you: TC.DockLive.You(fixes: fixes),
                           permission: permission, ended: ended, toName: "home")
    }

    private func docked() -> TC.State {
        var s = TC.State()
        _ = TC.step(&s, .user(TC.UserIn(t: t0, take: door, tz: 3600)))
        return s
    }

    private func look(_ s: inout TC.State, at t: Double, _ l: TC.DockLive) -> TC.Step {
        TC.step(&s, .dock(TC.DockIn(t: t, tz: 3600, source: "dock", live: l)))
    }

    private func dockLines(_ r: TC.Step) -> [String] {
        r.effects.compactMap { e in
            if case .log(_, let l) = e, l.hasPrefix("ride dock ·") { return l }
            return nil
        }
    }

    // MARK: Reach.best and the at-stop bit (SPEC 4.7)

    func test_bestFixTiers() {
        typealias F = TC.DockLive.Fix
        // the newest good fix, never an older one
        let a = TC.DockReach.best([F(metres: 300, acc: 20, age: 50), F(metres: 100, acc: 30, age: 10)])
        XCTAssertEqual(a?.fix.metres, 100)
        XCTAssertEqual(a?.rough, false)
        // only rough ones: the newest rough, said rough
        let b = TC.DockReach.best([F(metres: 400, acc: 250, age: 100), F(metres: 500, acc: 280, age: 30)])
        XCTAssertEqual(b?.fix.metres, 500)
        XCTAssertEqual(b?.rough, true)
        // a good one beats a newer rough one
        let c = TC.DockReach.best([F(metres: 80, acc: 90, age: 55), F(metres: 900, acc: 280, age: 1)])
        XCTAssertEqual(c?.fix.metres, 80)
        // too old or too rough: none
        XCTAssertNil(TC.DockReach.best([F(metres: 50, acc: 350, age: 5), F(metres: 50, acc: 50, age: 130)]))
    }

    func test_atStopBand() {
        XCTAssertTrue(TC.DockReach.atStop(was: false, metres: 120))
        XCTAssertFalse(TC.DockReach.atStop(was: false, metres: 150))
        XCTAssertTrue(TC.DockReach.atStop(was: true, metres: 200))
        XCTAssertFalse(TC.DockReach.atStop(was: true, metres: 201))
        XCTAssertTrue(TC.DockReach.atStop(was: true, metres: nil), "no fix keeps it")
    }

    // MARK: one machine (dock-14, dock-20, INV-26)

    func test_atStopIsOneBitWithHysteresis() throws {
        var s = docked()
        var r = look(&s, at: t0 + 60, live(metres: 900))
        XCTAssertEqual(r.frame.dock?.state, "watching")
        XCTAssertEqual(r.frame.dock?.look?.atStop, false)
        r = look(&s, at: t0 + 120, live(metres: 80))
        XCTAssertEqual(r.frame.dock?.state, "atStop")
        let l = try XCTUnwrap(r.frame.dock?.look)
        XCTAssertTrue(l.atStop)
        XCTAssertEqual(l.ring?.target, Int(dep), "at the stop the ring counts to the departure")
        XCTAssertTrue(l.sub.hasPrefix("At Plein"), l.sub)
        r = look(&s, at: t0 + 180, live(metres: 160))
        XCTAssertEqual(r.frame.dock?.state, "atStop", "between 120 and 200 m the bit is kept")
        r = look(&s, at: t0 + 240, live(metres: 260))
        XCTAssertEqual(r.frame.dock?.look?.atStop, false)
        XCTAssertNotEqual(r.frame.dock?.state, "atStop")
        XCTAssertTrue(r.violations.isEmpty, "\(r.violations)")
    }

    // MARK: gone only when Reach says left (INV-25, dock-3, F9)

    func test_mayBeLateNotGoneUntilGrace() {
        var s = docked()
        _ = look(&s, at: t0 + 60, live(metres: 90))
        var r = look(&s, at: dep + 120, live(metres: 90))
        XCTAssertEqual(r.frame.dock?.state, "mayBeLate")
        XCTAssertEqual(r.frame.dock?.look?.verdict, "mayBeLate")
        r = look(&s, at: dep + 300, live(metres: 90))
        XCTAssertEqual(r.frame.dock?.state, "mayBeLate", "not gone up to its time + 300 s")
        r = look(&s, at: dep + 301, live(metres: 90))
        XCTAssertEqual(r.frame.dock?.state, "gone")
        XCTAssertEqual(r.frame.dock?.look?.verdict, "left")
        XCTAssertTrue(r.violations.isEmpty, "\(r.violations)")
    }

    // MARK: no location (dock-10, INV-28)

    func test_deniedIsNeedsLocationNeverEnded() throws {
        var s = docked()
        let r = look(&s, at: t0 + 60, live(metres: nil, permission: "denied", ended: true))
        XCTAssertEqual(r.frame.dock?.state, "needsLocation")
        let l = try XCTUnwrap(r.frame.dock?.look)
        XCTAssertEqual(l.primary, "allowLocation")
        XCTAssertNil(l.ring)
        XCTAssertTrue(r.violations.isEmpty, "\(r.violations)")
    }

    // MARK: the log (dock-19, plan-16)

    func test_oneLinePerStateChange() {
        var s = docked()
        var r = look(&s, at: t0 + 60, live(metres: 900))
        var lines = dockLines(r)
        XCTAssertEqual(lines.count, 1, "\(lines)")
        XCTAssertTrue(lines.first?.hasPrefix("ride dock · none → watching · 305") ?? false, "\(lines)")
        XCTAssertTrue(lines.first?.hasSuffix(" · you 900 m (fix 5 s)") ?? false, "\(lines)")
        r = look(&s, at: t0 + 66, live(metres: 880))
        XCTAssertEqual(dockLines(r), [], "an unchanged state writes nothing")
        r = TC.step(&s, .clock(t: t0 + 72, tz: 3600))
        XCTAssertEqual(dockLines(r), [])
        r = look(&s, at: t0 + 120, live(metres: 80))
        lines = dockLines(r)
        XCTAssertEqual(lines.count, 1, "\(lines)")
        XCTAssertTrue(lines.first?.hasPrefix("ride dock · watching → atStop · ") ?? false, "\(lines)")
        // without a fix: "you ? m"
        var s2 = docked()
        let r2 = look(&s2, at: t0 + 60, live(metres: nil))
        XCTAssertTrue(dockLines(r2).first?.hasSuffix(" · you ? m") ?? false, "\(dockLines(r2))")
    }

    // MARK: the dock's own look is not an answer

    func test_liveLookIsNotAnAnswer() {
        var s = docked()
        let other = TC.DoorTripIn(rides: [TC.DoorTripIn.Ride(trip: "T306", line: "306", from: "S1", dep: dep + 600)])
        _ = TC.step(&s, .dock(TC.DockIn(t: t0 + 30, tz: 3600, trips: [door, other], best: 0, source: "dock")))
        let key: String = TC.Keys.tripKey(door)
        let r = look(&s, at: t0 + 60, live(metres: 900))
        XCTAssertEqual(r.frame.dock?.best, key, "the last answer's best stays")
        XCTAssertEqual(r.frame.dock?.inAnswer, true)
        XCTAssertFalse(r.effects.contains { if case .want = $0 { return true }; return false }, "no want for a live look")
        XCTAssertEqual(r.frame.dock?.tripKey, key)
    }

    // MARK: S5 stays as it was without an S6a input

    func test_noLookWithoutLiveInput() {
        var s = TC.State()
        let r = TC.step(&s, .user(TC.UserIn(t: t0, take: door, tz: 3600)))
        XCTAssertNil(r.frame.dock?.look)
        XCTAssertEqual(dockLines(r), [])
        // a live input for another trip is not this one's
        var l = live(metres: 50)
        l.tripKey = "T999|1|S9"
        let r2 = look(&s, at: t0 + 60, l)
        XCTAssertNil(r2.frame.dock?.look)
    }
}
