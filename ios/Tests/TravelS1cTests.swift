import XCTest

/// S1c (SPEC 6 S1c, 4.3 rules 2, 4, 6, 8, 11, 4.5, INV-01/06/07): NS's "ends early" cut, the vehicle's own kind and
/// source, and the projections of the ride screen, the current tab, the live-bus sheet, friends and the live link. The
/// IC of own-calls-vectors.json (Breda, Tilburg, 's-Hertogenbosch, Oss, Nijmegen, Zwolle) on a leg Breda → Nijmegen.
/// Synthetic times on the base day; the shared cases are in docs/travel (tc-ride, tc-project, tc-inv, tc-scenarios-s1c).
final class TravelS1cTests: XCTestCase {
    private let t0: Double = 1_797_000_000

    private func calls() -> [TC.RideIn.Call] {
        [TC.RideIn.Call(name: "Breda", key: "stop:breda", lat: 51.595234, lon: 4.779853, arr: t0 - 60, sched: t0 - 60),
         TC.RideIn.Call(name: "Tilburg", key: "stop:tilburg", lat: 51.560562, lon: 5.083632, arr: t0 + 900, sched: t0 + 900),
         TC.RideIn.Call(name: "'s-Hertogenbosch", key: "stop:shertogenbosch", lat: 51.690327, lon: 5.293951,
                        arr: t0 + 1980, sched: t0 + 1980),
         TC.RideIn.Call(name: "Oss", key: "stop:oss", lat: 51.765186, lon: 5.531079, arr: t0 + 2940, sched: t0 + 2940),
         TC.RideIn.Call(name: "Nijmegen", key: "stop:nijmegen", lat: 51.844013, lon: 5.853047, arr: t0 + 3900, sched: t0 + 3900),
         TC.RideIn.Call(name: "Zwolle", key: "stop:zwolle", lat: 52.50454, lon: 6.091076, arr: t0 + 8580, sched: t0 + 8580)]
    }

    /// Riding the planned IC to Nijmegen; `cut`: NS says it ends at this stop today (owned by `cutOwner`).
    private func ride(_ t: Double, cut: String? = nil, cutKey: String = "", cutOwner: String = "T-IC-A",
                      kind: TC.Kind = .train, line: String = "IC", title: String = "Intercity", choosing: Int = 1,
                      times: [TC.TimeIn] = [], source: TC.TimeIn.Feed? = nil) -> TC.RideIn {
        let breda = TC.StopRef(name: "Breda", key: "stop:breda", lat: 51.595234, lon: 4.779853)
        let nijmegen = TC.StopRef(name: "Nijmegen", key: "stop:nijmegen", lat: 51.844013, lon: 5.853047)
        let leg = TC.RideIn.Leg(from: breda, to: nijmegen, kind: .train, line: "IC", plannedTripId: "T-IC-A",
                                plannedDep: t0 - 60, plannedArr: t0 + 3900, headsign: "Zwolle")
        var r = TC.RideIn(t: t, tz: 3600, legNo: 0, legCount: 1, leg: leg, times: times, straightM: 70000,
                          routeVersion: 1, choosing: choosing)
        r.vehicle = TC.RideIn.Vehicle(tripId: "T-IC-A", line: line, kind: kind, headsign: "Zwolle", title: title,
                                      how: "gps", source: source)
        r.calls = TC.RideIn.Calls(owner: "T-IC-A", asOf: t0 - 30, origin: .fetched, list: calls())
        if let c = cut { r.cutAt = TC.RideIn.CutAt(owner: cutOwner, stopKey: cutKey, name: c) }
        return r
    }

    private func live(_ at: Double, scheduled: Double, asOf: Double) -> TC.TimeIn {
        TC.TimeIn(owner: "T-IC-A", callIndex: 4, stopKey: "stop:nijmegen", at: at, scheduled: scheduled, kind: .arr,
                  source: .ns, asOf: asOf, origin: .fetched)
    }

    // MARK: rule 2, 4, 6: the cut

    /// NS says the IC ends at 's-Hertogenbosch: its calls end there, Nijmegen is not among them, the frame says so in
    /// the "ends at" words and titles, with no time, no metres and no countdown anywhere.
    func test_endsEarlyCutsTheCalls() {
        var s = TC.State()
        let st = TC.step(&s, .ride(ride(t0 + 600, cut: "'s-Hertogenbosch")))
        XCTAssertEqual(st.violations, [])
        let r = st.frame.ride
        XCTAssertEqual(r?.to.calls, TC.RideFrame.Calls.no)
        XCTAssertEqual(r?.to.cutAt, "'s-Hertogenbosch")
        XCTAssertNil(r?.arrival)
        XCTAssertNil(r?.metres)
        XCTAssertEqual(r?.words, "This train ends at 's-Hertogenbosch today")
        XCTAssertEqual(r?.lockTitle, "Intercity · ends at 's-Hertogenbosch today")
        XCTAssertEqual(r?.dockTitle, "Intercity · ends at 's-Hertogenbosch today")
        let hero = TC.Project.rideHero(st.frame, now: t0 + 600)
        XCTAssertEqual(hero?.calling, false)
        XCTAssertNil(hero?.countdown)
        XCTAssertNil(hero?.arrival)
        XCTAssertEqual(hero?.words, "This train ends at 's-Hertogenbosch today")
        XCTAssertNil(TC.Project.friends(st.frame)?.to)
        XCTAssertNil(TC.Project.liveLink(st.frame)?.eta)
        XCTAssertEqual(TC.Project.tab(st.frame)?.calling, false)
        XCTAssertNil(TC.Project.tab(st.frame)?.to)
    }

    /// By the stop's key first, searched after the board call; a cut after your stop leaves your stop calling.
    func test_cutByKeyAndAfterYourStop() {
        let oss = TC.RideIn.CutAt(owner: "T-IC-A", stopKey: "stop:oss", name: "Oss")
        XCTAssertEqual(TC.Ride.cutIndex(calls: calls(), cutAt: oss, vehicleKey: "T-IC-A", board: 0), 3)
        // by name when the key is not among the calls
        let byName = TC.RideIn.CutAt(owner: "T-IC-A", stopKey: "stop:other", name: "Oss")
        XCTAssertEqual(TC.Ride.cutIndex(calls: calls(), cutAt: byName, vehicleKey: "T-IC-A", board: 0), 3)
        // the board call itself, or a call before it, is no cut
        let breda = TC.RideIn.CutAt(owner: "T-IC-A", stopKey: "stop:breda", name: "Breda")
        XCTAssertEqual(TC.Ride.cutIndex(calls: calls(), cutAt: breda, vehicleKey: "T-IC-A", board: 0), -1)
        XCTAssertEqual(TC.Ride.cutIndex(calls: calls(), cutAt: oss, vehicleKey: "T-IC-A", board: 3), -1)
        var s = TC.State()
        let st = TC.step(&s, .ride(ride(t0 + 600, cut: "Zwolle", cutKey: "stop:zwolle")))
        XCTAssertEqual(st.frame.ride?.to.calls, .yes)
        XCTAssertNil(st.frame.ride?.to.cutAt)
        XCTAssertNil(st.frame.ride?.words)
    }

    /// Another trip's notice, or a stop not among the calls: nothing is cut.
    func test_otherOwnerOrUnknownStopCutsNothing() {
        let other = TC.RideIn.CutAt(owner: "T-IC-B", name: "'s-Hertogenbosch")
        XCTAssertEqual(TC.Ride.cutIndex(calls: calls(), cutAt: other, vehicleKey: "T-IC-A", board: 0), -1)
        let unknown = TC.RideIn.CutAt(owner: "T-IC-A", name: "Utrecht Centraal")
        XCTAssertEqual(TC.Ride.cutIndex(calls: calls(), cutAt: unknown, vehicleKey: "T-IC-A", board: 0), -1)
        XCTAssertEqual(TC.Ride.cutIndex(calls: nil, cutAt: unknown, vehicleKey: "T-IC-A", board: 0), -1)
        var s = TC.State()
        let st = TC.step(&s, .ride(ride(t0 + 600, cut: "'s-Hertogenbosch", cutOwner: "T-IC-B")))
        XCTAssertEqual(st.frame.ride?.to.calls, .yes)
        XCTAssertNil(st.frame.ride?.to.cutAt)
    }

    /// A bus ends early in the bus words.
    func test_cutWordsForABus() {
        XCTAssertEqual(TC.Ride.cutWords(isTrain: false, cut: "Oss"), "This bus ends at Oss today")
        XCTAssertEqual(TC.Ride.cutTitle(title: "Bus 305", cut: "Oss"), "Bus 305 · ends at Oss today")
    }

    // MARK: rule 8, 11: kind and source (the shared cases are tc-ride-vectors.json kind / source)

    /// A replacement bus on a train leg: the frame's kind is the bus's, the kicker says bus, the Live Activity is not a
    /// train, and INV-07 holds against the snapshot's vehicle.
    func test_replacementBusIsABus() {
        var s = TC.State()
        let input = ride(t0 + 600, kind: .replacementBus, line: "IC", title: "Bus", choosing: 2, source: .transitous)
        let st = TC.step(&s, .ride(input))
        XCTAssertEqual(st.violations, [])
        XCTAssertEqual(st.frame.ride?.vehicle.kind, .replacementBus)
        XCTAssertEqual(st.frame.ride?.vehicle.source, .transitous)
        XCTAssertEqual(st.frame.ride?.kicker, "Checking which bus")
        XCTAssertEqual(TC.Project.activity(st.frame, now: t0 + 600, legacyChange: nil)?.isTrain, false)
        XCTAssertEqual(TC.Inv.check(frame: st.frame, effects: [], vehicle: input.vehicle), [])
    }

    /// INV-07: a frame whose kind is not the vehicle's is found and made again from the snapshot's vehicle; a kicker
    /// that says train on a bus is found too. Without the vehicle input it is not checked.
    func test_inv07() {
        var s = TC.State()
        let input = ride(t0 + 600, kind: .replacementBus, line: "IC", title: "Bus", choosing: 2)
        let st = TC.step(&s, .ride(input))
        var bad = st.frame
        bad.ride?.vehicle.kind = .train
        bad.ride?.vehicle.title = "Intercity"
        bad.ride?.kicker = "Checking which train"
        let v = TC.Inv.check(frame: bad, effects: [], vehicle: input.vehicle)
        XCTAssertEqual(v.map(\.inv), ["INV-07"])
        let fixed = TC.Inv.repair(frame: bad, violations: v, vehicle: input.vehicle)
        XCTAssertEqual(fixed.ride?.vehicle.kind, .replacementBus)
        XCTAssertEqual(fixed.ride?.vehicle.title, "Bus")
        XCTAssertEqual(fixed.ride?.kicker, "Checking which bus")
        XCTAssertEqual(TC.Inv.check(frame: fixed, effects: [], vehicle: input.vehicle), [])
        XCTAssertEqual(TC.Inv.check(frame: bad, effects: []).map(\.inv), [])
        XCTAssertEqual(TC.Inv.repairWords("INV-07"), "recomputed")
    }

    // MARK: 4.5 projections (the shared cases are tc-project-vectors.json rideHero / tab / bus / friends / liveLink)

    /// A fresh NS time 3 min late: every surface shows the frame's arrival; the hero and tab say "+3", friends and the
    /// live link late 3.
    func test_liveLateOnEverySurface() {
        var s = TC.State()
        let at: Double = t0 + 3900 + 180
        let st = TC.step(&s, .ride(ride(t0 + 600, times: [live(at, scheduled: t0 + 3900, asOf: t0 + 590)])))
        XCTAssertEqual(st.violations, [])
        let f = st.frame
        let want: Int = Int(at)
        XCTAssertEqual(f.ride?.arrival?.at, want)
        let hero = TC.Project.rideHero(f, now: t0 + 600)
        XCTAssertEqual(hero?.arrival, want)
        XCTAssertEqual(hero?.label, "+3")
        XCTAssertEqual(hero?.delay, 3)
        XCTAssertEqual(hero?.delayWords, "3 min late")
        XCTAssertEqual(hero?.how, "gps")
        XCTAssertEqual(hero?.countdown?.unit, "min")
        let tab = TC.Project.tab(f)
        XCTAssertEqual(tab?.arrival, want)
        XCTAssertEqual(tab?.label, "+3")
        XCTAssertEqual(tab?.kicker, hero?.kicker)
        XCTAssertEqual(tab?.to, "Nijmegen")
        XCTAssertEqual(TC.Project.friends(f), TC.Project.Share(to: "Nijmegen", eta: want, late: 3, pageLate: 3))
        XCTAssertEqual(TC.Project.liveLink(f), TC.Project.friends(f))
        let shown = TC.Project.shown(f, now: t0 + 600)
        XCTAssertEqual([shown.dockRide, shown.activity, shown.notification, shown.rideHero, shown.tab, shown.friends,
                        shown.liveLink], Array(repeating: want, count: 7))
    }

    /// A last live time on time: lateness counts from 60 s on a known vehicle (rule 6), so the ride shows its timetable;
    /// no "on time" anywhere; friends and the live link send no lateness (DoD).
    func test_lastLiveOnTimeSaysNothing() {
        var s = TC.State()
        let st = TC.step(&s, .ride(ride(t0 + 600, times: [live(t0 + 3900, scheduled: t0 + 3900, asOf: t0 + 300)])))
        XCTAssertEqual(st.violations, [])
        XCTAssertNotEqual(st.frame.ride?.arrival?.source, .live)
        let hero = TC.Project.rideHero(st.frame, now: t0 + 600)
        XCTAssertNotEqual(hero?.label, "on time")
        XCTAssertNil(hero?.delayWords)
        let share = TC.Project.liveLink(st.frame)
        XCTAssertNil(share?.late)
        XCTAssertNil(share?.pageLate)
    }

    /// The share rule (4.5) and the page's minutes.
    func test_shareLate() {
        func view(_ source: TC.TimeView.Source, _ d: Int?) -> TC.TimeView {
            TC.TimeView(at: 100, scheduled: 100, source: source, feed: nil, asOf: nil, ageS: nil, live: source == .live,
                        stale: source == .lastLive, delayMin: d, label: TC.Time.label(source, d))
        }
        XCTAssertEqual(TC.Project.shareLate(view(.live, 0)), 0)
        XCTAssertEqual(TC.Project.shareLate(view(.live, -2)), -2)
        XCTAssertNil(TC.Project.shareLate(view(.lastLive, 0)))
        XCTAssertEqual(TC.Project.shareLate(view(.lastLive, 4)), 4)
        XCTAssertEqual(TC.Project.shareLate(view(.late, -1)), -1)
        XCTAssertNil(TC.Project.shareLate(view(.timetable, 0)))
        XCTAssertNil(TC.Project.shareLate(view(.plan, 0)))
        XCTAssertNil(TC.Project.shareLate(nil))
        XCTAssertEqual(TC.Project.pageLate(0, live: true), 0)
        XCTAssertEqual(TC.Project.pageLate(-2, live: true), 0)
        XCTAssertNil(TC.Project.pageLate(-2, live: false))
        XCTAssertEqual(TC.Project.pageLate(4, live: false), 4)
        XCTAssertEqual(TC.Project.pageLate(900, live: true), 600)
        XCTAssertNil(TC.Project.pageLate(nil, live: true))
    }

    /// The live-bus sheet (live-11): the ride's own vehicle at the ride's own stop shows the hero's time, label and
    /// words; any other says "on time" only from a live time, and nothing from a timetable one. iOS host: the ride's own
    /// vehicle at another stop (where you got on) shows its printed time.
    func test_busSheet() {
        var s = TC.State()
        let at: Double = t0 + 3900 + 120
        let st = TC.step(&s, .ride(ride(t0 + 600, times: [live(at, scheduled: t0 + 3900, asOf: t0 + 590)])))
        let hero = TC.Project.rideHero(st.frame, now: t0 + 600)
        let own = TC.Project.bus(st.frame, now: t0 + 600,
                                 sheet: TC.Project.Sheet(key: "T-IC-A", at: Int(t0 + 3900), live: false, delayMin: nil,
                                                         stopName: "Nijmegen"))
        XCTAssertEqual(own, TC.Project.Bus(own: true, arrival: Int(at), label: "+2", kicker: hero?.kicker, delay: 2,
                                           words: "2 min late"))
        let printed = TC.Project.Sheet(key: "B-305", at: Int(t0 + 600), live: false, delayMin: nil, stopName: "Stop A")
        XCTAssertEqual(TC.Project.bus(st.frame, now: t0 + 600, sheet: printed),
                       TC.Project.Bus(own: false, arrival: Int(t0 + 600), label: "timetable", kicker: nil, delay: nil,
                                      words: nil))
        var liveSheet = printed
        liveSheet.live = true
        liveSheet.delayMin = 0
        XCTAssertEqual(TC.Project.bus(st.frame, now: t0 + 600, sheet: liveSheet).words, "on time")
        liveSheet.delayMin = 4
        XCTAssertEqual(TC.Project.bus(st.frame, now: t0 + 600, sheet: liveSheet).words, "4 min late")
        var later = printed
        later.delayMin = 4
        XCTAssertNil(TC.Project.bus(st.frame, now: t0 + 600, sheet: later).words)
        var board = printed
        board.key = "T-IC-A"
        board.stopName = "Breda"
        XCTAssertEqual(TC.Project.bus(st.frame, now: t0 + 600, sheet: board).own, false)
    }

    // MARK: review fixes (the host's way on, the off-plan card and the tab footer on an NS cut)

    /// NS says the planned IC to Nijmegen ends at 's-Hertogenbosch while the trip's answer still lists all its stops.
    /// The legacy better-stop look found Nijmegen among those stops ("it calls there"), so it never looked for a way on
    /// from the stops the train reaches and the off-plan card spun "Finding the best way…" for good. On the frame's cut
    /// calls Nijmegen is not found, the look is the "doesn't stop there" one, and it has stops to plan from.
    func test_wayOnLookStopsAtTheCut() {
        var s = TC.State()
        let st = TC.step(&s, .ride(ride(t0 + 600, cut: "'s-Hertogenbosch")))
        let now = Date(timeIntervalSince1970: t0 + 600)
        let nijmegen = GeoPoint(lat: 51.844013, lon: 5.853047)
        func stay(_ list: [TC.RideIn.Call]) -> [TrainRules.StayCall] {
            list.map { TrainRules.StayCall(name: $0.name, p: GeoPoint(lat: $0.lat ?? 0, lon: $0.lon ?? 0),
                                           arrival: $0.arr.map { Date(timeIntervalSince1970: $0) }) }
        }
        XCTAssertEqual(TrainRules.callAt(nijmegen, name: "Nijmegen", in: stay(calls()), now: now), 4)   // the old look
        let cut = TravelSnap.lookCalls(calls(), names: \.name, frame: st.frame.ride, tripId: "T-IC-A", legIndex: 0)
        XCTAssertEqual(cut.map(\.name), ["Breda", "Tilburg", "'s-Hertogenbosch"])
        XCTAssertNil(TrainRules.callAt(nijmegen, name: "Nijmegen", in: stay(cut), now: now))
        let oss = GeoPoint(lat: 51.765186, lon: 5.531079)
        let picks = OwnCalls.picks(calls: stay(cut), stop: -1, offPlan: true, dest: oss, now: now)
        XCTAssertFalse(picks.isEmpty)
        XCTAssertTrue(picks.allSatisfy { $0 >= 1 && $0 <= 2 }, "only stops still to come up to the cut: \(picks)")
        // no cut, another vehicle's frame or another leg's: all its calls, as before
        let calling = TC.step(&s, .ride(ride(t0 + 610)))
        XCTAssertEqual(TravelSnap.lookCalls(calls(), names: \.name, frame: calling.frame.ride, tripId: "T-IC-A", legIndex: 0).count, 6)
        XCTAssertEqual(TravelSnap.lookCalls(calls(), names: \.name, frame: st.frame.ride, tripId: "T-OTHER", legIndex: 0).count, 6)
        XCTAssertEqual(TravelSnap.lookCalls(calls(), names: \.name, frame: st.frame.ride, tripId: "T-IC-A", legIndex: 1).count, 6)
        XCTAssertEqual(TravelSnap.lookCalls(calls(), names: \.name, frame: nil, tripId: "T-IC-A", legIndex: 0).count, 6)
    }

    /// The off-plan card's line: a spinner only while the look runs; none found says so; no look running and none
    /// answered says nothing more than the frame's words (never a spinner that doesn't end).
    func test_offPlanCardSpinsOnlyWhileLooking() {
        XCTAssertEqual(RidePick.offPlanLine(offer: true, looking: true, none: true), .offer)
        XCTAssertEqual(RidePick.offPlanLine(offer: false, looking: true, none: true), .looking)
        XCTAssertEqual(RidePick.offPlanLine(offer: false, looking: false, none: true), .none)
        XCTAssertEqual(RidePick.offPlanLine(offer: false, looking: false, none: false), .quiet)
    }

    /// The current tab's footer on a cut says NS's words ("ends at … today"), not "doesn't stop there".
    func test_footerSaysTheCut() {
        var s = TC.State()
        let words: String? = TC.step(&s, .ride(ride(t0 + 600, cut: "'s-Hertogenbosch"))).frame.ride?.words
        XCTAssertEqual(RideTabs.offFooter(isTrain: true, stop: "Nijmegen", cutWords: words),
                       "This train ends at 's-Hertogenbosch today")
        XCTAssertEqual(RideTabs.offFooter(isTrain: true, stop: "Nijmegen", cutWords: nil),
                       "No change at Nijmegen: this train doesn’t stop there")
    }

    /// INV-01 over the S1c surfaces: a surface that shows another time is found; one not named is not checked.
    func test_inv01NamesTheSurface() {
        var s = TC.State()
        let at: Double = t0 + 3900 + 180
        let st = TC.step(&s, .ride(ride(t0 + 600, times: [live(at, scheduled: t0 + 3900, asOf: t0 + 590)])))
        let a: Int = Int(at)
        let shown = TC.Project.Shown(dockRide: a, activity: a, notification: a, rideHero: a, tab: a + 60, friends: a,
                                     liveLink: a)
        let v = TC.Inv.inv01(st.frame, shown: shown)
        XCTAssertEqual(v?.inv, "INV-01")
        XCTAssertEqual(v?.detail, "tab differ")
        XCTAssertNil(TC.Inv.inv01(st.frame, shown: shown.only([.dockRide, .rideHero])))
        XCTAssertNil(TC.Inv.inv01(st.frame, shown: TC.Project.shown(st.frame, now: t0 + 600)))
    }
}
