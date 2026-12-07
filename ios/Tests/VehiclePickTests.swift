import XCTest

final class VehiclePickTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000_000)
    private let on = VehiclePick.Gate(enabled: true, visible: true, active: true, lowPower: false, zoom: 14)

    func test_asksOnlyWhenAllowed() {
        XCTAssertTrue(VehiclePick.mayAsk(on, last: nil, now: now))
        var g = on; g.enabled = false
        XCTAssertFalse(VehiclePick.mayAsk(g, last: nil, now: now), "setting off")
        g = on; g.visible = false
        XCTAssertFalse(VehiclePick.mayAsk(g, last: nil, now: now), "home not on screen")
        g = on; g.active = false
        XCTAssertFalse(VehiclePick.mayAsk(g, last: nil, now: now), "app in the background")
        g = on; g.lowPower = true
        XCTAssertFalse(VehiclePick.mayAsk(g, last: nil, now: now), "Low Power Mode")
        g = on; g.zoom = 12.9
        XCTAssertFalse(VehiclePick.mayAsk(g, last: nil, now: now), "zoomed out past a town")
    }

    func test_atMostEvery15Seconds() {
        XCTAssertFalse(VehiclePick.mayAsk(on, last: now.addingTimeInterval(-14.9), now: now))
        XCTAssertTrue(VehiclePick.mayAsk(on, last: now.addingTimeInterval(-15), now: now))
    }

    func test_shownWhileNotVisibleButNotAsked() {
        var g = on; g.visible = false
        XCTAssertTrue(VehiclePick.shows(g))
        g.zoom = 10
        XCTAssertFalse(VehiclePick.shows(g))
    }

    func test_boxIsCapped() {
        let c = GeoPoint(lat: 51.6, lon: 5.5)
        let small = VehiclePick.box(center: c, latDelta: 0.02, lonDelta: 0.03)
        XCTAssertEqual(small.maxLat - small.minLat, 0.02, accuracy: 1e-9)
        let big = VehiclePick.box(center: c, latDelta: 2, lonDelta: 3)
        XCTAssertEqual(big.maxLat - big.minLat, 2 * VehiclePick.maxHalfLat, accuracy: 1e-9)
        XCTAssertEqual(big.maxLon - big.minLon, 2 * VehiclePick.maxHalfLon, accuracy: 1e-9)
    }

    private struct V { let id: Int; let p: GeoPoint }

    func test_nearestSixtyInTheBox() {
        let c = GeoPoint(lat: 51.6, lon: 5.5)
        var vs: [V] = []
        for i in 0..<100 { vs.append(V(id: i, p: GeoPoint(lat: 51.6 + Double(99 - i) * 0.0002, lon: 5.5))) }
        vs.append(V(id: 999, p: GeoPoint(lat: 52.5, lon: 5.5)))          // far outside
        let box = VehiclePick.box(center: c, latDelta: 0.1, lonDelta: 0.1)
        let picked = VehiclePick.nearest(vs, point: \.p, center: c, box: box)
        XCTAssertEqual(picked.count, 60)
        XCTAssertEqual(picked.first?.id, 99, "nearest first")
        XCTAssertFalse(picked.contains { $0.id == 999 })
        XCTAssertFalse(picked.contains { $0.id == 0 }, "the farthest of the 100 is left out")
        XCTAssertEqual(VehiclePick.nearest([V](), point: \.p, center: c, box: box).count, 0)
    }
    /// 0.54.15, field case 7 Dec 2026 22:37: waiting at Veghel Busstation for the 305 of 22:49 (to Eindhoven), the map
    /// zoomed in on the stop. OVapi had trip 404337374 (vehicle 3063) near Uden, 42 s old, but the stop's pin said "No
    /// live position": the one you wait for was left out with the rest outside the box.
    func test_focusKeptOutsideTheBox_veghel305() {
        struct V { let id: String; let p: GeoPoint }
        let tripId = "20261207_22:12_nl-OpenOV_404337374"
        XCTAssertEqual(RealPositions.key(tripId), "404337374")
        let veghel = GeoPoint(lat: 51.6158, lon: 5.5440)
        let box = VehiclePick.Box(minLat: veghel.lat - 0.018, minLon: veghel.lon - 0.03, maxLat: veghel.lat + 0.018, maxLon: veghel.lon + 0.03)
        let bus = V(id: tripId, p: GeoPoint(lat: 51.6531, lon: 5.6205))
        let other = V(id: "x", p: GeoPoint(lat: 51.65, lon: 5.62))
        let near = V(id: "n", p: GeoPoint(lat: 51.616, lon: 5.545))
        XCTAssertFalse(VehiclePick.nearest([bus, near], point: \.p, center: veghel, box: box).contains { $0.id == tripId },
                       "the old rule: the box alone")
        let kept = VehiclePick.nearest([bus, other, near], point: \.p, center: veghel, box: box, isFocus: { $0.id == tripId })
        XCTAssertEqual(kept.map(\.id), [tripId, "n"], "the one you wait for kept, the others still by the box")
        // its fix is usable then (42 s old, today's service date)
        let now = Date(timeIntervalSince1970: 1_796_679_660)        // 2026-12-07 21:41 UTC
        let fix = GPSFix(lat: 51.6531, lon: 5.6205, bearing: nil, at: now.addingTimeInterval(-42), startDate: "20261207")
        XCTAssertNotNil(RealPositions.usable(["404337374": fix], tripId: tripId, now: now))
    }

    func test_focusLimitStillHolds() {
        struct V { let id: Int; let p: GeoPoint }
        let c = GeoPoint(lat: 51.6, lon: 5.5)
        let box = VehiclePick.Box(minLat: 51.5, minLon: 5.4, maxLat: 51.7, maxLon: 5.6)
        let vs = (0..<100).map { V(id: $0, p: GeoPoint(lat: 51.6 + Double($0) * 0.0005, lon: 5.5)) } + [V(id: 999, p: GeoPoint(lat: 52.5, lon: 5.5))]
        let picked = VehiclePick.nearest(vs, point: \.p, center: c, box: box, isFocus: { $0.id == 999 })
        XCTAssertEqual(picked.count, VehiclePick.maxDrawn)
        XCTAssertEqual(picked.first?.id, 999)
    }

    /// 0.54.15: the dock's vehicle is followed zoomed out too; never in the background or Low Power Mode.
    func test_followsFocus() {
        var g = on; g.zoom = 10
        XCTAssertFalse(VehiclePick.followsFocus(g, docked: false))
        XCTAssertTrue(VehiclePick.followsFocus(g, docked: true))
        g.lowPower = true
        XCTAssertFalse(VehiclePick.followsFocus(g, docked: true))
        g = on; g.zoom = 10; g.active = false
        XCTAssertFalse(VehiclePick.followsFocus(g, docked: true))
        XCTAssertTrue(VehiclePick.followsFocus(on, docked: false))
    }
}
