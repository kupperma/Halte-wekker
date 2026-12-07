import XCTest

/// (0.54.16) Centring the map in the part its overlays leave free, against docs/map-center-vectors.json (Android
/// checks the same).
final class MapCenterTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "map-center-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/map-center-vectors.json")
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    func test_limits() {
        XCTAssertEqual((v["gap"] as? NSNumber)?.doubleValue, MapCenter.gap)
        XCTAssertEqual((v["minFree"] as? NSNumber)?.doubleValue, MapCenter.minFree)
    }

    func test_vectors() throws {
        let cases = try XCTUnwrap(v["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 8)
        for c in cases {
            let name: String = c["name"] as? String ?? "?"
            let want = try XCTUnwrap(c["want"] as? [String: NSNumber])
            let got = MapCenter.insets(mapTop: (c["mapTop"] as? NSNumber)?.doubleValue ?? 0,
                                       mapBottom: (c["mapBottom"] as? NSNumber)?.doubleValue ?? 0,
                                       topCover: (c["topCover"] as? NSNumber)?.doubleValue,
                                       bottomCover: (c["bottomCover"] as? NSNumber)?.doubleValue)
            XCTAssertEqual(got.top, want["top"]?.doubleValue, name)
            XCTAssertEqual(got.bottom, want["bottom"]?.doubleValue, name)
        }
    }

    func test_centreMovesUpUnderTheSheet() {
        let i = MapCenter.insets(mapTop: 0, mapBottom: 844, topCover: 162, bottomCover: 522)
        XCTAssertLessThan(MapCenter.centreShare(i, height: 844), 0.5)
        XCTAssertEqual(MapCenter.centreShare(.zero, height: 844), 0.5)
    }
}
