import XCTest

/// (0.53.0) The trip results chart against docs/results-chart-vectors.json (the vectors Android checks too).
final class ResultsChartTests: XCTestCase {
    private var v: [String: Any] = [:]
    private var off: Int = 3600
    private var trips: [ResultsChart.Trip] = []

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "results-chart-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/results-chart-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
        off = (v["offset"] as? NSNumber)?.intValue ?? 3600
        trips = (v["trips"] as? [[String: Any]] ?? []).map(Self.trip)
    }

    private static func num(_ o: Any?) -> Double { (o as? NSNumber)?.doubleValue ?? 0 }
    private static func opt(_ o: Any?) -> Double? { (o as? NSNumber)?.doubleValue }

    private static func trip(_ o: [String: Any]) -> ResultsChart.Trip {
        let legs: [ResultsChart.Leg] = (o["legs"] as? [[String: Any]] ?? []).map { l in
            ResultsChart.Leg(kind: l["kind"] as? String ?? "", label: l["label"] as? String ?? "", depart: num(l["depart"]), arrive: num(l["arrive"]))
        }
        var t = ResultsChart.Trip(id: o["id"] as? String ?? "", start: num(o["start"]), depart: num(o["depart"]), arrive: num(o["arrive"]), legs: legs)
        t.tight = o["tight"] as? Bool ?? false
        t.tightWords = o["tightWords"] as? String
        t.via = o["via"] as? String
        t.cancelled = o["cancelled"] as? Bool ?? false
        return t
    }

    private func cases(_ k: String) throws -> [[String: Any]] { try XCTUnwrap(v[k] as? [[String: Any]], k) }
    private func byId(_ id: String) throws -> ResultsChart.Trip { try XCTUnwrap(trips.first { $0.id == id }, id) }

    func test_tickMath() throws {
        for c in try cases("ticksMath") {
            let t: Double = Self.num(c["t"])
            XCTAssertEqual(ResultsChart.floorTick(t, off: off), Self.num(c["floor"]), c["name"] as? String ?? "")
            XCTAssertEqual(ResultsChart.ceilTick(t, off: off), Self.num(c["ceil"]), c["name"] as? String ?? "")
            XCTAssertEqual(ResultsChart.roundTick(t, off: off), Self.num(c["round"]), c["name"] as? String ?? "")
        }
    }

    func test_limits_and_initial() throws {
        for c in try cases("limits") {
            let now: Double = Self.num(c["now"])
            XCTAssertEqual(ResultsChart.minStart(now: now, off: off), Self.num(c["min"]), c["name"] as? String ?? "")
            XCTAssertEqual(ResultsChart.maxStart(lastDepart: Self.opt(c["last"]), now: now, off: off), Self.num(c["max"]), c["name"] as? String ?? "")
        }
        for c in try cases("initial") {
            let got: Double = ResultsChart.initialStart(now: Self.num(c["now"]), anchor: Self.opt(c["anchor"]), arriveBy: c["arriveBy"] as? Bool ?? false, off: off)
            XCTAssertEqual(got, Self.num(c["want"]), c["name"] as? String ?? "")
        }
    }

    func test_settle_step_more() throws {
        for c in try cases("settle") {
            let got: Double = ResultsChart.settle(start: Self.num(c["start"]), current: Self.num(c["current"]), projected: Self.num(c["projected"]),
                                                  min: Self.num(c["min"]), max: Self.num(c["max"]), reduceMotion: c["reduceMotion"] as? Bool ?? false, off: off)
            XCTAssertEqual(got, Self.num(c["want"]), c["name"] as? String ?? "")
        }
        for c in try cases("step") {
            let got: Double = ResultsChart.step(start: Self.num(c["start"]), by: (c["by"] as? NSNumber)?.intValue ?? 0, min: Self.num(c["min"]), max: Self.num(c["max"]))
            XCTAssertEqual(got, Self.num(c["want"]), c["name"] as? String ?? "")
        }
        for c in try cases("needsMore") {
            XCTAssertEqual(ResultsChart.needsMore(start: Self.num(c["start"]), loadedUntil: Self.opt(c["loadedUntil"])), c["want"] as? Bool, c["name"] as? String ?? "")
        }
    }

    func test_ticks() throws {
        for c in try cases("ticks") {
            let got: [ResultsChart.Tick] = ResultsChart.ticks(view: Self.num(c["view"]), width: Self.num(c["width"]), off: off)
            let want: [[String: Any]] = c["want"] as? [[String: Any]] ?? []
            XCTAssertEqual(got.count, want.count, c["name"] as? String ?? "")
            for (g, w) in zip(got, want) {
                XCTAssertEqual(g.t, Self.num(w["t"]))
                XCTAssertEqual(g.x, Self.num(w["x"]), accuracy: 0.01)
                XCTAssertEqual(g.full, w["full"] as? Bool)
                XCTAssertEqual(g.text, w["text"] as? String)
                XCTAssertEqual(g.visible, w["visible"] as? Bool, "\(c["name"] ?? "") \(g.text)")
            }
        }
    }

    func test_crossings() throws {
        for c in try cases("crossings") {
            let got = ResultsChart.crossings(from: Self.num(c["from"]), to: Self.num(c["to"]), now: Self.num(c["now"]), off: off)
            let w: [String: Any] = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(got.hours, (w["hours"] as? NSNumber)?.intValue, c["name"] as? String ?? "")
            XCTAssertEqual(got.now, w["now"] as? Bool, c["name"] as? String ?? "")
        }
    }

    func test_state_rows_best() throws {
        for c in try cases("state") {
            let t = try byId(c["id"] as? String ?? "")
            XCTAssertEqual(ResultsChart.state(t, now: Self.num(c["now"])).rawValue, c["want"] as? String, c["name"] as? String ?? "")
        }
        let can: [String: Any] = try XCTUnwrap(v["stateCancelled"] as? [String: Any])
        let ct = Self.trip(try XCTUnwrap(can["trip"] as? [String: Any]))
        XCTAssertEqual(ResultsChart.state(ct, now: Self.num(can["now"])).rawValue, can["want"] as? String)
        for c in try cases("rows") {
            let got: [String] = ResultsChart.rows(trips, start: Self.num(c["start"]), now: Self.num(c["now"]), best: c["best"] as? String,
                                                  max: (c["max"] as? NSNumber)?.intValue ?? 5).map(\.id)
            XCTAssertEqual(got, c["want"] as? [String], c["name"] as? String ?? "")
        }
        let field: [ResultsChart.Trip] = (v["fieldTrips"] as? [[String: Any]] ?? []).map(Self.trip)
        for c in try cases("best") {
            let ids: [String] = c["ids"] as? [String] ?? []
            let pool: [ResultsChart.Trip] = (trips + field).filter { ids.contains($0.id) }
            let got: String? = ResultsChart.best(pool, now: Self.num(c["now"]), fastest: c["fastest"] as? String)
            XCTAssertEqual(got, c["want"] as? String, c["name"] as? String ?? "")
        }
    }

    func test_segments_place_strip() throws {
        for c in try cases("segments") {
            let got: [ResultsChart.Segment] = ResultsChart.segments(try byId(c["id"] as? String ?? ""))
            let want: [[String: Any]] = c["want"] as? [[String: Any]] ?? []
            XCTAssertEqual(got.count, want.count)
            for (g, w) in zip(got, want) {
                XCTAssertEqual(g.kind.rawValue, w["kind"] as? String)
                XCTAssertEqual(g.from, Self.num(w["from"]))
                XCTAssertEqual(g.to, Self.num(w["to"]))
                XCTAssertEqual(g.label, w["label"] as? String)
                XCTAssertEqual(g.mode, w["mode"] as? String)
            }
        }
        for c in try cases("place") {
            let got = ResultsChart.place(from: Self.num(c["from"]), to: Self.num(c["to"]), origin: Self.num(c["origin"]), width: Self.num(c["width"]),
                                         minWidth: Self.num(c["minWidth"]))
            let w: [String: Any] = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(got.x, Self.num(w["x"]), accuracy: 0.01, c["name"] as? String ?? "")
            XCTAssertEqual(got.w, Self.num(w["w"]), accuracy: 0.01, c["name"] as? String ?? "")
        }
        for c in try cases("strip") {
            let got = ResultsChart.strip(try byId(c["id"] as? String ?? ""))
            let want: [[String: Any]] = c["want"] as? [[String: Any]] ?? []
            XCTAssertEqual(got.count, want.count)
            for (g, w) in zip(got, want) {
                XCTAssertEqual(g.kind, w["kind"] as? String)
                XCTAssertEqual(g.f, Self.num(w["f"]), accuracy: 0.001)
            }
        }
    }

    /// (0.53.2) Whole bars: the track fits the rows, the flag's room on the right, labels only where they fit.
    func test_span_scale_fits() throws {
        for c in try cases("span") {
            let ids: [String] = c["ids"] as? [String] ?? []
            let rs: [ResultsChart.Trip] = trips.filter { ids.contains($0.id) }
            XCTAssertEqual(ResultsChart.span(rs, start: Self.num(c["start"])), Self.num(c["want"]), c["name"] as? String ?? "")
        }
        for c in try cases("scale") {
            XCTAssertEqual(ResultsChart.scale(width: Self.num(c["width"]), span: Self.num(c["span"])), Self.num(c["want"]), accuracy: 0.000001)
        }
        for c in try cases("placeScaled") {
            let got = ResultsChart.place(from: Self.num(c["from"]), to: Self.num(c["to"]), origin: Self.num(c["origin"]), width: 0,
                                         minWidth: Self.num(c["minWidth"]), scale: Self.num(c["scale"]))
            let w: [String: Any] = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(got.x, Self.num(w["x"]), accuracy: 0.01, c["name"] as? String ?? "")
            XCTAssertEqual(got.w, Self.num(w["w"]), accuracy: 0.01, c["name"] as? String ?? "")
        }
        for c in try cases("ticksScaled") {
            let got: [ResultsChart.Tick] = ResultsChart.ticks(view: Self.num(c["view"]), width: Self.num(c["width"]), off: off, scale: Self.num(c["scale"]))
            let want: [[String: Any]] = c["want"] as? [[String: Any]] ?? []
            XCTAssertEqual(got.count, want.count, c["name"] as? String ?? "")
            for (g, w) in zip(got, want) {
                XCTAssertEqual(g.t, Self.num(w["t"]))
                XCTAssertEqual(g.x, Self.num(w["x"]), accuracy: 0.01)
                XCTAssertEqual(g.text, w["text"] as? String)
                XCTAssertEqual(g.visible, w["visible"] as? Bool)
            }
        }
        for c in try cases("labelFits") {
            XCTAssertEqual(ResultsChart.labelFits(text: Self.num(c["text"]), bar: Self.num(c["bar"])), c["want"] as? Bool)
        }
        for c in try cases("laterHint") {
            XCTAssertEqual(ResultsChart.laterHint(atEnd: c["atEnd"] as? Bool ?? false, loading: c["loading"] as? Bool ?? false), c["want"] as? String)
        }
    }

    func test_words() throws {
        let w: [String: Any] = try XCTUnwrap(v["words"] as? [String: Any])
        for c in w["hhmm"] as? [[String: Any]] ?? [] { XCTAssertEqual(ResultsChart.hhmm(Self.num(c["t"]), off: off), c["want"] as? String) }
        for c in w["range"] as? [[String: Any]] ?? [] { XCTAssertEqual(ResultsChart.rangeText(start: Self.num(c["start"]), off: off), c["want"] as? String) }
        for c in w["bubble"] as? [[String: Any]] ?? [] {
            XCTAssertEqual(ResultsChart.bubble(later: c["later"] as? Bool ?? false, start: Self.num(c["start"]), off: off), c["want"] as? String)
        }
        for c in w["announcement"] as? [[String: Any]] ?? [] {
            XCTAssertEqual(ResultsChart.announcement(start: Self.num(c["start"]), count: (c["count"] as? NSNumber)?.intValue ?? 0, off: off), c["want"] as? String)
        }
        for c in w["duration"] as? [[String: Any]] ?? [] { XCTAssertEqual(ResultsChart.duration((c["minutes"] as? NSNumber)?.intValue ?? 0), c["want"] as? String) }
        for c in w["bestWord"] as? [[String: Any]] ?? [] {
            XCTAssertEqual(ResultsChart.bestWord(dest: c["dest"] as? String ?? "", home: c["home"] as? Bool ?? false), c["want"] as? String)
        }
        let extra: [ResultsChart.Trip] = (v["tagTrips"] as? [[String: Any]] ?? []).map(Self.trip)
        for c in try cases("tags") {
            let id: String = c["id"] as? String ?? ""
            let tt: ResultsChart.Trip = try XCTUnwrap((trips + extra).first { $0.id == id })
            let got = ResultsChart.tag(tt, best: c["best"] as? Bool ?? false, bestWord: c["bestWord"] as? String ?? "")
            let want: [String: Any] = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(got.text, want["text"] as? String)
            XCTAssertEqual(got.tone.rawValue, want["tone"] as? String)
        }
        for c in try cases("labels") {
            let got: String = ResultsChart.label(try byId(c["id"] as? String ?? ""), now: Self.num(c["now"]), best: c["best"] as? Bool ?? false,
                                                 bestWord: c["bestWord"] as? String ?? "", off: off)
            XCTAssertEqual(got, c["want"] as? String)
        }
        let lc: [String: Any] = try XCTUnwrap(v["labelCancelled"] as? [String: Any])
        let ct = Self.trip(try XCTUnwrap(lc["trip"] as? [String: Any]))
        XCTAssertEqual(ResultsChart.label(ct, now: Self.num(lc["now"]), best: false, bestWord: "Best way home", off: off), lc["want"] as? String)
    }
}
