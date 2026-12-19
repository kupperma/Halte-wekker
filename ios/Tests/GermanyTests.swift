import XCTest

/// (0.57.0, Berlin) Haltewekker in Germany against docs/germany-vectors.json (the vectors Android's GermanyTest checks
/// too): which stops are plainly German (beside `Country.of`, unchanged), the Dutch rules that drop there, NS positions
/// and lookups never used for German legs and stops, the OVapi/NS downloads skipped when everything asked is German, a
/// German station's U-/S-Bahn platforms as one station, the time ring before a German stop, the Plan chart's room for
/// long trips to Germany and the ride tabs' words. Plus the rules only iOS has: the re-plan's modes and search's bias.
final class GermanyTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "germany-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/germany-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private var stations: [NSStation] {
        let url = Bundle(for: Self.self).url(forResource: NSCodes.fileName, withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../App/NSStations.json")
        return NSCodes.decode(try? Data(contentsOf: url))
    }

    private func cases(_ k: String) throws -> [[String: Any]] {
        let l = try XCTUnwrap(v[k] as? [[String: Any]], k)
        XCTAssertFalse(l.isEmpty, k)
        return l
    }
    private func s(_ c: [String: Any], _ k: String) -> String { (c[k] as? String) ?? "" }
    private func d(_ c: [String: Any], _ k: String) -> Double? { (c[k] as? NSNumber)?.doubleValue }
    private func b(_ c: [String: Any], _ k: String) -> Bool? { (c[k] as? NSNumber)?.boolValue }
    private func stops(_ o: Any?) -> [LiveNeed.Stop] {
        ((o as? [[String: Any]]) ?? []).map { x in
            (id: (x["id"] as? String) ?? "", lat: (x["lat"] as? NSNumber)?.doubleValue, lon: (x["lon"] as? NSNumber)?.doubleValue)
        }
    }

    // MARK: B1 plainly German

    /// The outline in the code is the one in the vectors, point for point.
    func test_outlineIsTheVectors() throws {
        let o = try XCTUnwrap(v["outline"] as? [[NSNumber]])
        XCTAssertEqual(o.count, Country.germanyOutline.count)
        for (p, q) in zip(o, Country.germanyOutline) {
            XCTAssertEqual(p[0].doubleValue, q.0)
            XCTAssertEqual(p[1].doubleValue, q.1)
        }
    }

    func test_inGermanyAndGerman() throws {
        for c in try cases("inGermany") {
            XCTAssertEqual(Country.inGermany(lat: try XCTUnwrap(d(c, "lat")), lon: try XCTUnwrap(d(c, "lon"))), b(c, "want"), s(c, "why"))
        }
        for c in try cases("german") {
            XCTAssertEqual(Country.german(id: s(c, "id"), lat: d(c, "lat"), lon: d(c, "lon")), b(c, "want"), "\(s(c, "id")) \(s(c, "why"))")
        }
        for c in try cases("germanStation") {
            XCTAssertEqual(StopRail.germanStation(s(c, "id")), c["want"] as? String, s(c, "id"))
        }
    }

    func test_onlyGermanyAbroadAllAbroad() throws {
        for c in try cases("onlyGermany") { XCTAssertEqual(Country.onlyGermany(stops(c["stops"])), b(c, "want"), s(c, "why")) }
        for c in try cases("abroad") {
            XCTAssertEqual(Country.abroad(id: s(c, "id"), lat: d(c, "lat"), lon: d(c, "lon")), b(c, "want"), s(c, "why"))
        }
        for c in try cases("allAbroad") { XCTAssertEqual(Country.allAbroad(stops(c["stops"])), b(c, "want"), s(c, "why")) }
    }

    /// No Dutch station is taken for a German one by where it is (as BelgiumTests checks for Belgium), and `of` still
    /// calls every one Dutch.
    func test_everyNSStationStaysDutch() {
        let l = stations
        XCTAssertGreaterThan(l.count, 350)
        for st in l {
            XCTAssertFalse(Country.inGermany(lat: st.lat, lon: st.lon), "\(st.code) \(st.name)")
            XCTAssertFalse(Country.german(id: "", lat: st.lat, lon: st.lon), st.code)
            XCTAssertFalse(Country.abroad(id: "", lat: st.lat, lon: st.lon), st.code)
            XCTAssertEqual(Country.of(id: "", lat: st.lat, lon: st.lon), .nl, st.code)
        }
    }

    /// Whatever `of` calls Belgian is never German: every point of Belgium's outline, a position next to the German
    /// border inside it, and Eupen.
    func test_belgiumNeverGerman() {
        for (la, lo) in Country.outline {
            XCTAssertFalse(Country.german(id: "", lat: la, lon: lo), "\(la),\(lo)")
        }
        XCTAssertFalse(Country.german(id: "", lat: 50.63, lon: 6.03))
        XCTAssertFalse(Country.german(id: "", lat: 50.66, lon: 6.20))
        XCTAssertFalse(Country.german(id: "be-sncb_S8821006", lat: nil, lon: nil))
    }

    /// `of` is untouched: a Berlin stop is still Dutch there (every Dutch/Belgian gate keeps its answer), Frankfurt other.
    func test_ofUnchanged() {
        XCTAssertEqual(Country.of(id: "de-VBB_de:11000:900100003:2:53", lat: 52.5219, lon: 13.4132), .nl)
        XCTAssertEqual(Country.of(id: "de-DELFI_000008000105", lat: 50.107, lon: 8.663), .other)
        XCTAssertFalse(Country.onlyBelgium([(id: "", lat: 52.5219, lon: 13.4132)]))
    }

    // MARK: B6 no NS lookups for German stops

    func test_notDutchAndRailSource() throws {
        for c in try cases("notDutch") { XCTAssertEqual(NSCodes.notDutch(s(c, "id")), b(c, "want"), s(c, "id")) }
        let i = NSCodes.Index(stations)
        for c in try cases("railSource") {
            let got: String? = Country.railSource(id: s(c, "id"), name: s(c, "name"), lat: d(c, "lat"), lon: d(c, "lon")) { id, n in
                NSCodes.code(forStopId: id, name: n, in: i)
            }
            XCTAssertEqual(got, c["want"] as? String, "\(s(c, "name"))")
        }
    }

    // MARK: B4, B5 live feeds

    func test_liveNeed() throws {
        for c in try cases("nsEligible") {
            XCTAssertEqual(LiveNeed.nsEligible(s(c, "tripId"), stops: stops(c["stops"])), b(c, "want"), s(c, "why"))
        }
        for c in try cases("germanTrip") {
            XCTAssertEqual(LiveNeed.germanTrip(s(c, "tripId"), stops: stops(c["stops"])), b(c, "want"), s(c, "why"))
        }
        for c in try cases("inFeed") {
            XCTAssertEqual(LiveNeed.inFeed(s(c, "tripId"), isTrain: b(c, "isTrain") ?? false, stops: stops(c["stops"])), b(c, "want"), s(c, "why"))
        }
        for c in try cases("skipFeeds") {
            var place: GeoPoint?
            if let p = c["place"] as? [String: Any], let la = (p["lat"] as? NSNumber)?.doubleValue, let lo = (p["lon"] as? NSNumber)?.doubleValue {
                place = GeoPoint(lat: la, lon: lo)
            }
            let trips: [LiveNeed.Trip] = ((c["trips"] as? [[String: Any]]) ?? []).map { t in
                LiveNeed.Trip(tripId: (t["tripId"] as? String) ?? "", stops: stops(t["stops"]))
            }
            XCTAssertEqual(LiveNeed.skipFeeds(place: place, trips: trips), b(c, "want"), s(c, "why"))
        }
    }

    /// The ride tabs' words: "NS live times" on a live train unless the leg is German (a Belgian one as before).
    func test_liveWords() throws {
        for c in try cases("liveWords") {
            let st = stops(c["stops"])
            let g: Bool = Country.onlyGermany(st)
            XCTAssertEqual(g, b(c, "german"), s(c, "why"))
            XCTAssertEqual(RideTabs.liveWords(train: b(c, "train") ?? false, german: g), c["want"] as? String, s(c, "why"))
            var l = RideTabs.LegIn(train: b(c, "train") ?? false, line: "S7", name: "S7", from: "A", to: "B")
            l.dep = 10_000; l.live = true; l.german = g
            XCTAssertEqual(RideTabs.sub(l, index: 1, current: 0, now: 9_000, gps: nil), "leaves in 16 min · " + ((c["want"] as? String) ?? ""))
        }
    }

    // MARK: B8 rail stops and their key

    func test_railStopAndNearKey() throws {
        for c in try cases("railStop") {
            XCTAssertEqual(StopRail.isRail(modes: (c["modes"] as? [String]) ?? [], id: s(c, "id")), b(c, "want"), s(c, "why"))
        }
        for c in try cases("nearKey") {
            XCTAssertEqual(StopRail.nearKey(id: s(c, "id"), parentId: c["parentId"] as? String, modes: (c["modes"] as? [String]) ?? []),
                           c["want"] as? String, s(c, "why"))
        }
        // today's rule, unchanged for any stop without a German DHID
        XCTAssertTrue(StopRail.isRail(modes: ["RAIL"], id: "nl-OpenOV_1"))
        XCTAssertTrue(StopRail.isRail(modes: ["LONG_DISTANCE"], id: "x"))
        XCTAssertTrue(StopRail.isRail(modes: ["HIGHSPEED"], id: "x"))
        XCTAssertFalse(StopRail.isRail(modes: ["SUBWAY", "BUS"], id: "nl-OpenOV_stoparea:1"))
        XCTAssertFalse(StopRail.isRail(modes: [], id: "de-VBB_de:11000:900100003::5"))
    }

    /// Nearby's row (`nearRow`): every stop without a German station in its id gets exactly today's rail flag, board id
    /// and key (the rows NearbyStore and the stops around you had inline); a German one groups by `nearKey`.
    func test_nearRowKeepsDutchRows() throws {
        let dutch: [(String, String?, [String])] = [
            ("nl-OpenOV_9100001", "nl-OpenOV_stoparea:999001", ["SUBWAY"]),
            ("nl-OpenOV_9100002", "nl-OpenOV_stoparea:999003", ["REGIONAL_RAIL"]),
            ("nl-OpenOV_9100003", nil, ["BUS"]),
            ("de-DELFI_000008400058", nil, ["HIGHSPEED_RAIL"]),
            ("nl-OpenOV_9100004", "nl-OpenOV_stoparea:999004", ["LONG_DISTANCE", "BUS"]),
        ]
        for (id, parent, modes) in dutch {
            let rail: Bool = modes.contains { $0.contains("RAIL") || $0 == "LONG_DISTANCE" || $0 == "HIGHSPEED" }
            let was: String = rail ? (parent ?? id) : id
            let row = StopRail.nearRow(id: id, parentId: parent, modes: modes)
            XCTAssertEqual(row.rail, rail, id)
            XCTAssertEqual(row.board, was, id)
            XCTAssertEqual(row.key, was, id)
        }
        for c in try cases("nearKey") {
            let row = StopRail.nearRow(id: s(c, "id"), parentId: c["parentId"] as? String, modes: (c["modes"] as? [String]) ?? [])
            XCTAssertEqual(row.key, c["want"] as? String, s(c, "why"))
        }
    }

    /// S+U Alexanderplatz in the v1 map's answer (its VBB U-/S-Bahn platforms, the DELFI copies of its RE platforms, trams
    /// and buses; public stop ids, no times): one station, asked by a real id; trams and buses each as before.
    func test_berlinStationIsOneStation() throws {
        let url = Bundle(for: Self.self).url(forResource: "map-stops-alexanderplatz", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("map-stops-alexanderplatz.json")
        let list = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
        var seen = Set<String>()
        var out: [(id: String, name: String, rail: Bool)] = []
        for m in list {
            guard let id = m["stopId"] as? String, let name = m["name"] as? String else { continue }
            let row = StopRail.nearRow(id: id, parentId: m["parentId"] as? String, modes: (m["modes"] as? [String]) ?? [])
            guard seen.insert(row.key).inserted else { continue }
            out.append((id: row.board, name: name, rail: row.rail))
        }
        let rail = out.filter(\.rail)
        XCTAssertEqual(rail.count, 1, "\(rail)")
        XCTAssertEqual(rail.first?.id, "de-VBB_de:11000:900100003")
        XCTAssertEqual(rail.first?.name, "S+U Alexanderplatz Bhf (Berlin)")
        XCTAssertEqual(out.filter { $0.name == "S+U Alexanderplatz Bhf (Berlin)" }.count, 1)
        XCTAssertFalse(out.contains { $0.id.hasPrefix("de-DELFI_de:11000:900100003") })
        XCTAssertTrue(out.contains { $0.id == "de-VBB_de:11000:900100026::1" && !$0.rail })
        // the widget's list: the station's platforms are rail now ("Station"), its grouping as before
        let near = WidgetSourceCore.nearest(json: list, lat: 52.5219, lon: 13.4132, maxMetres: 1500, count: 20)
        XCTAssertTrue(near.contains { $0.stop.id == "de-VBB_de:11000:900100003" && $0.stop.rail })
        XCTAssertTrue(near.contains { $0.stop.id.hasPrefix("de-VBB_de:11000:900100026::") && !$0.stop.rail })
    }

    // MARK: B2 the time ring before a German stop

    func test_beforeArrival() throws {
        for c in try cases("beforeArrival") {
            let got: Double? = RingRule.beforeArrival(arrival: d(c, "arrival"), isTrain: b(c, "isTrain") ?? false,
                                                      wakeMetres: d(c, "wakeMetres") ?? 0, now: d(c, "now") ?? 0, enabled: b(c, "enabled") ?? false)
            XCTAssertEqual(got, d(c, "want"), s(c, "why"))
        }
    }

    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func ring(german: Bool = true, sleeping: Bool = true, awake: Bool = false, quiet: Bool = false, hasLeg: Bool = true,
                      hold: Bool = false, on: Bool = true, arrival: Double? = 1500, planned: Double? = nil, plannedDep: Double? = nil,
                      train: Bool = true, wake: Double = 5000, now: Double = 60, armed: Double? = nil) -> Date? {
        RingRule.beforeStop(german: german, sleeping: sleeping, awake: awake, quietLeg: quiet, hasLeg: hasLeg, backupHold: hold, on: on,
                            arrival: arrival.map { t0.addingTimeInterval($0) }, planned: planned.map { t0.addingTimeInterval($0) },
                            plannedDeparture: plannedDep.map { t0.addingTimeInterval($0) }, legStart: t0,
                            isTrain: train, wakeMetres: wake, now: t0.addingTimeInterval(now), armed: armed.map { t0.addingTimeInterval($0) })
    }

    func test_beforeStopArming() {
        // a German leg asleep (a long one, or a short one before any fix: no wake rule has fired yet): armed, 200 s before
        // the arrival with the 5 km train wake distance (a bus with 2 km at 10 m/s: 200 s too)
        XCTAssertEqual(ring(), t0.addingTimeInterval(1300))
        XCTAssertEqual(ring(train: false, wake: 2000), t0.addingTimeInterval(1300))
        // a Dutch or Belgian stop: never
        XCTAssertNil(ring(german: false))
        // the backup off, not asleep (awake after a ring), no leg, a leg beginning: none
        XCTAssertNil(ring(on: false))
        XCTAssertNil(ring(sleeping: false))
        XCTAssertNil(ring(sleeping: false, awake: true))
        XCTAssertNil(ring(hasLeg: false))
        XCTAssertNil(ring(hold: true))
        // the backup's own arrival first; the planned ride's only with none, and only when it leaves within 40 min
        XCTAssertEqual(ring(arrival: 1500, planned: 900, plannedDep: 0), t0.addingTimeInterval(1300))
        XCTAssertEqual(ring(arrival: nil, planned: 1800, plannedDep: 300), t0.addingTimeInterval(1600))
        XCTAssertEqual(ring(arrival: nil, planned: 1800, plannedDep: -2399), t0.addingTimeInterval(1600))
        XCTAssertNil(ring(arrival: nil, planned: 4000, plannedDep: 2400))
        XCTAssertNil(ring(arrival: nil, planned: 4000, plannedDep: 3000))
        XCTAssertNil(ring(arrival: nil, planned: 1800, plannedDep: nil))
        XCTAssertNil(ring(arrival: nil, planned: nil, plannedDep: 0))
        // not within 30 s of now
        XCTAssertEqual(ring(now: 1269), t0.addingTimeInterval(1300))
        XCTAssertNil(ring(now: 1270))
    }

    /// A short German U-Bahn leg (Alexanderplatz to Kottbusser Tor, about 2.5 km, 5 km wake distance) goes quiet at once:
    /// started with a fix inside its wake distance, on its first fix there, after a hand pick there, or 60 s into dead
    /// reckoning (phase awake, a quiet leg). The ring by time stays armed then, for a German stop only.
    func test_beforeStopOnAQuietLeg() {
        XCTAssertEqual(ring(sleeping: false, awake: true, quiet: true), t0.addingTimeInterval(1300))
        XCTAssertEqual(ring(sleeping: false, awake: true, quiet: true, train: false, wake: 2000), t0.addingTimeInterval(1300))
        // Dutch and Belgian quiet legs: none, as before
        XCTAssertNil(ring(german: false, sleeping: false, awake: true, quiet: true))
        // the other gates as on a sleeping leg
        XCTAssertNil(ring(sleeping: false, awake: true, quiet: true, on: false))
        XCTAssertNil(ring(sleeping: false, awake: true, quiet: true, hold: true))
        XCTAssertNil(ring(sleeping: false, awake: true, quiet: true, hasLeg: false))
        // ringing or done (neither asleep nor awake): none
        XCTAssertNil(ring(sleeping: false, awake: false, quiet: true))
    }

    /// (Android `GermanyTest.shortGermanLegKeepsItsTimeRing`) The whole way on a short U-Bahn hop: S+U Alexanderplatz to
    /// Kottbusser Tor (public station positions, about 2.6 km) with the 5 km train wake distance is a short leg; its first
    /// fix inside the wake distance makes it quiet; the ring by time, armed while it slept, is still armed 200 s before the
    /// arrival. The same hop ending at a Dutch stop (Utrecht Centraal) has none once quiet, as before.
    func test_shortGermanLegKeepsItsTimeRing() {
        let from = GeoPoint(lat: 52.5219, lon: 13.4132), to = GeoPoint(lat: 52.4991, lon: 13.4180)
        let span: Double = Geo.metres(from, to)
        XCTAssertLessThan(span, 3000)
        let short: Bool = ShortLeg.isShort(spanMetres: span, wakeMetres: 5000)
        XCTAssertTrue(short)
        XCTAssertEqual(ShortLeg.onFire(legAge: 30, short: short), .quiet)
        let german: Bool = Country.german(id: "", lat: to.lat, lon: to.lon)
        XCTAssertTrue(german)
        // asleep before the first fix: armed, 200 s before the arrival (1500 s)
        let armed: Date? = ring(german: german, now: 20)
        XCTAssertEqual(armed, t0.addingTimeInterval(1300))
        // quiet since the first fix (awake, a quiet leg): kept, at the same time
        XCTAssertEqual(ring(german: german, sleeping: false, awake: true, quiet: true, now: 30, armed: 1300), t0.addingTimeInterval(1300))
        // a Dutch stop: none on the quiet leg, as before
        let dutch: Bool = Country.german(id: "", lat: 52.0894, lon: 5.1101)
        XCTAssertFalse(dutch)
        XCTAssertNil(ring(german: dutch, sleeping: false, awake: true, quiet: true, now: 30, armed: 1300))
    }

    /// Once armed, its last 30 s don't drop it: the same arrival refreshed keeps it, one moved a little keeps it moved, one
    /// moved earlier past now rings at once. Only a gate going off, or no arrival at all, drops it.
    func test_beforeStopKeptOnceArmed() {
        // armed for 1300; 20 s before, the live time refreshed unchanged or 5 s later
        XCTAssertEqual(ring(now: 1280, armed: 1300), t0.addingTimeInterval(1300))
        XCTAssertEqual(ring(arrival: 1505, now: 1280, armed: 1300), t0.addingTimeInterval(1305))
        // 40 s before, the arrival 30 s earlier: at its own (earlier) time, in 10 s
        XCTAssertEqual(ring(arrival: 1470, now: 1260, armed: 1300), t0.addingTimeInterval(1270))
        // 60 s before, the arrival 2 minutes earlier: its time gone, so now
        XCTAssertEqual(ring(arrival: 1380, now: 1240, armed: 1300), t0.addingTimeInterval(1241))
        // its own time reached: never in the past
        XCTAssertEqual(ring(now: 1300, armed: 1300), t0.addingTimeInterval(1301))
        // a later arrival moves it later, as when arming
        XCTAssertEqual(ring(arrival: 1800, now: 1280, armed: 1300), t0.addingTimeInterval(1600))
        // not armed: the 30 s rule as before
        XCTAssertNil(ring(now: 1280))
        // gates off or no arrival: dropped, armed or not
        XCTAssertNil(ring(on: false, now: 1280, armed: 1300))
        XCTAssertNil(ring(german: false, now: 1280, armed: 1300))
        XCTAssertNil(ring(sleeping: false, now: 1280, armed: 1300))
        XCTAssertNil(ring(hold: true, now: 1280, armed: 1300))
        XCTAssertNil(ring(arrival: nil, now: 1280, armed: 1300))
        // armed on a quiet leg: kept the same way
        XCTAssertEqual(ring(sleeping: false, awake: true, quiet: true, now: 1280, armed: 1300), t0.addingTimeInterval(1300))
    }

    /// docs/germany-vectors.json `quietRing` (Android `QuietRing.armed`): asleep, or quiet with a German stop.
    func test_quietRing() throws {
        for c in try cases("quietRing") {
            let phase: String = s(c, "phase")
            XCTAssertEqual(RingRule.quietRing(sleeping: phase == "sleeping", awake: phase == "awake", quiet: b(c, "quiet") ?? false,
                                              german: b(c, "german") ?? false), b(c, "want"), s(c, "why"))
        }
    }

    /// For the same arrival the time ring is always before the backup 3 minutes after it: 180 + max(120, m/v) s.
    func test_beforeStopNeverAfterTheBackup() {
        for wake in stride(from: 0.0, through: 20000, by: 500) {
            for train in [true, false] {
                let a: Date = t0.addingTimeInterval(3600)
                let r = RingRule.beforeStop(german: true, sleeping: true, quietLeg: false, hasLeg: true, backupHold: false, on: true,
                                            arrival: a, planned: nil, plannedDeparture: nil, legStart: t0, isTrain: train,
                                            wakeMetres: wake, now: t0)
                let backup = RingRule.backupAt(.atArrival, arrival: a, legStart: t0, now: t0, wakeUp: true)
                XCTAssertNotNil(r); XCTAssertNotNil(backup)
                if let at = r, let bk = backup {
                    XCTAssertEqual(bk.timeIntervalSince(at), 180 + max(120, wake / (train ? 25 : 10)), accuracy: 0.001)
                    XCTAssertGreaterThanOrEqual(bk.timeIntervalSince(at), 300)
                }
            }
        }
    }

    // MARK: B9 the Plan chart

    func test_chartCap() throws {
        for c in try cases("chartCap") {
            XCTAssertEqual(ResultsChart.cap(shortest: d(c, "shortest"), german: b(c, "german") ?? false), d(c, "want"), s(c, "why"))
        }
        XCTAssertEqual(ResultsChart.cap(shortest: nil, german: false), ResultsChart.maxSpan)
    }

    /// Two 7-hour trips to Berlin (made-up times): both get a row with the cap; none with today's five hours.
    func test_chartRowsForLongTrips() {
        let start: Double = 1_900_000_000
        let a = ResultsChart.Trip(id: "a", start: start + 600, depart: start + 900, arrive: start + 600 + 25200,
                                  legs: [ResultsChart.Leg(kind: "train", label: "ICE", depart: start + 900, arrive: start + 600 + 25200)])
        let b = ResultsChart.Trip(id: "b", start: start + 4200, depart: start + 4500, arrive: start + 4200 + 26000,
                                  legs: [ResultsChart.Leg(kind: "train", label: "IC", depart: start + 4500, arrive: start + 4200 + 26000)])
        let shortest: Double? = [a, b].map { $0.arrive - $0.start }.min()
        let cap: Double = ResultsChart.cap(shortest: shortest, german: true)
        XCTAssertEqual(cap, 32400)
        XCTAssertEqual(ResultsChart.rows([a, b], start: start, now: start, cap: cap).count, 2)
        XCTAssertEqual(ResultsChart.rows([a, b], start: start, now: start).count, 0)
        XCTAssertEqual(ResultsChart.rows([a, b], start: start, now: start, cap: ResultsChart.cap(shortest: shortest, german: false)).count, 0)
        let rows = ResultsChart.rows([a, b], start: start, now: start, cap: cap)
        XCTAssertLessThanOrEqual(ResultsChart.span(rows, start: start, cap: cap), cap)
        XCTAssertEqual(ResultsChart.span(rows, start: start), ResultsChart.maxSpan)
    }

    // MARK: B10 the re-plan's modes (iOS only)

    func test_replanModes() {
        XCTAssertEqual(ReplanModes.asks(isBus: true, german: false), ["BUS"])
        XCTAssertEqual(ReplanModes.asks(isBus: true, german: true), ["BUS"])
        // (improve B19, D13) a Dutch non-bus leg (a Dutch tram is a train leg in the app) now gets the tram ask too
        XCTAssertEqual(ReplanModes.asks(isBus: false, german: false), ["RAIL", "TRAM,FERRY"])
        XCTAssertEqual(ReplanModes.asks(isBus: false, german: true), ["RAIL", "TRAM,FERRY"])
        // a Dutch leg's first ask is exactly what it asked before (`Mode.transitModes`: "BUS" or "RAIL")
        XCTAssertEqual(ReplanModes.asks(isBus: false, german: false).first, "RAIL")
    }

    /// The tram ask goes out only after an ask that found nothing and did not fail (no signal underground is no tram
    /// leg), and takes only one ride of the planned line, for the leg you're on no later than planned.
    func test_replanTramAnswers() {
        XCTAssertTrue(ReplanModes.askNext(found: 0, failed: false))
        XCTAssertFalse(ReplanModes.askNext(found: 0, failed: true))
        XCTAssertFalse(ReplanModes.askNext(found: 2, failed: false))
        let planned = t0.addingTimeInterval(1500)
        // the first ask ("RAIL", "BUS"): every answer, as before, whatever its line or time
        XCTAssertTrue(ReplanModes.takes(ask: 0, plannedLine: "U8", lines: ["U2", "S8"], arrival: planned.addingTimeInterval(600), plannedArrival: planned, current: true))
        XCTAssertTrue(ReplanModes.takes(ask: 0, plannedLine: nil, lines: ["M10"], arrival: planned, plannedArrival: nil, current: false))
        // the tram ask: the M10 leg takes the M10, on time or early
        XCTAssertTrue(ReplanModes.takes(ask: 1, plannedLine: "M10", lines: ["M10"], arrival: planned, plannedArrival: planned, current: true))
        XCTAssertTrue(ReplanModes.takes(ask: 1, plannedLine: "M10", lines: ["M10"], arrival: planned.addingTimeInterval(-60), plannedArrival: planned, current: true))
        XCTAssertTrue(ReplanModes.takes(ask: 1, plannedLine: "M10", lines: ["M10"], arrival: planned, plannedArrival: nil, current: true))
        // a later one of that line on the leg you're on: no (the planned time stays for the backup and the ring by time)
        XCTAssertFalse(ReplanModes.takes(ask: 1, plannedLine: "M10", lines: ["M10"], arrival: planned.addingTimeInterval(1), plannedArrival: planned, current: true))
        // a later leg's next ride: later is fine (it is the next tram, shown, no alarm input)
        XCTAssertTrue(ReplanModes.takes(ask: 1, plannedLine: "M10", lines: ["M10"], arrival: planned.addingTimeInterval(600), plannedArrival: planned, current: false))
        // never a tram for a U-Bahn or S-Bahn leg, nor two rides, nor with no planned line
        XCTAssertFalse(ReplanModes.takes(ask: 1, plannedLine: "U2", lines: ["M2"], arrival: planned, plannedArrival: planned, current: true))
        XCTAssertFalse(ReplanModes.takes(ask: 1, plannedLine: "U2", lines: ["M2"], arrival: planned, plannedArrival: planned, current: false))
        XCTAssertFalse(ReplanModes.takes(ask: 1, plannedLine: "M10", lines: ["M10", "M2"], arrival: planned, plannedArrival: planned, current: true))
        XCTAssertFalse(ReplanModes.takes(ask: 1, plannedLine: nil, lines: ["M10"], arrival: planned, plannedArrival: nil, current: false))
        XCTAssertFalse(ReplanModes.takes(ask: 1, plannedLine: " ", lines: [" "], arrival: planned, plannedArrival: nil, current: false))
    }

    // MARK: B7 search's bias (iOS only)

    func test_searchBias() {
        let home = GeoPoint(lat: 52.09, lon: 5.12)
        let berlin = GeoPoint(lat: 52.5219, lon: 13.4132)
        let utrecht = GeoPoint(lat: 52.0889, lon: 5.1103)
        XCTAssertEqual(SearchBias.pick(here: berlin, hereAge: 120, home: home), berlin)
        XCTAssertEqual(SearchBias.pick(here: berlin, hereAge: 3600, home: home), berlin)
        XCTAssertEqual(SearchBias.pick(here: berlin, hereAge: 3601, home: home), home)
        XCTAssertEqual(SearchBias.pick(here: berlin, hereAge: nil, home: home), home)
        XCTAssertEqual(SearchBias.pick(here: nil, hereAge: 10, home: home), home)
        XCTAssertEqual(SearchBias.pick(here: utrecht, hereAge: 10, home: home), home)
        // Bad Nieuweschans and Aachen: today's handling
        XCTAssertEqual(SearchBias.pick(here: GeoPoint(lat: 53.1844, lon: 7.19937), hereAge: 10, home: home), home)
        XCTAssertEqual(SearchBias.pick(here: GeoPoint(lat: 50.7678, lon: 6.0915), hereAge: 10, home: home), home)
        XCTAssertTrue(SearchBias.usesHere(here: berlin, hereAge: 0))
        XCTAssertFalse(SearchBias.usesHere(here: berlin, hereAge: -5))
        XCTAssertFalse(SearchBias.usesHere(here: utrecht, hereAge: 0))
    }

    // MARK: B12 no home auto-plans or last way home in Germany, B15 ß in place search

    /// You're in Germany only by a plainly German position; unknown, the Netherlands and Belgium: as before.
    func test_awayInGermany() {
        XCTAssertTrue(Country.awayInGermany(GeoPoint(lat: 52.5251, lon: 13.3694)))        // Berlin Hbf
        XCTAssertFalse(Country.awayInGermany(nil))
        XCTAssertFalse(Country.awayInGermany(GeoPoint(lat: 52.0894, lon: 5.1101)))        // Utrecht Centraal
        XCTAssertFalse(Country.awayInGermany(GeoPoint(lat: 50.8454, lon: 4.3571)))        // Brussel-Centraal
        XCTAssertFalse(Country.awayInGermany(GeoPoint(lat: 53.1844, lon: 7.19937)))       // Bad Nieuweschans
    }

    /// docs/germany-vectors.json `farInGermany` (Android `Country.farInGermany`): only far away in Germany (over 400 km
    /// from home or school) does the home card stop planning by itself; Köln, Münster, Frankfurt: as before.
    func test_farInGermany() throws {
        func point(_ o: Any?) -> GeoPoint? {
            guard let m = o as? [String: Any], let la = (m["lat"] as? NSNumber)?.doubleValue, let lo = (m["lon"] as? NSNumber)?.doubleValue else { return nil }
            return GeoPoint(lat: la, lon: lo)
        }
        for c in try cases("farInGermany") {
            XCTAssertEqual(Country.farInGermany(point(c["here"]), target: point(c["target"])), b(c, "want"), s(c, "why"))
        }
    }

    /// docs/germany-vectors.json `choiceKey` (Android `StopRail.choiceKey`), and the setup's stop choices with it: a
    /// Berlin station's VBB and DELFI copies are one choice, asked by a real id; Dutch choices as before.
    func test_choiceKey() throws {
        for c in try cases("choiceKey") {
            XCTAssertEqual(StopRail.choiceKey(parentId: c["parentId"] as? String, name: s(c, "name")), c["want"] as? String, s(c, "why"))
        }
        let raw = [SetupStopRaw(id: "de-VBB_de:11000:900100003:2:53", name: "S+U Alexanderplatz Bhf (Berlin)", parentId: "de-VBB_de:11000:900100003", metres: 120, rail: true),
                   SetupStopRaw(id: "de-DELFI_de:11000:900100003:1:50", name: "S+U Alexanderplatz Bhf (Berlin)", parentId: "de-DELFI_de:11000:900100003", metres: 90, rail: true),
                   SetupStopRaw(id: "p2", name: "Veghel, Busstation", parentId: "area", metres: 300, rail: false),
                   SetupStopRaw(id: "p1", name: "Veghel, Busstation", parentId: "area", metres: 250, rail: false)]
        let got = SetupLogic.stopChoices(raw)
        XCTAssertEqual(got.map(\.id), ["de-DELFI_de:11000:900100003", "area"])
        XCTAssertEqual(got.map(\.metres), [90, 250])
    }

    func test_fold() throws {
        for c in try cases("fold") {
            XCTAssertEqual(PlaceSearchCore.fold(s(c, "text")), s(c, "want"), s(c, "why"))
        }
    }
}
