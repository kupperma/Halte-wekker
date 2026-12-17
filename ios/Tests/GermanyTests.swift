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

    private func ring(german: Bool = true, sleeping: Bool = true, quiet: Bool = false, hasLeg: Bool = true, hold: Bool = false,
                      on: Bool = true, arrival: Double? = 1500, planned: Double? = nil, plannedDep: Double? = nil,
                      train: Bool = true, wake: Double = 5000, now: Double = 60) -> Date? {
        RingRule.beforeStop(german: german, sleeping: sleeping, quietLeg: quiet, hasLeg: hasLeg, backupHold: hold, on: on,
                            arrival: arrival.map { t0.addingTimeInterval($0) }, planned: planned.map { t0.addingTimeInterval($0) },
                            plannedDeparture: plannedDep.map { t0.addingTimeInterval($0) }, legStart: t0,
                            isTrain: train, wakeMetres: wake, now: t0.addingTimeInterval(now))
    }

    func test_beforeStopArming() {
        // a short German U-Bahn leg (Alexanderplatz to Kottbusser Tor, about 2.5 km, 5 km wake distance, no fixes): armed,
        // 200 s before the arrival
        XCTAssertEqual(ring(), t0.addingTimeInterval(1300))
        XCTAssertEqual(ring(train: false, wake: 2000), t0.addingTimeInterval(1300))
        // a Dutch or Belgian stop: never
        XCTAssertNil(ring(german: false))
        // the backup off, a quiet leg, not asleep, no leg, a leg beginning: none
        XCTAssertNil(ring(on: false))
        XCTAssertNil(ring(quiet: true))
        XCTAssertNil(ring(sleeping: false))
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
        XCTAssertEqual(ReplanModes.asks(isBus: false, german: false), ["RAIL"])
        XCTAssertEqual(ReplanModes.asks(isBus: false, german: true), ["RAIL", "TRAM,FERRY"])
        // a Dutch leg asks exactly what it asked before (`Mode.transitModes`: "BUS" or "RAIL")
        XCTAssertEqual(ReplanModes.asks(isBus: false, german: false).first, "RAIL")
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

    func test_fold() throws {
        for c in try cases("fold") {
            XCTAssertEqual(PlaceSearchCore.fold(s(c, "text")), s(c, "want"), s(c, "why"))
        }
    }
}
