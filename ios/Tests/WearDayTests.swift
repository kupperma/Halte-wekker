import XCTest

/// (0.42.26) The What to wear sheet's day, leave time, hours and layer changes (`WearDay`), against
/// docs/wear-vectors.json (as Android's `WearDayTest`).
final class WearDayTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "wear-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/wear-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func num(_ x: Any?) -> Double? { (x as? NSNumber)?.doubleValue }
    private func int(_ x: Any?) -> Int { Int(num(x) ?? 0) }
    private func list(_ k: String) -> [[String: Any]] { (v[k] as? [[String: Any]]) ?? [] }
    private func ride(_ x: Any?, day: Int) -> WearDay.Ride? {
        guard let r = x as? [String: Any] else { return nil }
        return WearDay.Ride(day: day, leave: int(r["leave"]), arrive: int(r["arrive"]))
    }

    func test_grade_vectors() {
        let cases = list("grade")
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            XCTAssertEqual(WearDay.grade(feels: num(c["feels"]) ?? 0), int(c["expect"]), "\(c["feels"] ?? "?")")
        }
    }

    func test_title_vectors() {
        for c in list("title") {
            XCTAssertEqual(WearDay.title(day: int(c["day"]), leave: int(c["leave"])), c["title"] as? String)
            XCTAssertEqual(WearDay.tab(day: int(c["day"]), leave: int(c["leave"])), c["tab"] as? String)
        }
    }

    func test_hours_vectors() {
        for c in list("hours") {
            let back: Int? = num(c["back"]).map { Int($0) }
            let h = WearDay.hours(leave: int(c["leave"]), arrive: int(c["arrive"]), back: back)
            let name = c["name"] as? String ?? "?"
            XCTAssertEqual(h.first, int(c["first"]), name)
            XCTAssertEqual(h.last, int(c["last"]), name)
        }
    }

    func test_choices_vectors() {
        let cases = list("choices")
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let name = c["name"] as? String ?? "?"
            let got = WearDay.choices(now: int(c["now"]), today: ride(c["today"], day: 0), tomorrow: ride(c["tomorrow"], day: 1))
            let want = (c["expect"] as? [[String: Any]]) ?? []
            XCTAssertEqual(got.count, want.count, name)
            for (g, w) in zip(got, want) {
                XCTAssertEqual(g.day, int(w["day"]), name)
                XCTAssertEqual(g.leave, int(w["leave"]), name)
                XCTAssertEqual(g.known, w["known"] as? Bool, name)
                XCTAssertEqual(g.tab, w["tab"] as? String, name)
                XCTAssertEqual(g.title, w["title"] as? String, name)
                XCTAssertEqual(g.firstHour, int(w["first"]), name)
                XCTAssertEqual(g.lastHour, int(w["last"]), name)
            }
        }
    }

    func test_lead_vectors() {
        for c in list("lead") {
            let ch = WearDay.Choice(day: int(c["day"]), leave: int(c["leave"]), arrive: int(c["leave"]) + 60,
                                    known: c["known"] as? Bool ?? false, tab: "", title: "", firstHour: 0, lastHour: 0)
            XCTAssertEqual(WearDay.lead(ch, place: c["place"] as? String ?? ""), c["expect"] as? String)
        }
    }

    func test_changes_vectors() {
        let cases = list("changes")
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let name = c["name"] as? String ?? "?"
            let feels: [Double] = ((c["feels"] as? [Any]) ?? []).compactMap { num($0) }
            let got = WearDay.changes(feels: feels, start: int(c["start"]))
            let want: [WearDay.Change] = ((c["expect"] as? [[String: Any]]) ?? []).map { w in
                WearDay.Change(index: int(w["index"]), from: int(w["from"]), to: int(w["to"]), feels: num(w["feels"]) ?? 0,
                               was: num(w["was"]) ?? 0, wasIndex: int(w["wasIndex"]))
            }
            XCTAssertEqual(got, want, name)
        }
    }

    /// Never a drop and an add at the same feels: every change moves the feels 3° or more from the one before.
    func test_noFlipFlop() {
        let feels: [Double] = [-1, -1, 0, 1, 1.5, 2, 2, 2, 1.6, 1.6, 2, 1.6]
        XCTAssertTrue(WearDay.changes(feels: feels, start: 0).allSatisfy { abs($0.feels - $0.was) >= WearDay.hysteresis })
    }

    func test_clock() {
        XCTAssertEqual(WearDay.clock(432), "07:12")
        XCTAssertEqual(WearDay.clock(0), "00:00")
        XCTAssertEqual(WearDay.clock(1445), "00:05")
    }
}
