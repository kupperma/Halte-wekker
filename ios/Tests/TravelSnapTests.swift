import XCTest

/// The ride snapshot's times and the core's target agree on the call (SPEC 4.3 rules 4-5; S1b review): the host stamps
/// a time with the index of your stop in the vehicle's calls (`TravelSnap`, the stop nearest the leg's stop, as
/// `noteWakeTrip` finds it), and the core targets the nearest call of the first run at the leg's stop after the board.
/// The stop list is the public one of docs/my-stop-vectors.json: the stop before yours is 344 m away, the next one
/// 440 m, so "the first call within 400 m" was the one before yours and every live time was left out.
final class TravelSnapTests: XCTestCase {
    private struct Line {
        var calls: [TC.RideIn.Call]
        var points: [GeoPoint]
        var board: Int
        var stop: TC.StopRef
    }

    private func line() throws -> Line {
        let url = Bundle(for: Self.self).url(forResource: "my-stop-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/my-stop-vectors.json")
        let o = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let raw = try XCTUnwrap(o["calls"] as? [[String: Any]])
        let pick = try XCTUnwrap((o["pick"] as? [[String: Any]])?.first)
        let s = try XCTUnwrap(pick["stop"] as? [String: Any])
        var calls: [TC.RideIn.Call] = []
        for (i, c) in raw.enumerated() {
            let lat = try XCTUnwrap(c["lat"] as? Double), lon = try XCTUnwrap(c["lon"] as? Double)
            calls.append(TC.RideIn.Call(name: c["name"] as? String ?? "", key: "c\(i)", lat: lat, lon: lon,
                                        arr: (c["arrival"] as? NSNumber)?.doubleValue))
        }
        let board = try XCTUnwrap(pick["from"] as? Int)
        let name = s["name"] as? String ?? ""
        let stop = TC.StopRef(name: name, key: "stop:yours", lat: s["lat"] as? Double, lon: s["lon"] as? Double)
        return Line(calls: calls, points: calls.map { GeoPoint(lat: $0.lat ?? 0, lon: $0.lon ?? 0) }, board: board, stop: stop)
    }

    /// `noteWakeTrip`'s "your stop" in an answer: the stop nearest the leg's stop, within 1500 m.
    private func mine(_ points: [GeoPoint], _ to: GeoPoint) -> Int? {
        guard let i = points.indices.min(by: { Geo.metres(points[$0], to) < Geo.metres(points[$1], to) }),
              Geo.metres(points[i], to) < 1500 else { return nil }
        return i
    }

    /// The leg's snapshot as `travelSnapshot` builds it: the vehicle's calls, its own answer at your stop (live, `delay`
    /// s late) and, optionally, OVapi's time for it.
    private func ride(_ l: Line, vehicle: String, planned: String, ovOnly: Bool = false) throws -> TC.RideIn {
        let to: GeoPoint = try XCTUnwrap(l.stop.point)
        let m: Int = try XCTUnwrap(mine(l.points, to))
        let sched: Double = try XCTUnwrap(l.calls[m].arr)
        let t: Double = sched - 300
        let wake = TravelSnap.Wake(owner: vehicle, arrival: ovOnly ? nil : sched + 180, asOf: ovOnly ? nil : t - 20,
                                   saved: false, stop: TravelSnap.pass(of: m, in: l.points))
        let ov: TravelSnap.Ov? = ovOnly ? TravelSnap.Ov(owner: vehicle, arrival: sched + 240, asOf: t - 30) : nil
        let times = TravelSnap.times(toKey: l.stop.key, sched: sched, wake: wake, ov: ov, callsOwner: vehicle, calls: l.points)
        let from = TC.StopRef(name: l.calls[l.board].name, key: "stop:from", lat: l.calls[l.board].lat, lon: l.calls[l.board].lon)
        let leg = TC.RideIn.Leg(from: from, to: l.stop, kind: .bus, line: "1", plannedTripId: planned,
                                plannedDep: l.calls[l.board].arr, plannedArr: sched, headsign: "Stop Z")
        var r = TC.RideIn(t: t, tz: 3600, leg: leg, times: times, straightM: 2400)
        r.vehicle = TC.RideIn.Vehicle(tripId: vehicle, line: "1", kind: .bus, headsign: "Stop Z", title: "Bus 1")
        r.calls = TC.RideIn.Calls(owner: vehicle, asOf: t - 20, origin: .fetched, list: l.calls)
        return r
    }

    private func frame(_ r: TC.RideIn, _ name: String) -> TC.RideFrame? {
        var s = TC.State()
        let step = TC.step(&s, .ride(r))
        XCTAssertEqual(step.violations, [], name + ": violations")
        XCTAssertFalse(step.effects.contains { e in
            if case .log(_, let line) = e { return line.contains("INV-02") }
            return false
        }, name + ": an INV-02 guard line")
        return step.frame.ride
    }

    /// The stop list really has the shape: the stop before yours within 400 m, the one after it not.
    func test_shape() throws {
        let l = try line()
        let to = try XCTUnwrap(l.stop.point)
        let m = try XCTUnwrap(mine(l.points, to))
        XCTAssertGreaterThan(m, l.board + 1)
        XCTAssertLessThanOrEqual(Geo.metres(l.points[m - 1], to), TrainRules.stayNear)
        XCTAssertGreaterThan(Geo.metres(l.points[m + 1], to), TrainRules.stayNear)
        XCTAssertEqual(OwnCalls.at(to, name: l.stop.name, in: TC.Ride.stayCalls(l.calls), from: l.board + 1), m - 1,
                       "the first call within 400 m is the stop before yours")
    }

    /// The host's index and the core's target are the same call, so the live time of another run of the line binds.
    func test_anotherRunBindsItsLiveTime() throws {
        let l = try line()
        let r = try ride(l, vehicle: "TBUS1b", planned: "TBUS1a")
        let to: GeoPoint = try XCTUnwrap(l.stop.point)
        let m: Int = try XCTUnwrap(mine(l.points, to))
        let sched: Double = try XCTUnwrap(l.calls[m].arr)
        let stamped: [Int?] = r.times.map(\.callIndex)
        XCTAssertEqual(stamped, [m], "the host stamps your stop's own call")
        let f = try XCTUnwrap(frame(r, "another run"))
        XCTAssertEqual(f.to.calls, .yes)
        XCTAssertEqual(f.to.index, m, "the core targets your stop, not the one 344 m before it")
        let a = try XCTUnwrap(f.arrival, "another run with its own live time has an arrival")
        XCTAssertEqual(a.source, .live)
        XCTAssertEqual(a.feed, .transitous)
        XCTAssertEqual(a.at, Int(sched) + 180)
        XCTAssertEqual(a.label, "+3")
    }

    /// The planned run: its live time, not the planner's.
    func test_plannedRunShowsLiveNotPlan() throws {
        let l = try line()
        let f = try XCTUnwrap(frame(try ride(l, vehicle: "TBUS1a", planned: "TBUS1a"), "planned run"))
        let a = try XCTUnwrap(f.arrival)
        XCTAssertEqual(a.source, .live)
        XCTAssertEqual(a.label, "+3")
    }

    /// OVapi's trip update (no live time from Transitous) binds to the same call.
    func test_ovapiTimeBinds() throws {
        let l = try line()
        let r = try ride(l, vehicle: "TBUS1b", planned: "TBUS1a", ovOnly: true)
        let f = try XCTUnwrap(frame(r, "ovapi"))
        let a = try XCTUnwrap(f.arrival)
        XCTAssertEqual(a.source, .live)
        XCTAssertEqual(a.feed, .ovapi)
        XCTAssertEqual(a.label, "+4")
    }

    /// A loop passing the leg's stop before the board and again after it: the core takes the pass after the board;
    /// the host's index of the first pass (the alarm's answer, rule A0) is left out, never shown as this pass's time.
    func test_loopTakesThePassAfterTheBoard() {
        let a = GeoPoint(lat: 51.60, lon: 5.50)
        var pts: [GeoPoint] = []
        for i in 0..<10 { pts.append(GeoPoint(lat: 51.60 + Double(i) * 0.01, lon: 5.40)) }
        pts[1] = a
        pts[9] = a
        let calls: [TrainRules.StayCall] = pts.enumerated().map { TrainRules.StayCall(name: "S\($0.offset)", p: $0.element, arrival: nil) }
        XCTAssertEqual(TC.Ride.targetIndex(a, name: "Stop A", in: calls, from: 4), 9)
        let pass = TravelSnap.pass(of: 1, in: pts)
        XCTAssertEqual(pass?.nth, 0)
        let w = TravelSnap.Wake(owner: "V", arrival: 1, asOf: 1, saved: false, stop: pass)
        XCTAssertEqual(TravelSnap.callIndex(owner: "V", wake: w, callsOwner: "V", calls: pts), 1)
        XCTAssertEqual(TravelSnap.pass(of: 9, in: pts)?.nth, 1)
        let w2 = TravelSnap.Wake(owner: "V", arrival: 1, asOf: 1, saved: false, stop: TravelSnap.pass(of: 9, in: pts))
        XCTAssertEqual(TravelSnap.callIndex(owner: "V", wake: w2, callsOwner: "V", calls: pts), 9)
    }

    /// The first run's nearest: two calls in a row near the stop give the nearer; a lower index wins a tie.
    func test_targetIndexNearestOfTheFirstRun() {
        let p = GeoPoint(lat: 51.60, lon: 5.50)
        func at(_ dy: Double) -> GeoPoint { GeoPoint(lat: 51.60 + dy / 110540.0, lon: 5.50) }
        let far = GeoPoint(lat: 52.0, lon: 5.0)
        func calls(_ pts: [GeoPoint]) -> [TrainRules.StayCall] {
            pts.enumerated().map { TrainRules.StayCall(name: "S\($0.offset)", p: $0.element, arrival: nil) }
        }
        XCTAssertEqual(TC.Ride.targetIndex(p, name: "Stop A", in: calls([far, at(350), at(20), at(500), far]), from: 1), 2)
        XCTAssertEqual(TC.Ride.targetIndex(p, name: "Stop A", in: calls([far, at(100), at(100), far]), from: 1), 1)
        XCTAssertEqual(TC.Ride.targetIndex(p, name: "Stop A", in: calls([far, at(30), far, at(0)]), from: 1), 1,
                       "a later run is another pass")
        XCTAssertEqual(TC.Ride.targetIndex(p, name: "Stop A", in: calls([far, far]), from: 1), -1)
    }

    /// Answers of another trip, or calls of another trip, give no index: the time binds by its stop key alone.
    func test_callIndexOnlyForTheSameTrip() {
        let pts = [GeoPoint(lat: 51.6, lon: 5.5), GeoPoint(lat: 51.61, lon: 5.5)]
        let w = TravelSnap.Wake(owner: "A", arrival: 1, asOf: 1, saved: false, stop: TravelSnap.pass(of: 1, in: pts))
        XCTAssertEqual(TravelSnap.callIndex(owner: "A", wake: w, callsOwner: "A", calls: pts), 1)
        XCTAssertNil(TravelSnap.callIndex(owner: "A", wake: w, callsOwner: "B", calls: pts))
        XCTAssertNil(TravelSnap.callIndex(owner: "B", wake: w, callsOwner: "B", calls: pts))
        let saved = TravelSnap.times(toKey: "k", sched: 5, wake: TravelSnap.Wake(owner: "A", arrival: 9, asOf: 1, saved: true, stop: nil),
                                     ov: nil, callsOwner: "A", calls: pts)
        XCTAssertEqual(saved.map(\.origin), [.saved], "the copy saved on the phone is never fetched")
        XCTAssertTrue(TravelSnap.times(toKey: "k", sched: nil, wake: TravelSnap.Wake(owner: "A", arrival: nil, asOf: nil, saved: false, stop: nil),
                                       ov: nil, callsOwner: "A", calls: pts).isEmpty, "no time, no timetable: nothing")
    }

    /// (S1b review) The vehicle's calls are owned by the trip they were asked for, never by whichever vehicle is current
    /// when they arrive: every `applyStops` passes its owner, and the body stamps that one.
    func test_stopsOwnerIsTheAskedTrip() throws {
        let text = try TravelFiles.source("ios/App/TripManager.swift")
        let body = try XCTUnwrap(try SourceScan.body(text, "private func applyStops\\("))
        XCTAssertTrue(body.contains("vehicleStopsOwner = owner"))
        XCTAssertFalse(body.contains("vehicleStopsOwner = vehicle"))
        let calls = SourceScan.lines(SourceScan.code(text)).filter { $0.contains("applyStops(") && !$0.contains("func applyStops") }
        XCTAssertFalse(calls.isEmpty)
        for c in calls { XCTAssertTrue(c.contains("owner:"), "applyStops without its owner: " + c) }
    }

    /// (S1c, rules 8 and 11) The vehicle's own kind, title and source: a bus with the leg's own train line on a train leg
    /// is the bus instead of the train ("Bus", never a train); another bus taken instead keeps its line; a Belgian train
    /// whose answer iRail patched says `irail`; else the feed of its newest own time.
    func test_vehicleKindAndSource() {
        let ns = TC.TimeIn(owner: "A", stopKey: "k", at: 10, scheduled: 10, source: .ns, asOf: 50)
        let tr = TC.TimeIn(owner: "A", stopKey: "k", at: 10, scheduled: 10, source: .transitous, asOf: 40)
        let other = TC.TimeIn(owner: "B", stopKey: "k", at: 10, scheduled: 10, source: .ovapi, asOf: 90)
        XCTAssertEqual(TravelSnap.ownFeed([tr, ns, other], owner: "A"), .ns)
        XCTAssertNil(TravelSnap.ownFeed([other], owner: "A"))
        let instead = TravelSnap.vehicle(tripId: "A", line: "IC", isTrain: false, legIsTrain: true, legLine: "IC",
                                         headsign: "", how: "gps", times: [tr], overlaid: false)
        XCTAssertEqual(instead.kind, .replacementBus)
        XCTAssertEqual(instead.title, "Bus")
        XCTAssertEqual(instead.source, .transitous)
        let bus305 = TravelSnap.vehicle(tripId: "A", line: "305", isTrain: false, legIsTrain: true, legLine: "IC",
                                        headsign: "", how: "gps", times: [], overlaid: false)
        XCTAssertEqual(bus305.kind, .bus)
        XCTAssertEqual(bus305.title, "Bus 305")
        XCTAssertNil(bus305.source)
        XCTAssertEqual(TravelSnap.vehicle(tripId: "A", line: "305", isTrain: false, legIsTrain: false, legLine: "305",
                                          headsign: "", how: "gps", times: [], overlaid: false).kind, .bus)
        let train = TravelSnap.vehicle(tripId: "A", line: "IC", isTrain: true, legIsTrain: false, legLine: "306",
                                       headsign: "", how: "gps", times: [], overlaid: false)
        XCTAssertEqual(train.kind, .train)
        XCTAssertEqual(train.title, "Intercity")
        let be = TravelSnap.vehicle(tripId: "A", line: "IC", isTrain: true, legIsTrain: true, legLine: "IC",
                                    headsign: "", how: "timetable", times: [tr], overlaid: true)
        XCTAssertEqual(be.kind, .train)
        XCTAssertEqual(be.source, .irail)
        XCTAssertFalse(TravelSnap.busInstead(isTrain: false, line: "", legIsTrain: true, legLine: ""))
        XCTAssertTrue(TravelSnap.busInstead(isTrain: false, line: "spr", legIsTrain: true, legLine: "SPR"))
    }

    /// (S1c, rule 2) NS's "ends early" becomes the cut, owned by the planned trip; no early end, or no planned trip: none.
    func test_cutAtFromTheNotice() {
        let ends = TrainNotice.Notice(kind: .endsEarly, station: "Tilburg", reason: "defecte trein", text: "")
        let busy = TrainNotice.Notice(kind: .busy)
        XCTAssertEqual(TravelSnap.cutAt([busy, ends], plannedTripId: "T"), TC.RideIn.CutAt(owner: "T", name: "Tilburg"))
        XCTAssertNil(TravelSnap.cutAt([busy], plannedTripId: "T"))
        XCTAssertNil(TravelSnap.cutAt([ends], plannedTripId: ""))
    }

    /// (S1c review) NS's board stops listing the train once it has left, and each read replaces the last. Before
    /// departure the board's row says the IC ends at Tilburg; two minutes after it left another read of the board (the
    /// live link asks every 2 minutes) has no row for it: the cut stays for the leg, so the screens, friends and the
    /// live link don't jump back to a time at a stop it never reaches. A read that still lists the train with the
    /// notice gone clears it; a newer notice replaces it; another leg or train starts afresh.
    func test_cutKeptWhenTheBoardDropsTheTrain() {
        let leg = "0|T|1797000000"
        let tilburg = TC.RideIn.CutAt(owner: "T", name: "Tilburg")
        let before = TravelSnap.keepCut(tilburg, listed: true, key: leg, kept: nil)
        XCTAssertEqual(before.cut, tilburg)
        let gone = TravelSnap.keepCut(nil, listed: false, key: leg, kept: before.kept)
        XCTAssertEqual(gone.cut, tilburg)
        XCTAssertEqual(TravelSnap.keepCut(nil, listed: false, key: leg, kept: gone.kept).cut, tilburg)
        XCTAssertNil(TravelSnap.keepCut(nil, listed: true, key: leg, kept: gone.kept).cut)            // withdrawn
        let oss = TC.RideIn.CutAt(owner: "T", name: "Oss")
        XCTAssertEqual(TravelSnap.keepCut(oss, listed: true, key: leg, kept: gone.kept).cut, oss)     // newer notice
        let next = TravelSnap.keepCut(nil, listed: false, key: "1|U|1797003600", kept: gone.kept)
        XCTAssertNil(next.cut)
        XCTAssertNil(next.kept)
    }

    /// (S1c review) A board row is the run asked for by its number and a planned time near it: the same number on
    /// another day's board (notes kept from an earlier read) is another run; a run asked by its live time still finds
    /// its row; with no number, by the planned time within a minute as before.
    func test_sameRunByNumberAndDay() {
        let p = Date(timeIntervalSince1970: 1_797_000_000)
        XCTAssertTrue(TrainNotice.sameRun(num: "9001", rowNum: "9001", rowPlanned: p, planned: p))
        XCTAssertTrue(TrainNotice.sameRun(num: "9001", rowNum: "9001", rowPlanned: p, planned: p.addingTimeInterval(25 * 60)))
        XCTAssertFalse(TrainNotice.sameRun(num: "9001", rowNum: "9001", rowPlanned: p.addingTimeInterval(-86_400), planned: p))
        XCTAssertFalse(TrainNotice.sameRun(num: "9001", rowNum: "9002", rowPlanned: p, planned: p))
        XCTAssertTrue(TrainNotice.sameRun(num: "9001", rowNum: "9001", rowPlanned: nil, planned: p))
        XCTAssertTrue(TrainNotice.sameRun(num: "", rowNum: "9002", rowPlanned: p.addingTimeInterval(30), planned: p))
        XCTAssertFalse(TrainNotice.sameRun(num: "", rowNum: "9002", rowPlanned: p.addingTimeInterval(90), planned: p))
        XCTAssertFalse(TrainNotice.sameRun(num: "", rowNum: "9002", rowPlanned: nil, planned: p))
    }

    /// (S1c review) Bus 305 picked by the matcher from where you are: friends see the trip at once, as on main, while
    /// the frame still says "timetable" (its own GPS hasn't fitted you 75 s yet, or its feed lapsed). The "took the
    /// planned one" fallback shares once its own GPS or live data confirm it; never while two are weighed, never without
    /// a vehicle.
    func test_shareMatched() {
        XCTAssertTrue(TravelSnap.shareMatched(hasVehicle: true, choosing: 1, matcherPick: true, how: "timetable"))
        XCTAssertTrue(TravelSnap.shareMatched(hasVehicle: true, choosing: 0, matcherPick: true, how: nil))
        XCTAssertFalse(TravelSnap.shareMatched(hasVehicle: true, choosing: 1, matcherPick: false, how: "timetable"))
        XCTAssertTrue(TravelSnap.shareMatched(hasVehicle: true, choosing: 1, matcherPick: false, how: "gps"))
        XCTAssertTrue(TravelSnap.shareMatched(hasVehicle: true, choosing: 1, matcherPick: false, how: "live"))
        XCTAssertFalse(TravelSnap.shareMatched(hasVehicle: true, choosing: 2, matcherPick: true, how: "gps"))
        XCTAssertFalse(TravelSnap.shareMatched(hasVehicle: false, choosing: 1, matcherPick: true, how: "gps"))
    }

    /// (S4 review) Bus +4 with live times, just switched to: its calls came without their own trip answer in hand (no
    /// timetable time per call; each `arr` is the answer's live time). `noteWakeTrip` read that answer live for this very
    /// bus, so the calls are live and the rows say the live times, not 4 minutes later than live (the delay counted
    /// twice, also in the stops passed by time). From the copy saved on the phone, or another bus's answer, or a
    /// timetable-only one: not live (timetable plus the frame's delay). The answer with these calls, when there, says.
    func test_callsLiveWithoutTheirOwnAnswer() {
        XCTAssertTrue(TravelSnap.callsLive(tripLive: nil, usingSaved: false, owner: "T1", wakeOwner: "T1", wakeLive: true,
                                           wakeSaved: false))
        XCTAssertFalse(TravelSnap.callsLive(tripLive: nil, usingSaved: false, owner: "T1", wakeOwner: "T0", wakeLive: true,
                                            wakeSaved: false))
        XCTAssertFalse(TravelSnap.callsLive(tripLive: nil, usingSaved: false, owner: "T1", wakeOwner: "T1", wakeLive: false,
                                            wakeSaved: false))
        XCTAssertFalse(TravelSnap.callsLive(tripLive: nil, usingSaved: false, owner: "T1", wakeOwner: "T1", wakeLive: true,
                                            wakeSaved: true))
        XCTAssertFalse(TravelSnap.callsLive(tripLive: true, usingSaved: true, owner: "T1", wakeOwner: "T1", wakeLive: true,
                                            wakeSaved: false))
        XCTAssertTrue(TravelSnap.callsLive(tripLive: true, usingSaved: false, owner: "T1", wakeOwner: nil, wakeLive: false,
                                           wakeSaved: false))
        XCTAssertFalse(TravelSnap.callsLive(tripLive: false, usingSaved: false, owner: "T1", wakeOwner: "T1", wakeLive: true,
                                            wakeSaved: false))
        // the rows through the core: calls with live `arr` only (+4: timetable t0+360/660/960), the frame's delay +4
        let t0: Double = 1_800_000_000
        let calls: [TC.RideIn.Call] = [
            TC.RideIn.Call(name: "Stop A", key: "c:A", lat: 51.60, lon: 5.50, arr: t0 + 600),
            TC.RideIn.Call(name: "Stop B", key: "c:B", lat: 51.62, lon: 5.45, arr: t0 + 900),
            TC.RideIn.Call(name: "Stop C", key: "c:C", lat: 51.64, lon: 5.40, arr: t0 + 1200),
            TC.RideIn.Call(name: "Stop E", key: "c:E", lat: 51.66, lon: 5.35, arr: t0 + 1500),
        ]
        let leg = TC.RideIn.Leg(from: TC.StopRef(name: "Stop A", key: "c:A", lat: 51.60, lon: 5.50),
                                to: TC.StopRef(name: "Stop E", key: "c:E", lat: 51.66, lon: 5.35), kind: .bus, line: "306",
                                plannedTripId: "T0")
        let live: Bool = TravelSnap.callsLive(tripLive: nil, usingSaved: false, owner: "T1", wakeOwner: "T1", wakeLive: true,
                                              wakeSaved: false)
        let r = TC.RideIn(t: t0 + 300, tz: 3600, leg: leg,
                          vehicle: TC.RideIn.Vehicle(tripId: "T1", line: "306", kind: .bus, title: "bus 306", how: "live"),
                          calls: TC.RideIn.Calls(owner: "T1", asOf: nil, origin: .fetched, list: calls, live: live))
        let to = TC.RideFrame.To(name: "Stop E", short: "Stop E", spoken: "Stop E", key: "c:E", calls: .yes, index: 3,
                                 planned: "Stop E", offPlan: false)
        let arrival = TC.TimeView(at: Int(t0) + 1500, scheduled: Int(t0) + 1260, source: .live, feed: .transitous,
                                  asOf: Int(t0) + 290, ageS: 10, live: true, stale: false, delayMin: 4, label: "+4")
        var mem = TC.AlongMemory()
        let made = TC.Along.rows(&mem, r, vehicleKey: "T1", own: calls, board: 0, to: to, arrival: arrival, t: t0 + 300)
        XCTAssertEqual(made?.rows.map(\.at), [Int(t0) + 600, Int(t0) + 900, Int(t0) + 1200, Int(t0) + 1500])
        XCTAssertEqual(made?.rows.map(\.state), [.next, .ahead, .ahead, .yours])
    }

    /// (S4 review) The gentle wake card says only what it knows: no "to go" part without metres (the frame holds none
    /// after a long stand or with a rough fix), never "0 m to go" 1-2 km before the stop.
    func test_gentleLineNeverZeroMetres() {
        XCTAssertEqual(TravelSnap.gentleLine(there: "10:10", toGo: "1.4 km"), "There at 10:10 · 1.4 km to go")
        XCTAssertEqual(TravelSnap.gentleLine(there: "10:10", toGo: nil), "There at 10:10")
        XCTAssertEqual(TravelSnap.gentleLine(there: nil, toGo: "800 m"), "800 m to go")
        XCTAssertNil(TravelSnap.gentleLine(there: nil, toGo: nil))
    }
}
