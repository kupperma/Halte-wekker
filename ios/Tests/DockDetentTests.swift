import XCTest

/// (0.54.15) The T2 chosen trip page at each height of the dock against docs/dock-detent-vectors.json (Android checks the
/// same: `DockDetentTest`).
final class DockDetentTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "dock-detent-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/dock-detent-vectors.json")
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private static func num(_ o: Any?) -> Double { (o as? NSNumber)?.doubleValue ?? -1 }
    private static func bool(_ o: Any?) -> Bool { o as? Bool ?? false }

    func test_constants() throws {
        let c = try XCTUnwrap(v["constants"] as? [String: Any])
        let want: [(String, Double)] = [
            ("ringCompact", DockDetent.ringCompact), ("ringCompactLarge", DockDetent.ringCompactLarge),
            ("ringSize", ChosenTrip.ringSize(largeText: false)), ("ringSizeLarge", ChosenTrip.ringSize(largeText: true)),
            ("largeTextScale", DockDetent.largeTextScale), ("header", DockDetent.header), ("heroRowPad", DockDetent.heroRowPad),
            ("heroRowWords", DockDetent.heroRowWords), ("times", DockDetent.times), ("steps", DockDetent.steps),
            ("hereLine", DockDetent.hereLine), ("cta", DockDetent.cta), ("plain", DockDetent.plain), ("gap", DockDetent.gap),
            ("bottomPad", DockDetent.bottomPad), ("question", DockDetent.question),
        ]
        for (k, x) in want { XCTAssertEqual(Self.num(c[k]), x, accuracy: 0.001, k) }
        // the small ring is the big one over the golden ratio
        XCTAssertEqual(DockDetent.ringCompact, (ChosenTrip.ringSize(largeText: false) / 1.618).rounded(), accuracy: 0.001)
    }

    func test_fit() throws {
        let cases = try XCTUnwrap(v["fit"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 10)
        for c in cases {
            let name: String = c["name"] as? String ?? ""
            let i = try XCTUnwrap(c["input"] as? [String: Any], name)
            let w = try XCTUnwrap(c["want"] as? [String: Any], name)
            var input = DockDetent.Input(detent: i["detent"] as? String ?? "", height: Self.num(i["height"]))
            input.largeText = Self.bool(i["largeText"])
            input.here = Self.bool(i["here"])
            input.times = Self.bool(i["times"])
            input.button = DockDetent.Button(rawValue: i["button"] as? String ?? "green") ?? .green
            input.look = Self.bool(i["look"])
            input.standing = Self.bool(i["standing"])
            let want = DockDetent.Fit(header: Self.bool(w["header"]), row: Self.bool(w["row"]), ring: Self.num(w["ring"]),
                                      waitInline: Self.bool(w["waitInline"]), lookPinned: Self.bool(w["lookPinned"]),
                                      here: Self.bool(w["here"]), times: Self.bool(w["times"]), steps: Self.bool(w["steps"]),
                                      details: Self.bool(w["details"]))
            XCTAssertEqual(DockDetent.fit(input), want, name)
        }
    }

    /// Dragging up never takes a section away.
    func test_more_room_never_less() {
        var last: DockDetent.Fit? = nil
        for h in stride(from: 150.0, through: 800.0, by: 5) {
            var i = DockDetent.Input(detent: "medium", height: h)
            i.times = true
            i.look = true
            let f = DockDetent.fit(i)
            if let l = last {
                XCTAssertTrue(!l.lookPinned || f.lookPinned, "look \(h)")
                XCTAssertTrue(!l.times || f.times, "times \(h)")
                XCTAssertTrue(!l.steps || f.steps, "steps \(h)")
            }
            last = f
        }
    }
}
