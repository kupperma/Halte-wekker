import XCTest

/// (night fix, ride-1 / live-5) The vehicle's stops for the leg: from where you got on up to your stop, by position,
/// never by the clock (`RideStops.legCut`, docs/ride-cut-vectors.json).
final class RideCutTests: XCTestCase {
    private func num(_ o: Any?) -> Double? { (o as? NSNumber)?.doubleValue }
    private func point(_ o: Any?) -> GeoPoint {
        let p: [String: Any] = o as? [String: Any] ?? [:]
        return GeoPoint(lat: num(p["lat"]) ?? 0, lon: num(p["lon"]) ?? 0)
    }

    func test_vectors() throws {
        let url = Bundle(for: Self.self).url(forResource: "ride-cut-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/ride-cut-vectors.json")
        let v = try XCTUnwrap(JSONSerialization.jsonObject(with: try Data(contentsOf: url)) as? [String: Any])
        let list: [[String: Any]] = try XCTUnwrap(v["cut"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(list.count, 5)
        for c in list {
            let name: String = c["name"] as? String ?? ""
            let calls: [RideStops.Call] = (c["calls"] as? [[String: Any]] ?? []).map {
                RideStops.Call(name: $0["name"] as? String ?? "", point: point($0["point"]), arrival: num($0["arrival"]))
            }
            let got: RideStops.Cut? = RideStops.legCut(calls, from: point(c["from"]), to: point(c["to"]), now: num(c["now"]) ?? 0)
            guard let w = c["want"] as? [String: Any] else {
                XCTAssertNil(got, name)
                continue
            }
            XCTAssertEqual(got?.start, (w["start"] as? NSNumber)?.intValue, name)
            XCTAssertEqual(got?.end, (w["end"] as? NSNumber)?.intValue, name)
            XCTAssertEqual(got?.boarded, w["boarded"] as? Bool, name)
            XCTAssertEqual(got?.fresh, w["fresh"] as? Bool, name)
        }
    }
}
