import XCTest

/// (0.43.2) What to wear, design D1 "Answer first" (`WearTrip`): the steps and their outdoor parts, the items and the
/// sentence, the layer change, the reason, the hours and the words, against docs/wear-trip-vectors.json (as Android's
/// `WearTripTest`).
final class WearTripTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "wear-trip-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/wear-trip-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func num(_ x: Any?) -> Double? { x is NSNull ? nil : (x as? NSNumber)?.doubleValue }
    private func int(_ x: Any?) -> Int { Int(num(x) ?? 0) }
    private func intOrNil(_ x: Any?) -> Int? { num(x).map { Int($0) } }
    private func str(_ x: Any?) -> String? { x as? String }
    private func bool(_ x: Any?) -> Bool { (x as? Bool) ?? false }
    private func list(_ k: String) -> [[String: Any]] { (v[k] as? [[String: Any]]) ?? [] }

    private func wx(_ x: Any?) -> WearTrip.Wx? {
        guard let o = x as? [String: Any] else { return nil }
        var w = WearTrip.Wx(temp: num(o["temp"]) ?? 0, feels: num(o["feels"]) ?? 0)
        w.wet = bool(o["wet"]); w.rain = num(o["rain"]) ?? 0; w.wind = num(o["wind"]) ?? 0
        w.code = o["code"] == nil ? 3 : int(o["code"]); w.uv = num(o["uv"]) ?? 0
        w.day = o["day"] == nil ? true : bool(o["day"]); w.rainUntil = intOrNil(o["rainUntil"])
        return w
    }
    private func legs(_ x: Any?) -> [WearTrip.Leg] {
        ((x as? [[String: Any]]) ?? []).map {
            WearTrip.Leg(line: str($0["line"]) ?? "", train: bool($0["train"]), from: str($0["from"]) ?? "", to: str($0["to"]) ?? "",
                         dep: int($0["dep"]), arr: int($0["arr"]), walkBefore: int($0["walkBefore"]))
        }
    }
    private func items(_ x: Any?) -> [WearTrip.Item] { ((x as? [String]) ?? []).compactMap { WearTrip.Item(rawValue: $0) } }
    private func hours(_ x: Any?) -> [WearTrip.Hour] {
        ((x as? [[Any]]) ?? []).map { WearTrip.Hour(minute: int($0[0]), feels: num($0[1]) ?? 0) }
    }
    private func trip(_ name: String?) -> [WearTrip.Step] {
        guard let c = list("steps").first(where: { (str($0["name"]) ?? "").hasPrefix(name ?? "") }) else { return [] }
        return WearTrip.steps(start: int(c["start"]), end: int(c["end"]), legs: legs(c["legs"]), dest: str(c["dest"]) ?? "")
    }
    private func wxs(_ x: Any?) -> [WearTrip.Wx?] { ((x as? [Any]) ?? []).map { wx($0) } }

    func test_deg_and_tone() {
        for c in list("deg") { XCTAssertEqual(WearTrip.deg(num(c["v"]) ?? 0), str(c["expect"])) }
        for c in list("tone") { XCTAssertEqual(wx(c["wx"]).map { WearTrip.tone($0).rawValue }, str(c["expect"])) }
    }

    func test_steps_vectors() {
        for c in list("steps") {
            let name = str(c["name"]) ?? "?"
            let got = WearTrip.steps(start: int(c["start"]), end: int(c["end"]), legs: legs(c["legs"]), dest: str(c["dest"]) ?? "")
            let exp = (c["expect"] as? [[String: Any]]) ?? []
            XCTAssertEqual(got.count, exp.count, name)
            for (e, g) in zip(exp, got) {
                XCTAssertEqual(g.kind.rawValue, str(e["kind"]), name); XCTAssertEqual(g.at, int(e["at"]), name)
                XCTAssertEqual(g.minutes, int(e["minutes"]), name); XCTAssertEqual(g.title, str(e["title"]), name)
                XCTAssertEqual(g.detail, str(e["detail"]), name); XCTAssertEqual(g.place, int(e["place"]), name)
                XCTAssertEqual(g.outdoor, bool(e["outdoor"]), name)
                if let l = str(e["line"]) { XCTAssertEqual(g.line, l, name); XCTAssertEqual(g.train, bool(e["train"]), name) }
                if let t = str(e["target"]) { XCTAssertEqual(g.target, t, name) }
            }
        }
    }

    func test_detail_vectors() {
        for c in list("detail") {
            let s = trip(str(c["trip"]))[int(c["step"])]
            XCTAssertEqual(WearTrip.detail(s, wx(c["wx"])), str(c["expect"]), str(c["name"]) ?? "?")
        }
    }

    func test_outfit_vectors() {
        for c in list("outfit") {
            let name = str(c["name"]) ?? "?"
            let steps: [WearTrip.Step] = str(c["trip"]).map { trip($0) } ?? []
            let ws = wxs(c["wx"])
            let outdoor: [WearTrip.Wx] = steps.indices.filter { steps[$0].outdoor }.compactMap { $0 < ws.count ? ws[$0] : nil }
            guard let start = wx(c["start"]) else { XCTFail(name); continue }
            let o = WearTrip.outfit(outdoor: outdoor, start: start, hours: hours(c["hours"]), backWet: bool(c["backWet"]))
            XCTAssertEqual(o.items, items(c["items"]), name)
            XCTAssertEqual(WearTrip.sentence(o.items), str(c["sentence"]), name)
            if let e = c["change"] as? [String: Any] {
                guard let g = o.change else { XCTFail("no change: \(name)"); continue }
                XCTAssertEqual(g.at, int(e["at"]), name); XCTAssertEqual(g.warmer, bool(e["warmer"]), name)
                XCTAssertEqual(g.items, items(e["items"]), name); XCTAssertEqual(g.bound, int(e["bound"]), name)
                XCTAssertEqual(WearTrip.changeTitle(g), str(e["title"]), name)
                XCTAssertEqual(WearTrip.changeDetail(g), str(e["detail"]), name)
            } else {
                XCTAssertNil(o.change, name)
            }
        }
        for c in list("list") { XCTAssertEqual(WearTrip.list(items(c["items"])), str(c["expect"])) }
    }

    func test_reason_vectors() {
        for c in list("reason") {
            let name = str(c["name"]) ?? "?"
            let r = WearTrip.reason(trip(str(c["trip"])), wxs(c["wx"]))
            guard let e = c["expect"] as? [String: Any] else { XCTAssertNil(r, name); continue }
            XCTAssertEqual(r?.text, str(e["text"]), name); XCTAssertEqual(r?.icon, str(e["icon"]), name)
            XCTAssertEqual(r?.tone.rawValue, str(e["tone"]), name)
        }
        for c in list("wetUntil") {
            let h: [(minute: Int, wet: Bool)] = ((c["hours"] as? [[Any]]) ?? []).map { (minute: int($0[0]), wet: bool($0[1])) }
            XCTAssertEqual(WearTrip.wetUntil(hours: h, at: int(c["at"])), intOrNil(c["expect"]))
        }
    }

    func test_hours_vectors() {
        for c in list("span") {
            let e = (c["expect"] as? [Any]) ?? []
            let s = WearTrip.span(leave: int(c["leave"]), home: intOrNil(c["home"]))
            XCTAssertEqual(s.start, int(e.first)); XCTAssertEqual(s.end, int(e.last))
        }
        for c in list("labels") {
            let e: [WearTrip.Label] = ((c["expect"] as? [[Any]]) ?? []).map { WearTrip.Label(minute: int($0[0]), text: str($0[1]) ?? "") }
            XCTAssertEqual(WearTrip.labels(start: int(c["start"]), end: int(c["end"])), e)
        }
    }

    func test_words_vectors() {
        for c in list("sky") { XCTAssertEqual(wx(c["wx"]).map { WearTrip.sky($0, wetLater: bool(c["wetLater"])) }, str(c["expect"])) }
        for c in list("lead") {
            XCTAssertEqual(WearTrip.lead(day: int(c["day"]), leave: int(c["leave"]), back: bool(c["back"]), place: str(c["place"]) ?? "",
                                         usual: bool(c["usual"])), str(c["expect"]))
        }
        for c in list("soon") { XCTAssertEqual(WearTrip.soon(day: int(c["day"]), leave: int(c["leave"]), now: int(c["now"])), str(c["expect"])) }
        for c in list("pick") {
            let e = (c["expect"] as? [Any]) ?? []
            let p = WearTrip.pick(now: int(c["now"]), out: intOrNil(c["out"]), back: intOrNil(c["back"]))
            XCTAssertEqual(p.day, int(e.first), str(c["name"]) ?? "?"); XCTAssertEqual(p.back, bool(e.last), str(c["name"]) ?? "?")
        }
        for c in list("back") {
            guard let w = wx(c["wx"]) else { continue }
            XCTAssertEqual(WearTrip.backLine(w, items: items(c["items"]), outFeels: num(c["outFeels"]) ?? 0, outWet: bool(c["outWet"])),
                           str(c["expect"]), str(c["name"]) ?? "?")
        }
        for c in list("next") {
            guard let w = wx(c["wx"]) else { continue }
            XCTAssertEqual(WearTrip.nextLine(w, items: items(c["items"]), before: items(c["before"])), str(c["expect"]))
        }
        for c in list("entry") { XCTAssertEqual(wx(c["wx"]).map { WearTrip.entryLine($0, wetLater: bool(c["wetLater"])) }, str(c["expect"])) }
    }
}
