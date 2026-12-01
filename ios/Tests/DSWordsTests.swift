import XCTest

/// (0.44.0) The DS components' VoiceOver words against docs/ds-label-vectors.json (Android DSWordsTest checks the same).
final class DSWordsTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "ds-label-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/ds-label-vectors.json")
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private func cases(_ k: String) throws -> [[String: Any]] { try XCTUnwrap(v[k] as? [[String: Any]], k) }
    private func s(_ o: Any?) -> String? { o as? String }
    private func mode(_ o: Any?) throws -> DSWords.Mode { try XCTUnwrap(DSWords.Mode(rawValue: o as? String ?? ""), "\(String(describing: o))") }

    func test_chip_and_lineWord() throws {
        for c in try cases("chip") {
            XCTAssertEqual(DSWords.chip(line: s(c["line"]) ?? "", mode: try mode(c["mode"]), state: s(c["state"]) ?? "live"), s(c["want"]))
        }
        for c in try cases("lineWord") {
            XCTAssertEqual(DSWords.lineWord(line: s(c["line"]) ?? "", mode: try mode(c["mode"])), s(c["want"]))
        }
    }

    func test_list_trip_stop() throws {
        for c in try cases("list") { XCTAssertEqual(DSWords.list(c["items"] as? [String] ?? []), s(c["want"])) }
        for c in try cases("trip") {
            let legs: [DSWords.Leg] = try (c["legs"] as? [[String]] ?? []).map { l in
                l[1] == "walk" ? DSWords.Leg.walking : DSWords.Leg.ride(l[0], try mode(l[1]))
            }
            XCTAssertEqual(DSWords.trip(leave: s(c["leave"]) ?? "", arrive: s(c["arrive"]) ?? "", legs: legs, change: s(c["change"]),
                                        changeMinutes: (c["changeMinutes"] as? NSNumber)?.intValue, tag: s(c["tag"])), s(c["want"]))
        }
        for c in try cases("stop") {
            XCTAssertEqual(DSWords.stop(name: s(c["name"]) ?? "", walk: s(c["walk"]), lines: c["lines"] as? [String] ?? [], leave: s(c["leave"]), tag: s(c["tag"])), s(c["want"]))
        }
    }

    func test_dock_banner_error_hold_segment_toast() throws {
        for c in try cases("dock") { XCTAssertEqual(DSWords.dock(title: s(c["title"]) ?? "", status: s(c["status"]) ?? ""), s(c["want"])) }
        for c in try cases("banner") { XCTAssertEqual(DSWords.banner(kind: s(c["kind"]) ?? "", text: s(c["text"]) ?? ""), s(c["want"])) }
        for c in try cases("error") { XCTAssertEqual(DSWords.error(text: s(c["text"]) ?? "", age: s(c["age"])), s(c["want"])) }
        for c in try cases("hold") { XCTAssertEqual(DSWords.hold(title: s(c["title"]) ?? ""), s(c["want"])) }
        for c in try cases("segment") {
            XCTAssertEqual(DSWords.segment(option: s(c["option"]) ?? "", index: (c["index"] as? NSNumber)?.intValue ?? -1,
                                           count: (c["count"] as? NSNumber)?.intValue ?? -1), s(c["want"]))
        }
        for c in try cases("toastSeconds") {
            XCTAssertEqual(DSWords.toastSeconds((c["seconds"] as? NSNumber)?.doubleValue ?? 0, screenReader: c["screenReader"] as? Bool ?? false),
                           (c["want"] as? NSNumber)?.doubleValue)
        }
    }
}
