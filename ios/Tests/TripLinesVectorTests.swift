import XCTest

/// (0.56.3, power wave P4, PLAN 3.1; DECISIONS D4, D21; Android `TripLinesTest`) The relay's bus times for the lines you
/// watch (`TripLines`) against docs/trip-lines-vectors.json (Android checks the same file): the line-set key, which kept
/// feed answers which ask, the age rule, the answer's shape and the fallback rule. Made-up ids and times only.
final class TripLinesVectorTests: XCTestCase {
    private var v: [String: Any] = [:]

    private func load(_ name: String) throws -> [String: Any] {
        let url = Bundle(for: Self.self).url(forResource: name, withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/\(name).json")
        let d = try Data(contentsOf: url)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    override func setUpWithError() throws {
        v = try load("trip-lines-vectors")
    }

    private func num(_ x: Any?) -> Double? { (x as? NSNumber)?.doubleValue }
    private func str(_ x: Any?) -> String? { x as? String }
    private func flag(_ x: Any?) -> Bool { (x as? NSNumber)?.boolValue ?? false }
    private func obj(_ x: Any?) -> [String: Any] { (x as? [String: Any]) ?? [:] }
    private func items(_ x: Any?) -> [[String: Any]] { (x as? [[String: Any]]) ?? [] }
    private func name(_ c: [String: Any]) -> String { (c["name"] as? String) ?? "\(c)" }

    private func hex(_ s: String) -> Data {
        var out = Data()
        var i = s.startIndex
        while i < s.endIndex, let j = s.index(i, offsetBy: 2, limitedBy: s.endIndex), let b = UInt8(s[i..<j], radix: 16) {
            out.append(b)
            i = j
        }
        return out
    }

    func test_constants() {
        let c = obj(v["constants"])
        XCTAssertEqual(str(c["path"]), TripLines.path)
        XCTAssertEqual(str(c["param"]), TripLines.param)
        XCTAssertEqual(num(c["maxLines"]), Double(TripLines.maxLines))
        XCTAssertEqual(num(c["wantFor"]), TripLines.wantFor)
        XCTAssertEqual(num(c["maxAge"]), TripLines.maxAge)
        XCTAssertEqual(num(c["ahead"]), TripLines.ahead)
        XCTAssertEqual(num(c["pauseGone"]), TripLines.pauseGone)
        XCTAssertEqual(num(c["pauseFail"]), TripLines.pauseFail)
        XCTAssertEqual(num(c["relayWait"]), TripLines.relayWait)
    }

    func test_line() {
        let cases = items(v["line"])
        XCTAssertGreaterThan(cases.count, 5)
        for c in cases { XCTAssertEqual(TripLines.line(str(c["routeId"])), str(c["want"]), "\(c)") }
    }

    func test_lineSet() {
        let cases = items(v["lineSet"])
        XCTAssertGreaterThan(cases.count, 5)
        for c in cases {
            let asks: [TripLines.Ask] = items(c["asks"]).map { a in
                TripLines.Ask(trip: str(a["trip"]) ?? "", route: str(a["route"]), at: num(a["at"]) ?? 0)
            }
            XCTAssertEqual(TripLines.lineSet(asks, now: num(c["now"]) ?? 0), str(c["want"]), name(c))
        }
    }

    func test_covers() {
        let cases = items(v["covers"])
        XCTAssertGreaterThan(cases.count, 3)
        for c in cases {
            XCTAssertEqual(TripLines.covers(keptLines: str(c["keptLines"]), need: str(c["need"])), flag(c["want"]), "\(c)")
        }
    }

    func test_fresh() {
        let cases = items(v["fresh"])
        XCTAssertGreaterThan(cases.count, 5)
        for c in cases {
            XCTAssertEqual(TripLines.fresh(feedTs: num(c["feedTs"]), servedAt: num(c["servedAt"]) ?? 0, newestSeen: num(c["newestSeen"])),
                           flag(c["want"]), name(c))
        }
    }

    func test_wellFormed() {
        let cases = items(v["wellFormed"])
        XCTAssertGreaterThan(cases.count, 5)
        for c in cases { XCTAssertEqual(TripLines.wellFormed(hex(str(c["hex"]) ?? "")), flag(c["want"]), name(c)) }
    }

    /// The well-formed answers read as feeds with their header time (what `fresh` is given), by the whole feed's parse and
    /// by `headerTime` alike.
    func test_wellFormedAnswersParse() {
        for c in items(v["wellFormed"]) where flag(c["want"]) {
            let d = hex(str(c["hex"]) ?? "")
            XCTAssertEqual(TripUpdates.parse(d, want: ["900001"]).timestamp, 1_893_492_000, name(c))
            XCTAssertEqual(TripLines.headerTime(d), 1_893_492_000, name(c))
        }
    }

    func test_after() {
        let cases = items(v["after"])
        XCTAssertGreaterThan(cases.count, 5)
        for c in cases {
            let w = obj(c["want"])
            let a = TripLines.after(status: Int(num(c["status"]) ?? 0), wellFormed: flag(c["wellFormed"]), fresh: flag(c["fresh"]))
            XCTAssertEqual(a, TripLines.After(use: flag(w["use"]), pause: num(w["pause"]) ?? -1), "\(c)")
        }
    }

    func test_useRelay() {
        let cases = items(v["useRelay"])
        XCTAssertGreaterThan(cases.count, 3)
        for c in cases {
            XCTAssertEqual(TripLines.useRelay(key: str(c["key"]), pausedUntil: num(c["pausedUntil"]), now: num(c["now"]) ?? 0),
                           flag(c["want"]), "\(c)")
        }
    }

    /// The relay route the app asks is the vectors' (path, its one parameter, the key as `lineSet` makes it).
    func test_url() {
        let c = obj(v["constants"])
        let key = "7001,7002"
        XCTAssertEqual(TripLines.url(relay: "https://relay.invalid", key: key)?.absoluteString,
                       "https://relay.invalid" + (str(c["path"]) ?? "") + "?" + (str(c["param"]) ?? "") + "=" + key)
    }
}
