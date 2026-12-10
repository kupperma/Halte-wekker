import XCTest

/// The travel core's unit vectors (SPEC 4.1-4.2, VECTORS-PLAN 3.1): docs/travel/tc-time-vectors.json, shared with
/// Android's TravelCoreTest. One test per section; a section without a test, or a test without a section, fails.
final class TravelCoreTests: XCTestCase {
    private static let timeSections: Set<String> = ["isLive", "view", "delay", "label", "hhmm"]
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        v = try TravelFiles.object("tc-time-vectors.json")
    }

    func test_sections() {
        let present = Set(v.filter { $0.value is [Any] }.keys)
        XCTAssertEqual(present, Self.timeSections, "tc-time-vectors.json sections and this test's list differ")
    }

    func test_isLive() throws {
        let list = try cases("isLive")
        XCTAssertGreaterThanOrEqual(list.count, 14)
        for c in list {
            let name = c["name"] as? String ?? ""
            let i = c["in"] as? [String: Any] ?? [:]
            let t = try XCTUnwrap(num(i["t"]), name)
            let at: Double? = i.keys.contains("at") ? num(i["at"]) : t + 600
            let src: TC.TimeIn.Feed = try feed(i["source"], name)
            let org: TC.TimeIn.Origin = try origin(i["origin"], name)
            let x = TC.TimeIn(owner: "T", at: at, scheduled: nil, source: src, asOf: num(i["asOf"]), origin: org)
            let want = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(TC.Time.isLive(x, t: t), want["live"] as? Bool, name)
        }
    }

    func test_view() throws {
        let list = try cases("view")
        XCTAssertGreaterThanOrEqual(list.count, 14)
        for c in list {
            let name = c["name"] as? String ?? ""
            let i = c["in"] as? [String: Any] ?? [:]
            let t = try XCTUnwrap(num(i["t"]), name)
            let isTrain = i["isTrain"] as? Bool ?? false
            let raw = i["inputs"] as? [[String: Any]] ?? []
            var inputs: [TC.TimeIn] = []
            for r in raw {
                let x: TC.TimeIn = try timeIn(r, name)
                inputs.append(x)
            }
            let got: TC.TimeView? = TC.Time.view(inputs, t: t, isTrain: isTrain)
            guard let want = c["want"] as? [String: Any] else {
                XCTAssertNil(got, name)
                continue
            }
            guard let g = got else {
                XCTFail("\(name): no view")
                continue
            }
            check(g, want, name)
        }
    }

    func test_delay() throws {
        let list = try cases("delay")
        XCTAssertGreaterThanOrEqual(list.count, 7)
        for c in list {
            let name = c["name"] as? String ?? ""
            let i = c["in"] as? [String: Any] ?? [:]
            let at = try XCTUnwrap(num(i["at"]), name)
            let s = try XCTUnwrap(num(i["scheduled"]), name)
            let want = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(TC.Time.delayMin(at: at, scheduled: s), int(want["delayMin"]), name)
        }
    }

    func test_label() throws {
        let list = try cases("label")
        XCTAssertGreaterThanOrEqual(list.count, 13)
        for c in list {
            let name = c["name"] as? String ?? ""
            let i = c["in"] as? [String: Any] ?? [:]
            let src = try XCTUnwrap(TC.TimeView.Source(rawValue: i["source"] as? String ?? ""), name)
            let want = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(TC.Time.label(src, int(i["delayMin"])), want["label"] as? String, name)
        }
    }

    func test_hhmm() throws {
        let list = try cases("hhmm")
        XCTAssertGreaterThanOrEqual(list.count, 5)
        for c in list {
            let name = c["name"] as? String ?? ""
            let i = c["in"] as? [String: Any] ?? [:]
            let t = try XCTUnwrap(num(i["t"]), name)
            let tz = try XCTUnwrap(int(i["tz"]), name)
            let want = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(TC.Num.hhmm(t, tz), want["s"] as? String, name)
        }
    }

    /// TCNum's rounding (SPEC 4.1): floor(x + 0.5), not away from zero; the countdown minutes never below 0.
    func test_num() {
        XCTAssertEqual(TC.Num.round(0.5), 1)
        XCTAssertEqual(TC.Num.round(-0.5), 0)
        XCTAssertEqual(TC.Num.round(-1.5), -1)
        XCTAssertEqual(TC.Num.round(2.49), 2)
        XCTAssertEqual(TC.Num.whole(-30.0 / 60), 0)
        XCTAssertEqual(TC.Num.whole(-31.0 / 60), -1)
        XCTAssertEqual(TC.Num.minutesRound(at: 1_797_000_090, now: 1_797_000_000), 2)
        XCTAssertEqual(TC.Num.minutesRound(at: 1_796_999_000, now: 1_797_000_000), 0)
        XCTAssertEqual(TC.Num.clamp(5, 0, 3), 3)
        XCTAssertEqual(TC.Num.clamp(-1.0, 0, 3), 0)
        XCTAssertTrue(TC.Num.bytesLess("stop:a", "stop:b"))
        XCTAssertTrue(TC.Num.bytesLess("Z", "a"), "bytewise: upper case before lower case")
        XCTAssertFalse(TC.Num.bytesLess("b", "b"))
        XCTAssertEqual(TC.Num.hhmm(1_797_031_200, 3600), "00:20", "a GTFS 24:20 on the base day")
    }

    /// A bad number never traps. From S1b the host feeds values made by division (metres at a speed of 0, an arrival of
    /// now + left / speed); `Int(Double.infinity)` would crash the app mid-ride. TCNum turns NaN into 0 and a value
    /// past either end of Int into Int.max / Int.min, as Kotlin's `toLong()` does in Num.kt, so both platforms agree.
    func test_nonFinite() {
        XCTAssertEqual(TC.Num.whole(.nan), 0)
        XCTAssertEqual(TC.Num.whole(.infinity), Int.max)
        XCTAssertEqual(TC.Num.whole(-.infinity), Int.min)
        XCTAssertEqual(TC.Num.whole(1e300), Int.max)
        XCTAssertEqual(TC.Num.whole(-1e300), Int.min)
        XCTAssertEqual(TC.Num.int(-2.0), -2)
        XCTAssertEqual(TC.Num.int(9.007_199_254_740_992e15), 9_007_199_254_740_992)
        XCTAssertEqual(TC.Num.hhmm(.nan, 3600), "00:00")
        XCTAssertEqual(TC.Num.hhmm(.infinity, 3600), "15:30", "Long.MAX_VALUE.mod(86400) on Android")
        XCTAssertEqual(TC.Num.hhmm(-.infinity, 3600), "08:29", "Long.MIN_VALUE.mod(86400) on Android")
        XCTAssertEqual(TC.Num.minutesRound(at: .infinity, now: 1_797_000_000), Int.max)
        XCTAssertEqual(TC.Num.minutesRound(at: .nan, now: 1_797_000_000), 0)
        XCTAssertEqual(TC.Time.delayMin(at: .nan, scheduled: 1_797_000_000), 0)
        let bad = TC.TimeIn(owner: "T", at: .infinity, scheduled: 1_797_000_600, source: .ovapi, asOf: 1_797_000_000)
        let v = TC.Time.view([bad], t: 1_797_000_060, isTrain: false)
        XCTAssertEqual(v?.at, Int.max)
        XCTAssertEqual(v?.ageS, 60)
        let noAge = TC.TimeIn(owner: "T", at: 1_797_000_660, scheduled: 1_797_000_600, source: .ovapi, asOf: .nan)
        XCTAssertNotNil(TC.Time.view([noAge], t: 1_797_000_060, isTrain: false))
    }

    // MARK: - reading the vectors

    private func cases(_ section: String) throws -> [[String: Any]] {
        try XCTUnwrap(v[section] as? [[String: Any]], "section " + section)
    }

    private func num(_ o: Any?) -> Double? {
        if o is NSNull { return nil }
        return (o as? NSNumber)?.doubleValue
    }

    private func int(_ o: Any?) -> Int? {
        num(o).map { Int($0) }
    }

    private func feed(_ o: Any?, _ name: String) throws -> TC.TimeIn.Feed {
        try XCTUnwrap(TC.TimeIn.Feed(rawValue: o as? String ?? ""), name + ": source")
    }

    private func origin(_ o: Any?, _ name: String) throws -> TC.TimeIn.Origin {
        try XCTUnwrap(TC.TimeIn.Origin(rawValue: o as? String ?? "fetched"), name + ": origin")
    }

    private func timeIn(_ r: [String: Any], _ name: String) throws -> TC.TimeIn {
        let kind = try XCTUnwrap(TC.TimeIn.Kind(rawValue: r["kind"] as? String ?? "arr"), name + ": kind")
        let src: TC.TimeIn.Feed = try feed(r["source"], name)
        let org: TC.TimeIn.Origin = try origin(r["origin"], name)
        return TC.TimeIn(owner: r["owner"] as? String ?? "", callIndex: int(r["callIndex"]), stopKey: r["stopKey"] as? String,
                         at: num(r["at"]), scheduled: num(r["scheduled"]), kind: kind, source: src, asOf: num(r["asOf"]),
                         origin: org)
    }

    /// Every key of `want` against the view; `null` means nil. A key this test doesn't know fails.
    private func check(_ g: TC.TimeView, _ want: [String: Any], _ name: String) {
        for (k, w) in want {
            let n = name + ": " + k
            switch k {
            case "at": XCTAssertEqual(g.at, int(w), n)
            case "scheduled": XCTAssertEqual(g.scheduled, int(w), n)
            case "source": XCTAssertEqual(g.source.rawValue, w as? String, n)
            case "feed": XCTAssertEqual(g.feed?.rawValue, w as? String, n)
            case "asOf": XCTAssertEqual(g.asOf, int(w), n)
            case "ageS": XCTAssertEqual(g.ageS, int(w), n)
            case "live": XCTAssertEqual(g.live, w as? Bool, n)
            case "stale": XCTAssertEqual(g.stale, w as? Bool, n)
            case "delayMin": XCTAssertEqual(g.delayMin, int(w), n)
            case "label": XCTAssertEqual(g.label, w as? String, n)
            default: XCTFail(n + ": a field this test doesn't know")
            }
        }
    }
}
