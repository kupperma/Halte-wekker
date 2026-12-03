import XCTest

/// (0.52.4) The trip dock opened in place over the home map, against docs/dock-sheet-vectors.json (Android checks the
/// same).
final class DockSheetTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "dock-sheet-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/dock-sheet-vectors.json")
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private func state(_ o: Any?) throws -> DockSheet.State {
        let d = try XCTUnwrap(o as? [String: String])
        return DockSheet.State(detent: try XCTUnwrap(DockSheet.Detent(rawValue: d["detent"] ?? "")),
                               restore: try XCTUnwrap(DockSheet.Detent(rawValue: d["restore"] ?? "")))
    }

    func test_heights_and_map() throws {
        let f = try XCTUnwrap(v["fraction"] as? [String: Any])
        let m = try XCTUnwrap(v["map"] as? [String: [String: Bool]])
        for d in DockSheet.Detent.allCases {
            XCTAssertEqual((f[d.rawValue] as? NSNumber)?.doubleValue, DockSheet.fraction(d), d.rawValue)
            let w = try XCTUnwrap(m[d.rawValue])
            let got = DockSheet.map(d)
            XCTAssertEqual(DockSheet.Shows(stop: w["stop"] ?? false, walk: w["walk"] ?? false, vehicle: w["vehicle"] ?? false, frame: w["frame"] ?? false),
                           got, d.rawValue)
        }
        for c in try XCTUnwrap(v["noPosition"] as? [[String: Bool]]) {
            XCTAssertEqual(DockSheet.noPosition(vehicleDrawn: c["vehicleDrawn"] ?? false, tripKnown: c["tripKnown"] ?? false), c["want"])
        }
    }

    func test_cases() throws {
        let cases = try XCTUnwrap(v["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 10)
        for c in cases {
            let n = c["name"] as? String ?? ""
            var s = try state(c["start"])
            for a in c["do"] as? [[String: Any]] ?? [] {
                if a["open"] != nil { s = DockSheet.open(s) }
                else if a["tap"] != nil { s = DockSheet.tap(s) }
                else if a["reset"] != nil { s = DockSheet.reset() }
                else if let t = (a["drag"] as? NSNumber)?.doubleValue {
                    s = DockSheet.drag(s, translation: t, predicted: (a["predicted"] as? NSNumber)?.doubleValue ?? t)
                } else { XCTFail("unknown action in \(n)") }
            }
            XCTAssertEqual(s, try state(c["want"]), n)
        }
    }
}
