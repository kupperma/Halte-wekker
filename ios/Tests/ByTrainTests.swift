import XCTest

/// (0.47.0, overhaul 3.1) Plan by train time: the day's trains as rows, the planned dock's words, against
/// docs/bytrain-vectors.json (the vectors Android checks too).
final class ByTrainTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "bytrain-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/bytrain-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func num(_ o: Any?) -> Double { (o as? NSNumber)?.doubleValue ?? 0 }
    private func cases(_ k: String) throws -> [[String: Any]] { try XCTUnwrap(v[k] as? [[String: Any]]) }

    func test_vectors_rows() throws {
        let cs = try cases("rows")
        XCTAssertGreaterThanOrEqual(cs.count, 5)
        for c in cs {
            let trains: [ByTrain.Train] = (c["trains"] as? [[String: Any]] ?? []).map {
                ByTrain.Train(id: $0["id"] as? String ?? "", line: $0["line"] as? String ?? "", dep: num($0["dep"]), arr: num($0["arr"]))
            }
            let got = ByTrain.rows(trains, out: c["out"] as? Bool ?? true, now: num(c["now"]), from: num(c["from"]), to: num(c["to"]),
                                   max: Int(num(c["max"])))
            XCTAssertEqual(got.map(\.id), c["want"] as? [String], c["name"] as? String ?? "")
        }
    }

    func test_vectors_askAt() throws {
        for c in try cases("askAt") {
            XCTAssertEqual(ByTrain.askAt(day: Int(num(c["day"])), now: num(c["now"]), dayStart: num(c["dayStart"])), num(c["want"]), c["name"] as? String ?? "")
        }
    }

    func test_vectors_status() throws {
        for c in try cases("status") {
            XCTAssertEqual(ByTrain.status(leave: num(c["leave"]), now: num(c["now"]), time: c["time"] as? String ?? "", day: c["day"] as? String),
                           c["want"] as? String, c["name"] as? String ?? "")
        }
    }

    func test_vectors_shows() throws {
        for c in try cases("shows") {
            XCTAssertEqual(ByTrain.shows(departure: num(c["departure"]), now: num(c["now"]), hidden: c["hidden"] as? Bool ?? false),
                           c["want"] as? Bool, c["name"] as? String ?? "")
        }
    }

    func test_vectors_watchesNow() throws {
        for c in try cases("watchesNow") {
            XCTAssertEqual(ByTrain.watchesNow(leave: num(c["leave"]), departure: num(c["departure"]), now: num(c["now"])),
                           c["want"] as? Bool, c["name"] as? String ?? "")
        }
    }

    func test_vectors_words() throws {
        for c in try cases("title") {
            XCTAssertEqual(ByTrain.title(out: c["out"] as? Bool ?? true, far: c["far"] as? String ?? "", day: c["day"] as? String ?? ""), c["want"] as? String)
        }
        for c in try cases("a11y") {
            XCTAssertEqual(ByTrain.a11y(line: c["line"] as? String ?? "", dep: c["dep"] as? String ?? "", from: c["from"] as? String ?? "",
                                        arr: c["arr"] as? String ?? "", to: c["to"] as? String ?? "", friend: c["friend"] as? String), c["want"] as? String)
        }
    }

    /// The planned dock watches from the same lead as a Be there by opening by itself (`GoPace.autoOpenLead`).
    func test_watchLead_matchesGoPace() {
        XCTAssertEqual(ByTrain.watchLead, GoPace.autoOpenLead)
    }
}
