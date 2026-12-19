import XCTest

/// (improve wave 1) The rules of the wave: docs/improve1-vectors.json (the vectors Android's Improve1Test checks), and
/// local cases.
final class Improve1Tests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "improve1-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/improve1-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func cases(_ k: String) -> [[String: Any]] { (v[k] as? [[String: Any]]) ?? [] }
    private func d(_ c: [String: Any], _ k: String) -> Double? { c[k] is NSNull ? nil : (c[k] as? NSNumber)?.doubleValue }
    private func s(_ c: [String: Any], _ k: String) -> String? { c[k] as? String }
    private func b(_ c: [String: Any], _ k: String) -> Bool { (c[k] as? Bool) ?? false }
    private func i(_ c: [String: Any], _ k: String) -> Int { (c[k] as? NSNumber)?.intValue ?? 0 }
    private func name(_ c: [String: Any]) -> String { (c["name"] as? String) ?? "?" }

    func test_vectorsHaveEverySection() {
        XCTAssertEqual(v["version"] as? Int, 1)
        for k in ["keepBefore", "nextLegNudge", "nextLegSince", "nextLegAct", "nextLegWords", "shortWords", "tripEndDecide",
                  "germanShort", "label", "sameLine", "boardDedupe", "kind", "stand"] {
            XCTAssertFalse(cases(k).isEmpty, k)
        }
    }

    // MARK: shared vectors

    func test_v_keepBefore() {
        for c in cases("keepBefore") {
            let got = RingRule.keepBefore(arrival: d(c, "arrival"), isTrain: b(c, "isTrain"), wakeMetres: d(c, "wakeMetres") ?? 0,
                                          now: d(c, "now") ?? 0, enabled: b(c, "enabled"), armed: b(c, "armed"))
            XCTAssertEqual(got, d(c, "want"), name(c))
        }
    }

    /// Not armed, `keepBefore` is the old rule (`beforeArrival`) exactly.
    func test_v_keepBeforeNotArmedIsTheOldRule() {
        for c in cases("keepBefore") where !b(c, "armed") {
            XCTAssertEqual(RingRule.keepBefore(arrival: d(c, "arrival"), isTrain: b(c, "isTrain"), wakeMetres: d(c, "wakeMetres") ?? 0,
                                               now: d(c, "now") ?? 0, enabled: b(c, "enabled"), armed: false),
                           RingRule.beforeArrival(arrival: d(c, "arrival"), isTrain: b(c, "isTrain"), wakeMetres: d(c, "wakeMetres") ?? 0,
                                                  now: d(c, "now") ?? 0, enabled: b(c, "enabled")), name(c))
        }
    }

    func test_v_nextLegNudge() {
        for c in cases("nextLegNudge") {
            let got = NextLegNudge.due(german: b(c, "german"), hasNext: b(c, "hasNext"), state: s(c, "state") ?? "", since: d(c, "since"),
                                       lastFix: d(c, "lastFix"), now: d(c, "now") ?? 0, told: b(c, "told"), ringPending: b(c, "ringPending"))
            XCTAssertEqual(got, b(c, "want"), name(c))
        }
    }

    func test_v_nextLegSince() {
        for c in cases("nextLegSince") {
            XCTAssertEqual(NextLegNudge.since(state: s(c, "state") ?? "", arrival: d(c, "arrival"), ended: d(c, "ended"),
                                              nextDeparture: d(c, "nextDeparture")), d(c, "want"), name(c))
        }
    }

    func test_v_nextLegAct() {
        for c in cases("nextLegAct") {
            let got = NextLegNudge.acts(nudgeLeg: i(c, "nudgeLeg"), nudgeTrip: d(c, "nudgeTrip") ?? .nan, currentLeg: i(c, "currentLeg"),
                                        currentTrip: d(c, "currentTrip") ?? .nan, state: s(c, "state") ?? "", hasNext: b(c, "hasNext"),
                                        ringPending: b(c, "ringPending"))
            XCTAssertEqual(got, b(c, "want"), name(c))
        }
    }

    func test_v_nextLegWords() {
        for c in cases("nextLegWords") {
            let w = NextLegNudge.words(line: s(c, "line") ?? "")
            XCTAssertEqual(w.title, s(c, "title"), name(c))
            XCTAssertEqual(w.body, s(c, "body"), name(c))
            XCTAssertEqual(w.action, s(c, "action"), name(c))
        }
    }

    func test_v_shortWords() {
        for c in cases("shortWords") {
            let w = ShortLeg.words(stop: s(c, "stop") ?? "", ringsByTime: b(c, "ringsByTime"))
            XCTAssertEqual(w.title, s(c, "title"), name(c))
            XCTAssertEqual(w.body, s(c, "body"), name(c))
        }
    }

    func test_v_tripEndDecide() {
        for c in cases("tripEndDecide") {
            let listed: [Double] = ((c["listed"] as? [Any]) ?? []).compactMap { ($0 as? NSNumber)?.doubleValue }
            let l = TripEnd.Look(legAt: i(c, "leg"), firstLeg: i(c, "firstLeg"), vehicleFound: b(c, "vehicleFound"), asleep: b(c, "asleep"),
                                 awake: b(c, "awake"), legStart: d(c, "legStart") ?? 0, departure: d(c, "departure") ?? 0,
                                 standingSince: d(c, "standingSince"), listed: listed, toStart: d(c, "toStart"),
                                 toFirstStop: d(c, "toFirstStop"), accuracy: d(c, "accuracy") ?? 0, metresToStop: d(c, "metresToStop"),
                                 wakeMetres: d(c, "wakeMetres"), offRoad: d(c, "offRoad"), now: d(c, "now") ?? 0)
            XCTAssertEqual(TripEnd.decide(l), s(c, "want"), name(c))
        }
    }

    func test_v_germanShort() {
        for c in cases("germanShort") {
            XCTAssertEqual(LineLabel.germanShort(s(c, "short"), mode: s(c, "mode"), tripId: s(c, "tripId")), s(c, "want"), name(c))
        }
    }

    func test_v_label() {
        for c in cases("label") {
            let got = LineLabel.label(mode: s(c, "mode") ?? "", train: b(c, "train"), short: s(c, "short"), display: s(c, "display"),
                                      long: s(c, "long"), tripShort: s(c, "tripShort"), agency: s(c, "agency"), tripId: s(c, "tripId"))
            XCTAssertEqual(got, s(c, "want"), name(c))
        }
    }

    /// Off German feeds the label is today's: the short name as it was (a train's through `trainLabel`).
    func test_v_labelIsTodaysOffGermanFeeds() {
        for c in cases("label") where !LineLabel.deFeed(s(c, "tripId")) {
            guard let raw = LineLabel.clean(s(c, "short")) else { continue }
            let got = LineLabel.label(mode: s(c, "mode") ?? "", train: b(c, "train"), short: s(c, "short"), display: s(c, "display"),
                                      long: s(c, "long"), tripShort: s(c, "tripShort"), agency: s(c, "agency"), tripId: s(c, "tripId"))
            XCTAssertEqual(got, b(c, "train") ? LineLabel.trainLabel(raw) : raw, name(c))
        }
    }

    /// Transitous's JSON from a vector's keys (nulls left out).
    private func json(_ o: [String: Any], _ keys: [(String, String)]) -> [String: Any] {
        var j: [String: Any] = [:]
        for (from, to) in keys { if let x = o[from], !(x is NSNull) { j[to] = x } }
        return j
    }

    /// The plan's line (`Transit.parseItinerary`: `LineLabel.label`) and the map's (`vehicleSegments`: `mapLine`; the live
    /// map's `liveVehicles`: through `trainLabel` for a train) compare as the boarding does (`WaitStart.sameLine`).
    func test_v_sameLine() {
        for c in cases("sameLine") {
            let p = (c["plan"] as? [String: Any]) ?? [:], m = (c["map"] as? [String: Any]) ?? [:]
            let planJson = json(p, [("tripId", "tripId"), ("short", "routeShortName"), ("display", "displayName"),
                                    ("tripShort", "tripShortName"), ("agency", "agencyName")])
            let plan = LineLabel.label(planJson, mode: s(p, "mode") ?? "", train: b(p, "train"))
            let mapJson = json(m, [("tripId", "tripId"), ("short", "routeShortName")])
            let map = LineLabel.mapLine(mapJson, mode: s(m, "mode") ?? "", train: b(m, "train"))
            XCTAssertEqual(WaitStart.sameLine(plan, map), b(c, "want"), "\(name(c)) (\(plan) / \(map))")
            let live = b(m, "train") ? LineLabel.trainLabel(map) : map
            XCTAssertEqual(WaitStart.sameLine(plan, live), b(c, "want"), "\(name(c)) live (\(plan) / \(live))")
        }
    }

    private func row(_ o: [String: Any]) -> BoardDedupe.Row {
        BoardDedupe.Row(tripId: s(o, "tripId") ?? "", stationId: s(o, "stationId") ?? "", line: s(o, "line") ?? "",
                        scheduled: d(o, "scheduled") ?? 0, tripShort: s(o, "tripShort"), realTime: b(o, "realTime"))
    }

    func test_v_boardDedupe() {
        for c in cases("boardDedupe") {
            let rows: [BoardDedupe.Row] = ((c["rows"] as? [[String: Any]]) ?? []).map(row)
            let want: [Int] = ((c["want"] as? [Any]) ?? []).compactMap { ($0 as? NSNumber)?.intValue }
            // (review) `prefer`, optional: your own trips' ids, never the twin dropped
            let prefer: Set<String> = Set((c["prefer"] as? [Any] ?? []).compactMap { $0 as? String })
            XCTAssertEqual(BoardDedupe.keep(rows, prefer: prefer), want, name(c))
            if prefer.isEmpty { XCTAssertEqual(BoardDedupe.keep(rows), want, name(c)) }
            // `shown` keeps the same items, and never drops an item it has no row for
            XCTAssertEqual(BoardDedupe.shown(rows, prefer: prefer) { $0 }, want.map { rows[$0] }, name(c))
            let withNone: [BoardDedupe.Row?] = rows + [nil]
            XCTAssertEqual(BoardDedupe.shown(withNone, prefer: prefer) { $0 }, want.map { rows[$0] } + [nil], name(c))
        }
    }

    /// (review) The vectors have the `prefer` cases (your own trip's row stays).
    func test_v_boardDedupeHasPreferCases() {
        XCTAssertTrue(cases("boardDedupe").contains { $0["prefer"] != nil })
    }

    /// (review) The home's cards list a German board's twins once (`DepartureGroups.cards` through `BoardDedupe`), the
    /// twin's cut does not cost a card a departure, and a pair without train numbers stays both.
    func test_b16_homeCardsTwinsOnce() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        let stop = DepartureGroups.Stop(id: "de-VBB_de:11000:900100001::1", name: "Stop A", rail: true, metres: 100)
        func dep(_ trip: String, _ num: String?, live: Bool, at: Double = 600) -> DepartureGroups.Departure {
            DepartureGroups.Departure(tripId: trip, stopId: stop.id, line: "RE1", headsign: "Stop B", time: t0.addingTimeInterval(at),
                                      scheduled: t0.addingTimeInterval(at), live: live, cancelled: false, platform: nil, train: true,
                                      stopName: "Stop A", unsure: false, tripShort: num)
        }
        let vbb = dep("20300107_10:00_de-VBB_100001", "3739", live: false)
        let delfi = dep("20300107_10:00_de-DELFI_100002", "003739", live: true)
        let later = dep("20300107_10:00_de-VBB_100003", "3741", live: false, at: 1200)
        let cards = DepartureGroups.cards(stops: [stop], departures: [vbb, delfi, later], now: t0, perCard: 2)
        XCTAssertEqual(cards.first?.departures.map(\.tripId), [delfi.tripId, later.tripId], "one RE1 (the live one), then the next")
        // without a train number: both, as before
        let noNumA = dep("20300107_10:00_de-VBB_100001", nil, live: false)
        let noNumB = dep("20300107_10:00_de-DELFI_100002", nil, live: true)
        XCTAssertEqual(DepartureGroups.cards(stops: [stop], departures: [noNumA, noNumB], now: t0).first?.departures.count, 2)
    }

    func test_v_kind() {
        for c in cases("kind") {
            let shown = VehicleKind.shownMode(s(c, "mode") ?? "", tripId: s(c, "tripId"))
            XCTAssertEqual(shown, s(c, "shownMode"), name(c))
            XCTAssertEqual(VehicleKind.of(mode: shown, line: s(c, "line") ?? "", isTrain: b(c, "isTrain")).rawValue, s(c, "kind"), name(c))
        }
    }

    func test_v_stand() {
        for c in cases("stand") {
            XCTAssertEqual(ChangeGuide.stand(track: s(c, "track"), german: b(c, "german")), s(c, "want"), name(c))
        }
    }

    // MARK: B13, B17, B18, B19 local cases

    func test_b13_deFeedParsesLikeBelgianTrip() {
        XCTAssertTrue(LineLabel.deFeed("20300107_10:00_de-VBB_100001"))
        XCTAssertTrue(LineLabel.deFeed("20300107_10:00_de-DELFI_100002"))
        XCTAssertFalse(LineLabel.deFeed("20300107_10:00_nl-OpenOV_100005"))
        XCTAssertFalse(LineLabel.deFeed("20300107_10:00_be-sncb_100007"))
        XCTAssertFalse(LineLabel.deFeed("2030010_10:00_de-VBB_1"))
        XCTAssertFalse(LineLabel.deFeed("de-VBB_1"))
        XCTAssertFalse(LineLabel.deFeed(nil))
        XCTAssertEqual(LineLabel.feed("20300107_10:00_de-VBB_1_2"), "de-VBB")
    }

    /// A ride's kind in the dock and the Live Activity: a German trip by its own mode, every other trip "RAIL"/"BUS".
    func test_b17_rideMode() {
        let de = "20300107_10:00_de-VBB_100001", nl = "20300107_10:00_nl-OpenOV_100005"
        XCTAssertEqual(VehicleKind.rideMode(raw: "SUBWAY", tripId: de, train: true), "SUBWAY")
        XCTAssertEqual(VehicleKind.rideMode(raw: "METRO", tripId: de, train: true), "SUBURBAN")
        XCTAssertEqual(VehicleKind.rideMode(raw: "TRAM", tripId: de, train: true), "TRAM")
        XCTAssertEqual(VehicleKind.rideMode(raw: nil, tripId: de, train: true), "RAIL")
        XCTAssertEqual(VehicleKind.rideMode(raw: "", tripId: de, train: false), "BUS")
        // a Dutch trip: as before, whatever its mode
        XCTAssertEqual(VehicleKind.rideMode(raw: "TRAM", tripId: nl, train: true), "RAIL")
        XCTAssertEqual(VehicleKind.rideMode(raw: "BUS", tripId: nl, train: false), "BUS")
        XCTAssertEqual(VehicleKind.of(mode: VehicleKind.rideMode(raw: "SUBWAY", tripId: de, train: true), line: "U8", isTrain: true), .metro)
        XCTAssertEqual(VehicleKind.of(mode: VehicleKind.rideMode(raw: "TRAM", tripId: nl, train: true), line: "5", isTrain: true), .train)
    }

    /// (review) The side table of German trips' own modes (`RideModes`): only `de-` trips, the latest mode, and capped
    /// (the oldest go first).
    func test_b17_rideModesTable() {
        let t = RideModes()
        let de = "20300107_10:00_de-VBB_100001", nl = "20300107_10:00_nl-OpenOV_100005"
        t.note(tripId: de, mode: "SUBWAY")
        XCTAssertEqual(t.of(de), "SUBWAY")
        t.note(tripId: nl, mode: "TRAM")
        XCTAssertNil(t.of(nl), "a Dutch trip: not kept (its kind stays as before)")
        t.note(tripId: de, mode: "")
        XCTAssertEqual(t.of(de), "SUBWAY", "an empty mode changes nothing")
        t.learn(["tripId": de, "mode": "METRO"])
        XCTAssertEqual(t.of(de), "METRO", "the latest mode")
        t.learn(["tripId": de, "mode": "RAIL"], mode: "SUBURBAN")
        XCTAssertEqual(t.of(de), "SUBURBAN", "a live map piece's own mode first")
        let capped = RideModes()
        let ids: [String] = (0...RideModes.cap).map { String(format: "20300107_10:00_de-VBB_%06d", $0) }
        for id in ids { capped.note(tripId: id, mode: "BUS") }
        XCTAssertNil(capped.of(ids[0]), "past the cap the oldest go")
        XCTAssertEqual(capped.of(ids[ids.count - 1]), "BUS", "the newest stays")
        XCTAssertEqual(ids.filter { capped.of($0) != nil }.count, RideModes.cap * 3 / 4)
    }

    /// The seat picker: a train leg, not a plainly German one; a friend's ride German only with both ends known German.
    func test_b18_seatPicker() {
        XCTAssertTrue(SeatMap.offered(isTrain: true, german: false))
        XCTAssertFalse(SeatMap.offered(isTrain: true, german: true))
        XCTAssertFalse(SeatMap.offered(isTrain: false, german: false))
        // made-up points: two in the middle of Germany, one in the middle of the Netherlands
        let deA: (lat: Double?, lon: Double?) = (lat: 51.0, lon: 10.0), deB: (lat: Double?, lon: Double?) = (lat: 51.5, lon: 10.5)
        let nl: (lat: Double?, lon: Double?) = (lat: 52.0, lon: 5.0)
        let none: (lat: Double?, lon: Double?) = (lat: nil, lon: nil)
        XCTAssertTrue(SeatMap.germanRide(from: deA, to: deB))
        XCTAssertFalse(SeatMap.germanRide(from: nl, to: deB))
        XCTAssertFalse(SeatMap.germanRide(from: none, to: deB), "an end with no place: as before")
    }

    /// (B19) A Dutch tram leg (a train leg in the app) gets the tram ask too, with the Berlin guards.
    func test_b19_dutchTramReplan() {
        XCTAssertEqual(ReplanModes.asks(isBus: false, german: false), ["RAIL", "TRAM,FERRY"])
        XCTAssertEqual(ReplanModes.asks(isBus: true, german: false), ["BUS"])
        // (review) a leg with an end in Belgium (a De Lijn or STIB tram, a train over the border): "RAIL" alone, as before
        XCTAssertEqual(ReplanModes.asks(isBus: false, german: false, belgian: true), ["RAIL"])
        XCTAssertEqual(ReplanModes.asks(isBus: true, german: false, belgian: true), ["BUS"])
        XCTAssertEqual(ReplanModes.asks(isBus: false, german: false, belgian: false), ["RAIL", "TRAM,FERRY"])
        XCTAssertEqual(ReplanModes.asks(isBus: false, german: true, belgian: false), ["RAIL", "TRAM,FERRY"])
        // a Dutch train leg "RAIL" answers: no tram ask (exactly as before)
        XCTAssertFalse(ReplanModes.askNext(found: 2, failed: false))
        // "RAIL" failed (no signal): no tram ask either
        XCTAssertFalse(ReplanModes.askNext(found: 0, failed: true))
        // "RAIL" found nothing on a Dutch tram leg: the tram ask
        XCTAssertTrue(ReplanModes.askNext(found: 0, failed: false))
        let planned = Date(timeIntervalSince1970: 1_000_000)
        // the planned line's tram: taken, also earlier
        XCTAssertTrue(ReplanModes.takes(ask: 1, plannedLine: "5", lines: ["5"], arrival: planned, plannedArrival: planned, current: true))
        XCTAssertTrue(ReplanModes.takes(ask: 1, plannedLine: "5", lines: ["5"], arrival: planned.addingTimeInterval(-120), plannedArrival: planned, current: true))
        // another line's tram: not
        XCTAssertFalse(ReplanModes.takes(ask: 1, plannedLine: "5", lines: ["7"], arrival: planned, plannedArrival: planned, current: true))
        XCTAssertFalse(ReplanModes.takes(ask: 1, plannedLine: "5", lines: ["7"], arrival: planned, plannedArrival: planned, current: false))
        // later than planned for the leg you're on: not (the backup never later); a later leg: taken
        XCTAssertFalse(ReplanModes.takes(ask: 1, plannedLine: "5", lines: ["5"], arrival: planned.addingTimeInterval(60), plannedArrival: planned, current: true))
        XCTAssertTrue(ReplanModes.takes(ask: 1, plannedLine: "5", lines: ["5"], arrival: planned.addingTimeInterval(60), plannedArrival: planned, current: false))
    }

    func test_b18_platformsReadTheBay() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        func ride(_ id: String, train: Bool, platform: String?) -> ChangeGuide.Ride {
            ChangeGuide.Ride(tripId: id, line: train ? "U8" : "200", isTrain: train, departure: t0, platform: platform)
        }
        XCTAssertEqual(ChangeGuide.platforms(arrive: "1 (U8)", next: ride("20300107_10:00_de-VBB_100001", train: false, platform: "Pos. 16")),
                       "Platform 1 (U8) → bus 200")
        XCTAssertEqual(ChangeGuide.platforms(arrive: "Pos. 3", next: ride("20300107_10:00_de-VBB_100001", train: true, platform: "2")),
                       "Platform 3 → 2")
        // a Dutch ride: as before
        XCTAssertEqual(ChangeGuide.platforms(arrive: "Pos. 3", next: ride("20300107_10:00_nl-OpenOV_100005", train: true, platform: "2")),
                       "Platform Pos. 3 → 2")
    }

    // MARK: A1 a leg begun at a change has its backup again

    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    /// The re-armed `beforeStopOn` (`setBackup(backupMinutes)` before `beginLeg`) is what brings the German time ring back
    /// on a re-planned leg: with the backup on it is armed before the arrival, with it off (what `legDone` left) none.
    func test_a1_replannedLegGetsItsGermanRing() {
        func ring(on: Bool) -> Date? {
            RingRule.beforeStop(german: true, sleeping: true, quietLeg: false, hasLeg: true, backupHold: false, on: on,
                                arrival: t0.addingTimeInterval(1500), planned: nil, plannedDeparture: nil, legStart: t0,
                                isTrain: true, wakeMetres: 5000, now: t0.addingTimeInterval(60))
        }
        let on = ring(on: true)
        XCTAssertNotNil(on)
        XCTAssertLessThan(on ?? .distantFuture, t0.addingTimeInterval(1500))
        XCTAssertNil(ring(on: false))
        // the default backup setting (never set: 3 min after the arrival) is on, so `setBackup(backupMinutes)` re-arms it
        XCTAssertNotEqual(RingRule.backup(stored: RingRule.backupAtArrival), .off)
        XCTAssertNotEqual(RingRule.backup(stored: nil), .off)
    }

    // MARK: A2 keep an armed before-arrival time inside the last 30 s

    func test_a2_keepBeforeLocal() {
        // far: train with 2 km wake, lead 120 s
        XCTAssertEqual(RingRule.keepBefore(arrival: 1000, isTrain: true, wakeMetres: 2000, now: 0, enabled: true, armed: false), 880)
        // inside 30 s, not armed: none
        XCTAssertNil(RingRule.keepBefore(arrival: 1000, isTrain: true, wakeMetres: 2000, now: 860, enabled: true, armed: false))
        // inside 30 s, armed: kept at arrival − lead
        XCTAssertEqual(RingRule.keepBefore(arrival: 1000, isTrain: true, wakeMetres: 2000, now: 860, enabled: true, armed: true), 880)
        // the arrival moved earlier while armed: now + 1
        XCTAssertEqual(RingRule.keepBefore(arrival: 950, isTrain: true, wakeMetres: 2000, now: 860, enabled: true, armed: true), 861)
        // off, or no arrival: none, armed or not
        XCTAssertNil(RingRule.keepBefore(arrival: 1000, isTrain: true, wakeMetres: 2000, now: 860, enabled: false, armed: true))
        XCTAssertNil(RingRule.keepBefore(arrival: nil, isTrain: true, wakeMetres: 2000, now: 860, enabled: true, armed: true))
        // a bus with 3 km: lead 300 s, far and inside
        XCTAssertEqual(RingRule.keepBefore(arrival: 1000, isTrain: false, wakeMetres: 3000, now: 0, enabled: true, armed: false), 700)
        XCTAssertEqual(RingRule.keepBefore(arrival: 1000, isTrain: false, wakeMetres: 3000, now: 690, enabled: true, armed: true), 700)
        // exactly now + 30: not armed, none (the 30 s are "more than")
        XCTAssertNil(RingRule.keepBefore(arrival: 1000, isTrain: true, wakeMetres: 2000, now: 850, enabled: true, armed: false))
    }

    /// `beforeStop`'s armed tail is now `keepBefore`: the same answers as before.
    func test_a2_beforeStopKeepsArmed() {
        func ring(now: Double, armed: Double?, arrival: Double = 1500) -> Date? {
            RingRule.beforeStop(german: true, sleeping: true, quietLeg: false, hasLeg: true, backupHold: false, on: true,
                                arrival: t0.addingTimeInterval(arrival), planned: nil, plannedDeparture: nil, legStart: t0,
                                isTrain: true, wakeMetres: 5000, now: t0.addingTimeInterval(now), armed: armed.map { t0.addingTimeInterval($0) })
        }
        XCTAssertNil(ring(now: 1290, armed: nil))
        XCTAssertEqual(ring(now: 1290, armed: 1300), t0.addingTimeInterval(1300))
        XCTAssertEqual(ring(now: 1290, armed: 1300, arrival: 1400), t0.addingTimeInterval(1291))
    }

    // MARK: A3 the underground change's Start next leg

    private func due(german: Bool = true, hasNext: Bool = true, state: String = "awake", since: Double? = 1000,
                     lastFix: Double? = nil, now: Double = 1200, told: Bool = false, ringPending: Bool = false) -> Bool {
        NextLegNudge.due(german: german, hasNext: hasNext, state: state, since: since, lastFix: lastFix, now: now, told: told,
                         ringPending: ringPending)
    }

    func test_a3_dueLocal() {
        XCTAssertTrue(due(), "German, awake, past the wait, no fix")
        XCTAssertFalse(due(lastFix: 1140), "a fix 60 s ago")
        XCTAssertTrue(due(lastFix: 1080), "the last fix 120 s ago")
        XCTAssertFalse(due(german: false), "a Dutch change")
        XCTAssertFalse(due(told: true), "once per leg")
        XCTAssertFalse(due(hasNext: false), "the last leg")
        XCTAssertFalse(due(state: "other"), "ringing, asleep")
        XCTAssertFalse(due(since: nil), "no time known")
        XCTAssertTrue(due(state: "transfer"), "at the change")
        XCTAssertTrue(due(now: 1120), "exactly 120 s")
        XCTAssertFalse(due(now: 1119))
        XCTAssertFalse(due(ringPending: true), "a ring by time still to come")
    }

    func test_a3_sinceLocal() {
        XCTAssertEqual(NextLegNudge.since(state: "awake", arrival: 1000, ended: nil, nextDeparture: 1100), 1100)
        XCTAssertEqual(NextLegNudge.since(state: "awake", arrival: 1000, ended: nil, nextDeparture: 900), 1000)
        XCTAssertEqual(NextLegNudge.since(state: "awake", arrival: 1000, ended: nil, nextDeparture: nil), 1000)
        XCTAssertEqual(NextLegNudge.since(state: "transfer", arrival: 1000, ended: 1050, nextDeparture: 1100), 1100)
        XCTAssertEqual(NextLegNudge.since(state: "transfer", arrival: nil, ended: 1050, nextDeparture: 900), 1050)
        XCTAssertNil(NextLegNudge.since(state: "awake", arrival: nil, ended: 1050, nextDeparture: 1100))
        XCTAssertNil(NextLegNudge.since(state: "other", arrival: 1000, ended: 1050, nextDeparture: 1100))
    }

    func test_a3_actsLocal() {
        func acts(leg: Int = 2, trip: Double = 5000, state: String = "awake", hasNext: Bool = true, pending: Bool = false) -> Bool {
            NextLegNudge.acts(nudgeLeg: 2, nudgeTrip: 5000, currentLeg: leg, currentTrip: trip, state: state, hasNext: hasNext,
                              ringPending: pending)
        }
        XCTAssertTrue(acts())
        XCTAssertTrue(acts(state: "transfer"))
        XCTAssertFalse(acts(leg: 3), "another leg")
        XCTAssertFalse(acts(trip: 6000), "another trip")
        XCTAssertFalse(acts(state: "other"))
        XCTAssertFalse(acts(hasNext: false))
        XCTAssertFalse(acts(pending: true))
    }

    func test_a3_wordsLocal() {
        let w = NextLegNudge.words(line: "U8")
        XCTAssertFalse(w.title.isEmpty)
        XCTAssertTrue(w.body.contains("U8"))
        XCTAssertEqual(w.action, "Start next leg")
        XCTAssertTrue(NextLegNudge.words(line: "").body.contains("the next ride"))
    }

    /// (iOS, review) "No GPS" is not "standing still": a last good fix at the change stop says GPS works there, unless
    /// Motion & Fitness says you're in a vehicle now.
    func test_a3_noGPSNotStandingStill() {
        XCTAssertTrue(NextLegNudge.noGPS(fixMetres: nil, inVehicle: false), "no good fix on this leg")
        XCTAssertTrue(NextLegNudge.noGPS(fixMetres: 1200, inVehicle: false), "the signal lost before the change")
        XCTAssertTrue(NextLegNudge.noGPS(fixMetres: 301, inVehicle: false))
        XCTAssertFalse(NextLegNudge.noGPS(fixMetres: 300, inVehicle: false), "at the change: 300 m counts")
        XCTAssertFalse(NextLegNudge.noGPS(fixMetres: 60, inVehicle: false), "standing at a change above ground, 60 m from the stop")
        XCTAssertTrue(NextLegNudge.noGPS(fixMetres: 60, inVehicle: true), "gone underground from the change, in a vehicle")
        XCTAssertTrue(NextLegNudge.noGPS(fixMetres: .nan, inVehicle: false), "no usable place: as no fix")
        // the shared rule decides first: a fix 60 s ago is never "no GPS", wherever it was
        XCTAssertFalse(due(lastFix: 1140) && NextLegNudge.noGPS(fixMetres: 1200, inVehicle: false))
        // a last fix 5 minutes old at the change stop (60 m): due by the shared rule, held back here
        XCTAssertTrue(due(lastFix: 900))
        XCTAssertFalse(due(lastFix: 900) && NextLegNudge.noGPS(fixMetres: 60, inVehicle: false))
    }

    // MARK: A4 honest words on the quiet short-leg notice

    func test_a4_shortWordsLocal() {
        XCTAssertEqual(ShortLeg.words(stop: "Stop A").body, "Stop A is next. A short ride: this is your reminder, no alarm.")
        XCTAssertEqual(ShortLeg.words(stop: "Stop A", ringsByTime: false).body, ShortLeg.words(stop: "Stop A").body)
        let w = ShortLeg.words(stop: "", ringsByTime: true)
        XCTAssertEqual(w.title, "Get off at the next stop")
        XCTAssertTrue(w.body.hasPrefix("Your stop is next."))
        XCTAssertFalse(w.body.contains("no alarm"))
    }

    // MARK: C2 trip end, Android's composition mirrored (not wired)

    private func look(legAt: Int = 0, firstLeg: Int = 0, vehicle: Bool = false, asleep: Bool = true, awake: Bool = false,
                      standing: Double? = 0, toStart: Double? = 100, toFirstStop: Double? = 900, accuracy: Double = 20,
                      toStop: Double? = 20_000, offRoad: Double? = nil, now: Double = 4000) -> TripEnd.Look {
        TripEnd.Look(legAt: legAt, firstLeg: firstLeg, vehicleFound: vehicle, asleep: asleep, awake: awake, legStart: 0,
                     departure: 0, standingSince: standing, listed: [], toStart: toStart, toFirstStop: toFirstStop,
                     accuracy: accuracy, metresToStop: toStop, wakeMetres: 2000, offRoad: offRoad, now: now)
    }

    func test_c2_decideLocal() {
        XCTAssertEqual(TripEnd.decide(look(legAt: 1)), TripEnd.whyChange, "a change leg asleep, an hour on")
        XCTAssertEqual(TripEnd.decide(look()), TripEnd.whyFirst, "the first leg not boarded, far from its first stop")
        XCTAssertNil(TripEnd.decide(look(toFirstStop: 150)), "standing at its first stop")
        XCTAssertNil(TripEnd.decide(look(toFirstStop: 210, accuracy: 20)), "within 200 m once the accuracy is taken off")
        XCTAssertNil(TripEnd.decide(look(asleep: false, awake: true, standing: 2000, toStart: 3000, toFirstStop: 50)),
                     "after the alarm, near the leg's first stop but far from the trip's start")
        XCTAssertEqual(TripEnd.decide(look(asleep: false, awake: true, standing: 2000, toStart: 400, toFirstStop: 50)),
                       TripEnd.whyAlarm, "after the alarm, near the trip's start, 20 min still")
        XCTAssertNil(TripEnd.decide(look(asleep: false, awake: true, standing: 2000, toStart: 3000, offRoad: 100)),
                     "on the leg's road")
        XCTAssertNil(TripEnd.decide(look(vehicle: true)), "a vehicle found")
        XCTAssertEqual(TripEnd.where(legAt: 2, firstLeg: 1, vehicleFound: false, asleep: true, awake: false), .change)
        XCTAssertEqual(TripEnd.where(legAt: 1, firstLeg: 1, vehicleFound: false, asleep: true, awake: false), .first)
        XCTAssertNil(TripEnd.where(legAt: 1, firstLeg: 1, vehicleFound: false, asleep: false, awake: false))
    }
}
