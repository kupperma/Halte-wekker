import XCTest

/// (0.54.20) Later on the results chart against docs/results-paging-vectors.json (the vectors Android checks too): the
/// next page, Later's state and words, and a ride's road between its stops (`RideShape`, iOS only).
final class ResultsPagingTests: XCTestCase {
    private var v: [String: Any] = [:]
    private var off = 3600

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "results-paging-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/results-paging-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
        off = (v["offset"] as? NSNumber)?.intValue ?? 3600
    }

    private static func num(_ o: Any?) -> Double? { (o as? NSNumber)?.doubleValue }
    private func cases(_ k: String) throws -> [[String: Any]] { try XCTUnwrap(v[k] as? [[String: Any]], k) }
    private static func pts(_ o: Any?) -> [RideShape.P] {
        ((o as? [[NSNumber]]) ?? []).map { RideShape.P(lat: $0[0].doubleValue, lon: $0[1].doubleValue) }
    }
    private static func pt(_ o: Any?) -> RideShape.P {
        let a: [NSNumber] = (o as? [NSNumber]) ?? [0, 0]
        return RideShape.P(lat: a[0].doubleValue, lon: a[1].doubleValue)
    }

    func test_next_and_from() throws {
        for c in try cases("nextAt") { XCTAssertEqual(ResultsPaging.nextAt(Self.num(c["cursor"]) ?? 0), Self.num(c["want"])) }
        for c in try cases("askFrom") {
            XCTAssertEqual(ResultsPaging.askFrom(loadedUntil: Self.num(c["loadedUntil"]), cursor: Self.num(c["cursor"])), Self.num(c["want"]),
                           c["name"] as? String ?? "")
        }
    }

    func test_day_end() throws {
        for c in try cases("dayEnd") {
            XCTAssertEqual(ResultsPaging.dayEnd(Self.num(c["t"]) ?? 0, off: off), Self.num(c["want"]), c["name"] as? String ?? "")
        }
    }

    func test_outcome() throws {
        for c in try cases("outcome") {
            let w: [String: Any] = try XCTUnwrap(c["want"] as? [String: Any])
            let deps: [Double] = ((c["departs"] as? [NSNumber]) ?? []).map(\.doubleValue)
            let got = ResultsPaging.outcome(after: Self.num(c["after"]) ?? 0, departs: deps, failed: c["failed"] as? Bool ?? false, off: off)
            let want = ResultsPaging.Outcome(cursor: Self.num(w["cursor"]) ?? 0, keepBefore: Self.num(w["keepBefore"]) ?? 0,
                                             end: w["end"] as? Bool ?? false, failed: w["failed"] as? Bool ?? false)
            XCTAssertEqual(got, want, c["name"] as? String ?? "")
        }
    }

    func test_later_and_words() throws {
        for c in try cases("later") {
            let got = ResultsPaging.later(start: Self.num(c["start"]) ?? 0, hi: Self.num(c["hi"]) ?? 0, loading: c["loading"] as? Bool ?? false,
                                          end: c["end"] as? Bool ?? false, failed: c["failed"] as? Bool ?? false)
            XCTAssertEqual(got.rawValue, c["want"] as? String, c["name"] as? String ?? "")
        }
        for c in try cases("words") {
            let l = try XCTUnwrap(ResultsPaging.Later(rawValue: c["later"] as? String ?? ""))
            XCTAssertEqual(ResultsPaging.hint(l), c["hint"] as? String)
            XCTAssertEqual(ResultsPaging.laterOn(l), c["on"] as? Bool)
            XCTAssertEqual(ResultsPaging.tap(l).rawValue, c["tap"] as? String)
        }
    }

    func test_pull_and_pending() throws {
        for c in try cases("pulledPast") {
            XCTAssertEqual(ResultsPaging.pulledPast(offset: Self.num(c["offset"]) ?? 0, maxOffset: Self.num(c["maxOffset"]) ?? 0), c["want"] as? Bool)
        }
        for c in try cases("stepAfterLoad") {
            XCTAssertEqual(ResultsPaging.stepAfterLoad(start: Self.num(c["start"]) ?? 0, hi: Self.num(c["hi"]) ?? 0, pending: c["pending"] as? Bool ?? false),
                           c["want"] as? Bool)
        }
    }

    func test_ride_shape() throws {
        for c in try cases("slice") {
            let got: [RideShape.P] = RideShape.slice(Self.pts(c["path"]), from: Self.pt(c["from"]), to: Self.pt(c["to"]))
            XCTAssertEqual(got, Self.pts(c["want"]), c["name"] as? String ?? "")
        }
    }
}
