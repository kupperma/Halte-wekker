import XCTest

/// (0.54.14) H3 "Trip line with you": the at-stop card's trip line, its tap targets, chips, badges, times, the part shown
/// below it, how busy, the next way and where a short train stops, against docs/here-line-vectors.json (Android checks
/// the same).
final class HereLineTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "here-line-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/here-line-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private static func num(_ o: Any?) -> Double { (o as? NSNumber)?.doubleValue ?? 0 }
    private static func int(_ o: Any?) -> Int? { (o as? NSNumber)?.intValue }
    private static func str(_ o: Any?) -> String { o as? String ?? "" }
    private static func optStr(_ o: Any?) -> String? { o as? String }
    private static func bool(_ o: Any?) -> Bool { o as? Bool ?? false }
    private func cases(_ k: String) throws -> [[String: Any]] { try XCTUnwrap(v[k] as? [[String: Any]], k) }

    private static let utc: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "HH:mm"
        return f
    }()
    private static func fmt(_ t: Double) -> String { utc.string(from: Date(timeIntervalSince1970: t)) }

    private static func level(_ s: String?) -> BusyBus.Level? {
        switch s {
        case "fine": return .fine
        case "busy": return .busy
        case "full": return .full
        default: return nil
        }
    }

    private static func leg(_ o: Any?) -> HereLine.Leg {
        let d: [String: Any] = o as? [String: Any] ?? [:]
        let ns: [HereLine.Notice] = (d["notices"] as? [[String: Any]] ?? []).map { n in
            HereLine.Notice(kind: TrainNotice.Kind(rawValue: str(n["kind"])) ?? .info, text: str(n["text"]), warn: bool(n["warn"]),
                            cut: TrainNotice.Cut(rawValue: str(n["cut"])) ?? .no)
        }
        var l = HereLine.Leg(departure: num(d["departure"]), arrival: num(d["arrival"]), scheduledDeparture: num(d["scheduledDeparture"]),
                             scheduledArrival: num(d["scheduledArrival"]), line: str(d["line"]), isTrain: bool(d["isTrain"]))
        l.live = d["live"] as? Bool ?? true
        l.cancelled = bool(d["cancelled"])
        l.tripId = str(d["tripId"])
        l.fromStop = str(d["fromStop"])
        l.toStop = str(d["toStop"])
        l.headsign = str(d["headsign"])
        l.platform = optStr(d["platform"])
        l.walkBefore = int(d["walkBefore"]) ?? 0
        l.notices = ns
        l.cars = int(d["cars"])
        l.standAt = optStr(d["standAt"])
        l.crowd = int(d["crowd"]) ?? 0
        l.bus = level(optStr(d["bus"]))
        return l
    }

    private static func legs(_ o: Any?) -> [HereLine.Leg] { (o as? [Any] ?? []).map(leg) }

    func test_constants() throws {
        let c = try XCTUnwrap(v["constants"] as? [String: Any])
        XCTAssertEqual(HereLine.lead, Self.num(c["lead"]))
        XCTAssertEqual(HereLine.gap, Self.num(c["gap"]))
        XCTAssertEqual(HereLine.tick, Self.num(c["tick"]))
        XCTAssertEqual(HereLine.minRide, Self.num(c["minRide"]))
        XCTAssertEqual(HereLine.minChange, Self.num(c["minChange"]))
        XCTAssertEqual(HereLine.minWalkEnd, Self.num(c["minWalkEnd"]))
        XCTAssertEqual(HereLine.hit, Self.num(c["hit"]))
        XCTAssertEqual(HereLine.badgeChar, Self.num(c["badgeChar"]))
        XCTAssertEqual(HereLine.badgePad, Self.num(c["badgePad"]))
        XCTAssertEqual(HereLine.timeChar, Self.num(c["timeChar"]))
        XCTAssertEqual(HereLine.labelGap, Self.num(c["labelGap"]))
    }

    func test_layouts() throws {
        for c in try cases("layouts") {
            let name = Self.str(c["name"])
            let width = Self.num(c["width"]), end = Self.num(c["end"])
            let legs = Self.legs(c["legs"])
            let tight = Self.int(c["tight"])
            let parts = HereLine.parts(width: width, legs: legs, end: end)
            let want = c["parts"] as? [[String: Any]] ?? []
            XCTAssertEqual(parts.count, want.count, name)
            for (p, w) in zip(parts, want) {
                XCTAssertEqual(p.kind.rawValue, Self.str(w["kind"]), name)
                XCTAssertEqual(p.x, Self.num(w["x"]), accuracy: 0.01, name)
                XCTAssertEqual(p.w, Self.num(w["w"]), accuracy: 0.01, name)
                XCTAssertEqual(p.leg, Self.int(w["leg"]), name)
            }
            let hits = HereLine.hits(parts, width: width)
            let wh = c["hits"] as? [[String: Any]] ?? []
            XCTAssertEqual(hits.count, wh.count, name)
            for (h, w) in zip(hits, wh) {
                XCTAssertEqual(h.key, Self.str(w["key"]), name)
                XCTAssertEqual(h.x, Self.num(w["x"]), accuracy: 0.01, name)
                XCTAssertEqual(h.w, Self.num(w["w"]), accuracy: 0.01, name)
            }
            let badges = HereLine.badges(parts, legs: legs, tight: tight, width: width)
            let wb = c["badges"] as? [[String: Any]] ?? []
            XCTAssertEqual(badges.map(\.text), wb.map { Self.str($0["text"]) }, name)
            for (b, w) in zip(badges, wb) {
                XCTAssertEqual(b.key, Self.str(w["key"]), name)
                XCTAssertEqual(b.x, Self.num(w["x"]), accuracy: 0.01, name)
                XCTAssertEqual(b.w, Self.num(w["w"]), accuracy: 0.01, name)
            }
            let times = HereLine.times(parts, legs: legs, end: end, width: width, fmt: Self.fmt)
            let wt = c["times"] as? [[String: Any]] ?? []
            XCTAssertEqual(times.map(\.text), wt.map { Self.str($0["text"]) }, name)
            for (t, w) in zip(times, wt) {
                XCTAssertEqual(t.x, Self.num(w["x"]), accuracy: 0.01, name)
                XCTAssertEqual(t.late, Self.bool(w["late"]), name)
                XCTAssertEqual(t.cancelled, Self.bool(w["cancelled"]), name)
                XCTAssertEqual(t.arrive, Self.bool(w["arrive"]), name)
            }
            XCTAssertEqual(HereLine.attention(legs, tight: tight), Self.str(c["attention"]), name)
        }
    }

    func test_chips() throws {
        for c in try cases("chips") {
            let name = Self.str(c["name"])
            let l = Self.leg(c["leg"])
            let chip = HereLine.chip(l)
            XCTAssertEqual(chip.state.rawValue, Self.str(c["state"]), name)
            XCTAssertEqual(chip.badge, Self.optStr(c["badge"]), name)
            XCTAssertEqual(HereLine.delay(l), Self.int(c["delay"]), name)
            XCTAssertEqual(HereLine.short(l), Self.bool(c["short"]), name)
        }
    }

    func test_details() throws {
        for c in try cases("details") {
            let name = Self.str(c["name"])
            let d = HereLine.detail(Self.str(c["key"]), legs: Self.legs(c["legs"]), end: Self.num(c["end"]), place: Self.str(c["place"]),
                                    tight: Self.int(c["tight"]), next: Self.optStr(c["next"]), fmt: Self.fmt)
            guard let w = c["detail"] as? [String: Any] else {
                XCTAssertNil(d, name)
                continue
            }
            let x = try XCTUnwrap(d, name)
            XCTAssertEqual(x.tone.rawValue, Self.str(w["tone"]), name)
            XCTAssertEqual(x.title, Self.str(w["title"]), name)
            XCTAssertEqual(x.titleWarn, Self.bool(w["titleWarn"]), name)
            XCTAssertEqual(x.sub, Self.str(w["sub"]), name)
            XCTAssertEqual(x.banner, Self.optStr(w["banner"]), name)
            XCTAssertEqual(x.next, Self.optStr(w["next"]), name)
            let lines = w["lines"] as? [[String: Any]] ?? []
            XCTAssertEqual(x.lines.map(\.text), lines.map { Self.str($0["text"]) }, name)
            XCTAssertEqual(x.lines.map(\.warn), lines.map { Self.bool($0["warn"]) }, name)
            if let l = w["load"] as? [String: Any] {
                XCTAssertEqual(x.load, HereLine.Load(level: Self.int(l["level"]) ?? -1, word: Self.str(l["word"]), source: Self.str(l["source"])), name)
            } else {
                XCTAssertNil(x.load, name)
            }
        }
    }

    func test_loads() throws {
        for c in try cases("loads") {
            let l = try XCTUnwrap(c["load"] as? [String: Any])
            XCTAssertEqual(HereLine.load(Self.leg(c["leg"])),
                           HereLine.Load(level: Self.int(l["level"]) ?? -1, word: Self.str(l["word"]), source: Self.str(l["source"])), Self.str(c["name"]))
        }
    }

    func test_next() throws {
        for c in try cases("next") {
            let ways: [HereLine.Way] = (c["ways"] as? [[String: Any]] ?? []).map { w in
                HereLine.Way(id: Self.str(w["id"]), arrive: Self.num(w["arrive"]), tight: Self.bool(w["tight"]), rides: w["rides"] as? [String] ?? [])
            }
            XCTAssertEqual(HereLine.next(ways, avoid: Self.str(c["avoid"])), Self.optStr(c["next"]), Self.str(c["name"]))
        }
        for c in try cases("nextWords") {
            XCTAssertEqual(HereLine.nextWords(name: Self.str(c["name"]), leaves: Self.str(c["leaves"]), arrive: Self.str(c["arrive"])), Self.str(c["words"]))
        }
    }

    func test_standAt() throws {
        for c in try cases("standAt") {
            let ls: [(letter: String, x: Double)] = (c["letters"] as? [[Any]] ?? []).map { (letter: Self.str($0.first), x: Self.num($0.last)) }
            XCTAssertEqual(HereLine.standAt(start: Self.num(c["start"]), end: Self.num(c["end"]), letters: ls), Self.optStr(c["standAt"]), Self.str(c["name"]))
        }
    }

    func test_selected() throws {
        for c in try cases("selected") {
            XCTAssertEqual(HereLine.selected(previous: Self.optStr(c["previous"]), keys: c["keys"] as? [String] ?? [], attention: Self.str(c["attention"])),
                           Self.str(c["selected"]), Self.str(c["name"]))
        }
    }

    func test_waitGreen() throws {
        for c in try cases("wait") {
            XCTAssertEqual(HereLine.waitGreen(minutes: Self.int(c["minutes"]) ?? 0, live: Self.bool(c["live"])), Self.bool(c["green"]))
        }
    }

    /// Every demo state's trip lays out, picks a part and says something about each part.
    func test_demoStates() {
        for s in HereLine.Demo.allCases {
            let d = HereLine.demo(s, now: 1_796_713_000)
            let parts = HereLine.parts(width: 342, legs: d.legs, end: d.end)
            XCTAssertFalse(parts.isEmpty, s.rawValue)
            let keys = HereLine.keys(parts)
            for k in keys {
                XCTAssertNotNil(HereLine.detail(k, legs: d.legs, end: d.end, place: d.place, tight: d.tight, next: d.next, fmt: Self.fmt), "\(s.rawValue) \(k)")
            }
            XCTAssertTrue(keys.contains(HereLine.attention(d.legs, tight: d.tight)), s.rawValue)
        }
        XCTAssertEqual(HereLine.chip(HereLine.demo(.cancelled, now: 0).legs[1]).state, .cancelled)
        XCTAssertEqual(HereLine.chip(HereLine.demo(.late, now: 0).legs[1]).state, .late)
        XCTAssertEqual(HereLine.chip(HereLine.demo(.short, now: 0).legs[1]).state, .short)
        XCTAssertEqual(HereLine.chip(HereLine.demo(.endsEarly, now: 0).legs[1]).state, .endsEarly)
        XCTAssertEqual(HereLine.load(HereLine.demo(.unknownBusy, now: 0).legs[1]).word, "Not known")
        XCTAssertNotNil(HereLine.demo(.cancelled, now: 0).next)
    }
}
