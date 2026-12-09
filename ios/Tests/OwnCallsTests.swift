import XCTest

/// (0.54.28) The bus or train you're on by its own calls (`OwnCalls`) against docs/own-calls-vectors.json (Android
/// checks the same): field, 9 December 2026, the Intercity to Zwolle while the plan was via Eindhoven, and at 17:40 a
/// trip rebuilt with a leg "done" that hadn't left yet and no leg to Veghel.
final class OwnCallsTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "own-calls-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/own-calls-vectors.json")
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: try Data(contentsOf: url)) as? [String: Any])
    }

    private func list(_ k: String) -> [[String: Any]] { (v[k] as? [[String: Any]]) ?? [] }
    private func str(_ o: Any?) -> String? { o as? String }
    private func dbl(_ o: Any?) -> Double? { (o as? NSNumber)?.doubleValue }
    private func int(_ o: Any?) -> Int? { (o as? NSNumber)?.intValue }
    private func bool(_ o: Any?) -> Bool { (o as? NSNumber)?.boolValue ?? false }
    private func point(_ o: Any?) -> GeoPoint? {
        guard let d = o as? [String: Any], let a = dbl(d["lat"]), let b = dbl(d["lon"]) else { return nil }
        return GeoPoint(lat: a, lon: b)
    }
    private func name(_ o: Any?) -> String { str((o as? [String: Any])?["name"]) ?? "" }
    private var calls: [TrainRules.StayCall] {
        list("calls").map { c in
            TrainRules.StayCall(name: str(c["name"]) ?? "", p: point(c)!, arrival: dbl(c["at"]).map { Date(timeIntervalSince1970: $0) })
        }
    }

    func test_at() {
        let cs = calls
        for c in list("at") {
            XCTAssertEqual(OwnCalls.at(point(c["stop"])!, name: name(c["stop"]), in: cs, from: int(c["from"]) ?? 0), int(c["want"]), str(c["why"]) ?? "")
        }
    }

    func test_doesntStop() {
        let cs = calls
        for c in list("doesntStop") {
            let some: [TrainRules.StayCall] = int(c["calls"]).map { Array(cs.prefix($0)) } ?? cs
            XCTAssertEqual(OwnCalls.doesntStop(point(c["stop"])!, name: name(c["stop"]), in: some), bool(c["want"]), str(c["why"]) ?? "")
        }
    }

    func test_words() {
        for c in list("words") { XCTAssertEqual(OwnCalls.words(isTrain: bool(c["train"]), stop: str(c["stop"])!), str(c["want"])) }
        for c in list("lockHeadline") {
            XCTAssertEqual(OwnCalls.lockHeadline(vehicle: str(c["vehicle"])!, headsign: str(c["headsign"]) ?? "", stop: str(c["stop"])!), str(c["want"]))
        }
        for c in list("footer") { XCTAssertEqual(OwnCalls.footer(isTrain: bool(c["train"]), stop: str(c["stop"])!), str(c["want"])) }
        for c in list("offerText") {
            XCTAssertEqual(OwnCalls.offerText(stop: str(c["stop"])!, at: str(c["at"])!, then: str(c["then"]), dest: str(c["dest"])!,
                                              destAt: str(c["destAt"])!), str(c["want"]))
        }
        for c in list("rideWords") {
            XCTAssertEqual(OwnCalls.rideWords(line: str(c["line"])!, isTrain: bool(c["train"]), at: str(c["at"])!), str(c["want"]))
        }
        for c in list("log") {
            XCTAssertEqual(OwnCalls.log(vehicle: str(c["vehicle"])!, stop: str(c["stop"])!, next: str(c["next"]), last: str(c["last"])), str(c["want"]))
        }
    }

    func test_next() {
        let cs = calls
        for c in list("next") {
            XCTAssertEqual(OwnCalls.next(cs, now: Date(timeIntervalSince1970: dbl(c["now"])!)), int(c["want"]), str(c["why"]) ?? "")
        }
    }

    func test_picks() {
        let cs = calls
        let home: GeoPoint = point(v["home"])!
        for c in list("picks") {
            let got = OwnCalls.picks(calls: cs, stop: int(c["stop"])!, offPlan: bool(c["offPlan"]), dest: home,
                                     now: Date(timeIntervalSince1970: dbl(c["now"])!))
            XCTAssertEqual(got, (c["want"] as? [NSNumber])?.map(\.intValue), str(c["why"]) ?? "")
        }
    }

    func test_best() {
        let b = (v["best"] as? [String: Any]) ?? [:]
        let options: [BetterStop.Option] = ((b["options"] as? [[String: Any]]) ?? []).map {
            BetterStop.Option(stop: int($0["stop"])!, arrival: Date(timeIntervalSince1970: dbl($0["arrival"])!), changes: int($0["changes"])!)
        }
        XCTAssertEqual(BetterStop.best(current: .distantFuture, currentChanges: Int.max, options: options)?.stop, int(b["want"]))
    }

    func test_hub() {
        for c in list("hub") {
            let cs: [String] = (c["calls"] as? [String]) ?? []
            XCTAssertEqual(OwnCalls.hub(current: str(c["current"])!, listed: str(c["listed"]), hubs: ["hertogenbosch", "eindhoven"], calls: cs),
                           str(c["want"]), str(c["why"]) ?? "")
        }
    }

    func test_legDone_andTabState() {
        for c in list("legDone") {
            XCTAssertEqual(OwnCalls.legDone(index: int(c["index"])!, current: int(c["current"])!, departure: dbl(c["dep"]), now: dbl(c["now"])),
                           bool(c["want"]), str(c["why"]) ?? "")
        }
        for c in list("tabState") {
            var l = RideTabs.LegIn(train: false, line: "141", name: "Bus 141", from: "Tilburg, Wagnerplein", to: "Tilburg, Centraal Station")
            l.dep = dbl(c["dep"])
            let s = RideTabs.state(l, index: int(c["index"])!, current: int(c["current"])!, now: dbl(c["now"]))
            XCTAssertEqual(s.text, str(c["want"]), str(c["why"]) ?? "")
            XCTAssertEqual(s.tone.rawValue, str(c["tone"]))
        }
    }

    func test_reaches() {
        for c in list("reaches") {
            XCTAssertEqual(OwnCalls.reaches(last: point(c["last"]), dest: point(c["dest"])), bool(c["want"]), str(c["why"]) ?? "")
        }
    }
}
