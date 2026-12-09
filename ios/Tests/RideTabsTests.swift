import XCTest

/// (0.54.12) The ride screen's tab per leg (`RideTabs`, concept V2) against docs/ride-tabs-vectors.json (Android checks
/// the same): legs to tabs, each tab's state, which tab is selected, the panel's notices, the change and the end.
final class RideTabsTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "ride-tabs-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/ride-tabs-vectors.json")
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: try Data(contentsOf: url)) as? [String: Any])
    }

    private func list(_ k: String) -> [[String: Any]] { (v[k] as? [[String: Any]]) ?? [] }
    private func str(_ o: Any?) -> String? { o as? String }
    private func dbl(_ o: Any?) -> Double? { (o as? NSNumber)?.doubleValue }
    private func int(_ o: Any?) -> Int? { (o as? NSNumber)?.intValue }
    private func bool(_ o: Any?) -> Bool { (o as? NSNumber)?.boolValue ?? false }

    private let clock: (Double) -> String = { t in
        let m = Int((t / 60).rounded(.down))
        return String(format: "%02d:%02d", (m / 60) % 24, m % 60)
    }

    private func leg(_ o: Any?) -> RideTabs.LegIn {
        let d: [String: Any] = (o as? [String: Any]) ?? [:]
        var l = RideTabs.LegIn(train: bool(d["train"]), line: str(d["line"]) ?? "", name: str(d["name"]) ?? "",
                               from: str(d["from"]) ?? "", to: str(d["to"]) ?? "")
        l.dep = dbl(d["dep"]); l.schedDep = dbl(d["schedDep"]); l.arr = dbl(d["arr"]); l.schedArr = dbl(d["schedArr"])
        l.live = bool(d["live"]); l.tracked = bool(d["tracked"]); l.cancelled = bool(d["cancelled"])
        l.depPlatform = str(d["depPlatform"]); l.arrPlatform = str(d["arrPlatform"])
        l.walkBefore = int(d["walkBefore"]) ?? 0
        let ns: [[String: Any]] = (d["notices"] as? [[String: Any]]) ?? []
        l.notices = ns.map { RideTabs.Notice(kind: str($0["kind"]) ?? "", text: str($0["text"]) ?? "", warn: bool($0["warn"])) }
        l.sizeText = str(d["sizeText"]); l.sizeWarn = bool(d["sizeWarn"]); l.stand = str(d["stand"])
        l.alternative = str(d["alternative"]); l.tightAfter = bool(d["tightAfter"])
        return l
    }

    func test_selected() {
        XCTAssertFalse(list("selected").isEmpty)
        for c in list("selected") {
            let got = RideTabs.selected(current: int(c["current"]) ?? 0, count: int(c["count"]) ?? 0, picked: int(c["picked"]), pickedOn: int(c["pickedOn"]))
            XCTAssertEqual(got, int(c["want"]), str(c["name"]) ?? "")
        }
    }

    func test_late() {
        for c in list("late") {
            XCTAssertEqual(RideTabs.late(leg(c["leg"]), current: bool(c["current"])), int(c["want"]), str(c["name"]) ?? "")
        }
    }

    /// (0.54.26) The leg you're on is live by its own position or by its live times (9 December: the IC "now · timetable").
    func test_onBoard() {
        XCTAssertFalse(list("onBoard").isEmpty)
        for c in list("onBoard") {
            let w = c["want"] as? [String: Any] ?? [:]
            let g = RideTabs.onBoard(tracked: bool(c["tracked"]), liveTimes: bool(c["liveTimes"]))
            XCTAssertEqual(g.tracked, bool(w["tracked"]), str(c["name"]) ?? "")
            XCTAssertEqual(g.live, bool(w["live"]), str(c["name"]) ?? "")
        }
    }

    func test_tabs() {
        XCTAssertFalse(list("tabs").isEmpty)
        for c in list("tabs") {
            let name: String = str(c["name"]) ?? ""
            let legs: [RideTabs.LegIn] = ((c["legs"] as? [Any]) ?? []).map { leg($0) }
            let got = RideTabs.tabs(legs, current: int(c["current"]) ?? 0, selected: int(c["selected"]) ?? 0, clock: clock)
            let want: [[String: Any]] = (c["want"] as? [[String: Any]]) ?? []
            XCTAssertEqual(got.count, want.count, name)
            for (g, w) in zip(got, want) {
                XCTAssertEqual(g.chip, str(w["chip"]), name)
                XCTAssertEqual(g.at, str(w["at"]), name)
                XCTAssertEqual(g.state, str(w["state"]), name)
                XCTAssertEqual(g.tone.rawValue, str(w["tone"]), name)
                XCTAssertEqual(g.struck, bool(w["struck"]), name)
                XCTAssertEqual(g.selected, bool(w["selected"]), name)
                XCTAssertEqual(g.aria, str(w["aria"]), name)
            }
        }
    }

    func test_subAndTitle() {
        for c in list("sub") {
            let got = RideTabs.sub(leg(c["leg"]), index: int(c["index"]) ?? 0, current: int(c["current"]) ?? 0, now: dbl(c["now"]) ?? 0, gps: int(c["gps"]))
            XCTAssertEqual(got, str(c["want"]))
        }
        for c in list("title") { XCTAssertEqual(RideTabs.title(leg(c["leg"])), str(c["want"])) }
    }

    func test_banners() {
        XCTAssertFalse(list("banners").isEmpty)
        for c in list("banners") {
            let name: String = str(c["name"]) ?? ""
            let got = RideTabs.banners(leg(c["leg"]), current: bool(c["current"]), clock: clock)
            let want: [[String: Any]] = (c["want"] as? [[String: Any]]) ?? []
            XCTAssertEqual(got.count, want.count, name)
            for (g, w) in zip(got, want) {
                XCTAssertEqual(g.kind, str(w["kind"]), name)
                XCTAssertEqual(g.title, str(w["title"]), name)
                XCTAssertEqual(g.detail, str(w["detail"]), name)
                XCTAssertEqual(g.warn, bool(w["warn"]), name)
            }
        }
    }

    func test_change() {
        for c in list("change") {
            let name: String = str(c["name"]) ?? ""
            let got = RideTabs.change(leg(c["a"]), leg(c["b"]))
            guard let w = c["want"] as? [String: Any] else { XCTAssertNil(got, name); continue }
            XCTAssertEqual(got?.minutes, int(w["minutes"]), name)
            XCTAssertEqual(got?.text, str(w["text"]), name)
            XCTAssertEqual(got?.warn, bool(w["warn"]), name)
        }
        for c in list("platforms") { XCTAssertEqual(RideTabs.platforms(str(c["a"]), str(c["b"])), str(c["want"])) }
    }

    func test_endAndGreen() {
        for c in list("end") {
            XCTAssertEqual(RideTabs.end(walk: int(c["walk"]) ?? 0, place: str(c["place"]) ?? "", at: dbl(c["at"]), clock: clock), str(c["want"]))
        }
        for c in list("nextTag") {
            let t = RideTabs.nextTag(minutes: int(c["minutes"]) ?? 0, live: bool(c["live"]))
            XCTAssertEqual(t.text, str(c["want"]))
            XCTAssertEqual(t.green, bool(c["green"]))
        }
        for c in list("greenMinutes") {
            XCTAssertEqual(RideTabs.greenMinutes(int(c["minutes"]), live: bool(c["live"])), bool(c["want"]))
        }
    }

    func test_demoStates() {
        XCTAssertEqual(list("demo").count, RideTabs.Demo.allCases.count)
        for c in list("demo") {
            let s = RideTabs.Demo(rawValue: str(c["state"]) ?? "") ?? .normal
            let w: [String: Any] = (c["want"] as? [String: Any]) ?? [:]
            let legs = RideTabs.demoLegs(first: leg(c["first"]), state: s, now: dbl(c["now"]) ?? 0, clock: clock)
            XCTAssertEqual(legs.count, int(w["count"]), s.rawValue)
            XCTAssertEqual(RideTabs.state(legs[1], index: 1, current: 0).text, str(w["icState"]), s.rawValue)
            let b = RideTabs.banners(legs[1], current: false, clock: clock)
            XCTAssertEqual(b.map(\.kind), (w["banners"] as? [String]) ?? [], s.rawValue)
            if let d = str(w["detail"]) { XCTAssertEqual(b.first?.detail, d, s.rawValue) }
            XCTAssertEqual(RideTabs.change(legs[1], legs[2])?.warn, bool(w["changeWarn"]), s.rawValue)
        }
    }
}

extension RideTabsTests {
    func test_stand() {
        let cases: [[String: Any]] = list("stand")
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let raw: [[String: Any]] = (c["letters"] as? [[String: Any]]) ?? []
            let ls: [(letter: String, x: Double)] = raw.map { (letter: str($0["letter"]) ?? "", x: dbl($0["x"]) ?? 0) }
            let got = RideTabs.stand(start: dbl(c["start"]) ?? 0, end: dbl(c["end"]) ?? 0, letters: ls)
            XCTAssertEqual(got, str(c["want"]))
        }
    }
}
