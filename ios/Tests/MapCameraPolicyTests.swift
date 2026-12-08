import XCTest

/// (0.54.23) The home map's camera policy against docs/map-camera-vectors.json (Android checks the same).
final class MapCameraPolicyTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "map-camera-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/map-camera-vectors.json")
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private static func num(_ a: Any?) -> Double? { (a as? NSNumber)?.doubleValue }

    func test_constants() throws {
        let c = try XCTUnwrap(v["constants"] as? [String: Any])
        XCTAssertEqual(Self.num(c["streetMin"]), MapCameraPolicy.streetMin)
        XCTAssertEqual(Self.num(c["streetMax"]), MapCameraPolicy.streetMax)
        XCTAssertEqual(Self.num(c["streetDefault"]), MapCameraPolicy.streetDefault)
        XCTAssertEqual(Self.num(c["streetZoomMin"]), MapCameraPolicy.streetZoomMin)
        XCTAssertEqual(Self.num(c["streetZoomMax"]), MapCameraPolicy.streetZoomMax)
        XCTAssertEqual(Self.num(c["streetZoomDefault"]), MapCameraPolicy.streetZoomDefault)
        XCTAssertEqual(Self.num(c["insetDebounce"]), MapCameraPolicy.insetDebounce)
        XCTAssertEqual(Self.num(c["handOver"]), MapCameraPolicy.handOver)
        XCTAssertEqual(Self.num(c["logEvery"]), MapCameraPolicy.logEvery)
    }

    func test_decide() throws {
        let cases = try XCTUnwrap(v["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 500)
        for c in cases {
            let name: String = c["name"] as? String ?? "?"
            let mode = try XCTUnwrap(MapCameraPolicy.Mode(rawValue: c["mode"] as? String ?? ""), name)
            let event = try XCTUnwrap(MapCameraPolicy.Event(rawValue: c["event"] as? String ?? ""), name)
            var i = MapCameraPolicy.Input(mode: mode, event: event)
            i.gestured = c["gestured"] as? Bool ?? false
            i.framed = c["framed"] as? Bool ?? false
            i.hadPrevious = c["hadPrevious"] as? Bool ?? false
            i.previousFollowing = c["previousFollowing"] as? Bool ?? false
            let want = try XCTUnwrap(c["expect"] as? [String: Any], name)
            let got = MapCameraPolicy.decide(i)
            XCTAssertEqual(got.action.rawValue, want["action"] as? String, name)
            XCTAssertEqual(got.gestured, want["gestured"] as? Bool, name)
            XCTAssertEqual(got.framed, want["framed"] as? Bool, name)
        }
    }

    func test_streetZoom() throws {
        for c in try XCTUnwrap(v["streetDistance"] as? [[String: Any]]) {
            XCTAssertEqual(MapCameraPolicy.streetDistance(Self.num(c["previous"])), Self.num(c["expect"]))
        }
        for c in try XCTUnwrap(v["streetZoom"] as? [[String: Any]]) {
            XCTAssertEqual(MapCameraPolicy.streetZoom(Self.num(c["previous"])), Self.num(c["expect"]))
        }
    }

    func test_log() throws {
        for c in try XCTUnwrap(v["logDue"] as? [[String: Any]]) {
            let got = MapCameraPolicy.logDue(key: c["key"] as? String ?? "", lastKey: c["lastKey"] as? String,
                                             lastAt: Self.num(c["lastAt"]), now: Self.num(c["now"]) ?? 0)
            XCTAssertEqual(got, c["expect"] as? Bool, c["name"] as? String ?? "?")
        }
        for c in try XCTUnwrap(v["logLine"] as? [[String: Any]]) {
            let a = try XCTUnwrap(MapCameraPolicy.Action(rawValue: c["action"] as? String ?? ""))
            XCTAssertEqual(MapCameraPolicy.logLine(who: c["who"] as? String ?? "", why: c["why"] as? String ?? "", action: a), c["expect"] as? String)
        }
    }
}
