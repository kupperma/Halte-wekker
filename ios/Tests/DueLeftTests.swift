import XCTest

/// (0.54.24) Has the first bus really left (`DueLeft`), and OVapi's trip updates (`TripUpdates`), against
/// docs/due-left-vectors.json (the vectors Android checks too).
final class DueLeftTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "due-left-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/due-left-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func num(_ o: Any?) -> Double? { (o as? NSNumber)?.doubleValue }
    private func cases(_ k: String) throws -> [[String: Any]] { try XCTUnwrap(v[k] as? [[String: Any]]) }

    func test_constants() throws {
        let c: [String: Any] = try XCTUnwrap(v["constants"] as? [String: Any])
        XCTAssertEqual(num(c["passGrace"]), DueLeft.passGrace)
        XCTAssertEqual(num(c["grace"]), DueLeft.grace)
        XCTAssertEqual(num(c["nearMetres"]), DueLeft.nearMetres)
        XCTAssertEqual(num(c["maxLate"]), DueLeft.maxLate)
        XCTAssertEqual(num(c["askBefore"]), DueLeft.askBefore)
    }

    func test_vectors_verdict() throws {
        let list = try cases("verdict")
        XCTAssertGreaterThanOrEqual(list.count, 10)
        for c in list {
            let i: [String: Any] = c["in"] as? [String: Any] ?? [:]
            var input = DueLeft.Input(scheduled: num(i["scheduled"]) ?? 0, now: num(i["now"]) ?? 0)
            input.live = num(i["live"])
            input.metres = num(i["metres"])
            input.moving = i["moving"] as? Bool ?? false
            let name: String = c["name"] as? String ?? ""
            XCTAssertEqual(DueLeft.verdict(input).rawValue, c["want"] as? String, name)
            XCTAssertEqual(DueLeft.departure(input), num(c["departure"]), name)
        }
    }

    func test_vectors_asks() throws {
        for c in try cases("asks") {
            let i: [String: Any] = c["in"] as? [String: Any] ?? [:]
            let got: Bool = DueLeft.asks(isTrain: i["isTrain"] as? Bool ?? false, live: i["live"] as? Bool ?? false,
                                         cancelled: i["cancelled"] as? Bool ?? false, scheduled: num(i["scheduled"]) ?? 0, now: num(i["now"]) ?? 0)
            XCTAssertEqual(got, c["want"] as? Bool, c["name"] as? String ?? "")
        }
    }

    func test_vectors_words() throws {
        for c in try cases("words") {
            if let t = c["title"] as? [String: Any] {
                XCTAssertEqual(DueLeft.title(name: t["name"] as? String ?? ""), c["want"] as? String)
            }
            if let s = c["sub"] as? [String: Any] {
                XCTAssertEqual(DueLeft.sub(stop: s["stop"] as? String ?? "", arrive: s["arrive"] as? String ?? "",
                                           time: s["time"] as? String ?? "", next: s["next"] as? String), c["want"] as? String)
            }
        }
    }

    private func bytes(_ hex: String) -> Data {
        var d = Data()
        var i = hex.startIndex
        while i < hex.endIndex {
            let j = hex.index(i, offsetBy: 2)
            d.append(UInt8(hex[i..<j], radix: 16) ?? 0)
            i = j
        }
        return d
    }

    func test_vectors_feed() throws {
        let f: [String: Any] = try XCTUnwrap(v["feed"] as? [String: Any])
        let data: Data = bytes(try XCTUnwrap(f["hex"] as? String))
        let want = Set(try XCTUnwrap(f["want"] as? [String]))
        let feed = TripUpdates.parse(data, want: want)
        XCTAssertEqual(feed.timestamp, num(f["timestamp"]))
        XCTAssertEqual(feed.trips.count, (f["trips"] as? Int) ?? -1)
        for c in try XCTUnwrap(f["departures"] as? [[String: Any]]) {
            let got: Double? = TripUpdates.departure(feed.trips[c["trip"] as? String ?? ""], stopKey: c["stop"] as? String ?? "",
                                                     scheduled: num(c["scheduled"]) ?? 0)
            XCTAssertEqual(got, num(c["want"]), c["name"] as? String ?? "")
        }
        // nothing asked: nothing read; cut short or junk: what was whole, never a crash
        XCTAssertTrue(TripUpdates.parse(data, want: []).trips.isEmpty)
        _ = TripUpdates.parse(data.prefix(data.count / 2), want: want)
        _ = TripUpdates.parse(Data([0xff, 0xff, 0xff, 0x0a, 0x99]), want: want)
    }

    func test_vectors_stopKey_logLine() throws {
        for c in try cases("stopKey") {
            XCTAssertEqual(TripUpdates.stopKey(c["in"] as? String ?? ""), c["want"] as? String)
        }
        for c in try cases("logLine") {
            XCTAssertEqual(TripUpdates.logLine(line: c["line"] as? String ?? "", tripKey: c["trip"] as? String ?? "", delay: num(c["delay"])),
                           c["want"] as? String)
        }
    }
}
