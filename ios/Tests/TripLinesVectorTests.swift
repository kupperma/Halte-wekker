import XCTest

/// (0.56.3, power wave P4, PLAN 3.1; DECISIONS D4, D21; Android `TripLinesTest`) The relay's bus times for the lines you
/// watch (`TripLines`) against docs/trip-lines-vectors.json (Android checks the same file): the line-set key, which kept
/// feed answers which ask, the age rule, the answer's shape and the fallback rule; (D29) whether a relay answer answers a
/// bus as the whole feed would, what a whole feed after it marks absent or unsure, the light read and the net log's line.
/// Made-up ids and times only.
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
        XCTAssertEqual(num(c["absentFor"]), TripLines.absentFor)
        XCTAssertEqual(num(c["unsureFor"]), TripLines.unsureFor)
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

    private func strs(_ x: Any?) -> [String]? { x as? [String] }

    /// line -> s since 1970 (`absent`, `unsure`).
    private func times(_ x: Any?) -> [String: Double] {
        var out: [String: Double] = [:]
        for (k, val) in obj(x) { if let n = num(val) { out[k] = n } }
        return out
    }

    private func wants(_ c: [String: Any]) -> [TripLines.Want] {
        items(c["asked"]).map { TripLines.Want(trip: str($0["trip"]) ?? "", line: str($0["line"])) }
    }

    private func byTrip(_ x: Any?) -> [String: String] {
        var out: [String: String] = [:]
        for (k, val) in obj(x) { out[k] = str(val) ?? "" }
        return out
    }

    func test_answers() {
        let cases = items(v["answers"])
        XCTAssertGreaterThan(cases.count, 10)
        for c in cases {
            let held: TripLines.Held? = (c["held"] as? [String: Any]).map { h in
                TripLines.Held(seen: Set(strs(h["seen"]) ?? []), trips: Set(strs(h["trips"]) ?? []))
            }
            XCTAssertEqual(TripLines.answers(held, want: wants(c), absent: times(c["absent"]), now: num(c["now"]) ?? 0),
                           flag(c["want"]), name(c))
        }
    }

    func test_absentUnsure() {
        let cases = items(v["absentUnsure"])
        XCTAssertGreaterThan(cases.count, 3)
        for c in cases {
            let sc = obj(c["scan"])
            let scan = TripLines.Scan(timestamp: nil, lines: Set(strs(sc["lines"]) ?? []), trips: byTrip(sc["trips"]))
            XCTAssertEqual(TripLines.absent(wants(c), scan: scan).sorted(), strs(c["absent"]) ?? ["?"], name(c))
            XCTAssertEqual(TripLines.unsure(wants(c), scan: scan).sorted(), strs(c["unsure"]) ?? ["?"], name(c))
        }
    }

    func test_route() {
        let cases = items(v["route"])
        XCTAssertGreaterThan(cases.count, 5)
        for c in cases {
            XCTAssertEqual(TripLines.route(str(c["route"]), unsure: times(c["unsure"]), now: num(c["now"]) ?? 0), str(c["want"]), name(c))
        }
    }

    func test_scan() {
        let cases = items(v["scan"])
        XCTAssertGreaterThan(cases.count, 2)
        for c in cases {
            let w = obj(c["want"])
            let lines: Set<String>? = strs(c["lines"]).map { Set($0) }
            let trips: Set<String>? = strs(c["trips"]).map { Set($0) }
            let got: TripLines.Scan = TripLines.scan(hex(str(c["hex"]) ?? ""), lines: lines, trips: trips)
            let want = TripLines.Scan(timestamp: num(w["timestamp"]), lines: Set(strs(w["lines"]) ?? []), trips: byTrip(w["trips"]))
            XCTAssertEqual(got, want, name(c))
        }
    }

    /// The net log's line for where the bus times came from: the same words on both platforms, counts and reasons only.
    func test_logLine() {
        let cases = items(v["logLine"])
        XCTAssertGreaterThan(cases.count, 7)
        var kinds = Set<String>()
        for c in cases {
            let status = Int(num(c["status"]) ?? -1)
            let why: TripLines.Why
            switch str(c["why"]) ?? "" {
            case "relay": why = .relay
            case "noKey": why = .noKey
            case "paused": why = .paused
            case "status": why = .status(status)
            case "notFeed": why = .notFeed
            case "old": why = .old
            case "notSeen": why = .notSeen
            case "unsure": why = .unsure
            default:
                XCTFail("a reason this app doesn't know: \(c)")
                continue
            }
            kinds.insert(str(c["why"]) ?? "")
            let line: String = TripLines.logLine(why, lines: Int(num(c["lines"]) ?? 0), ok: flag(c["ok"]))
            XCTAssertEqual(line, str(c["want"]), "\(c)")
            XCTAssertNil(line.range(of: #"\d{4}"#, options: .regularExpression), "no line, trip or stop numbers")
        }
        XCTAssertEqual(kinds.count, 8, "every reason has a row")
    }

    /// The relay route the app asks is the vectors' (path, its one parameter, the key as `lineSet` makes it).
    func test_url() {
        let c = obj(v["constants"])
        let key = "7001,7002"
        XCTAssertEqual(TripLines.url(relay: "https://relay.invalid", key: key)?.absoluteString,
                       "https://relay.invalid" + (str(c["path"]) ?? "") + "?" + (str(c["param"]) ?? "") + "=" + key)
    }
}
