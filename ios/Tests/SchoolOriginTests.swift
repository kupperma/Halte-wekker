import XCTest

/// U8 (logs-20; SPEC 7.2 R5, 7.3 U8): the school wake alarm plans the coming days from a Home you set yourself, never
/// from where the phone is (`SchoolOrigin`). The app's own default Home is the corridor's bus station, not a door: then
/// it plans from your door as learned at night, and until it knows it from where it last saw you at home (as before);
/// `SchoolAlarm.homeStart()` gives the planner exactly that.
final class SchoolOriginTests: XCTestCase {
    /// A made-up Home in open country (no real place), and spots so many metres north of it.
    private let home = GeoPoint(lat: 12.5, lon: 34.5)
    private func north(_ p: GeoPoint, _ m: Double) -> GeoPoint { GeoPoint(lat: p.lat + m / 110_540, lon: p.lon) }
    private func seen(_ p: GeoPoint, hour: Int = 22, night: String = "n1", acc: Double = 20, speed: Double = 0,
                      age: Double = 10, sinceRide: Double? = nil) -> SchoolOrigin.Seen {
        SchoolOrigin.Seen(spot: p, accuracy: acc, speed: speed, ageS: age, hour: hour, night: night, sinceRideS: sinceRide)
    }

    // MARK: where it plans from

    /// The case that decides the wake time: the app's default Home (the bus station) is not a door. The same saved Home
    /// gives a different start when it is the default than when you set it yourself.
    func test_defaultHomeIsNoDoor() {
        let bus: GeoPoint = RoleLogic.legacyHome.point
        let door: GeoPoint = north(bus, 600)
        let lastSeen: GeoPoint = north(bus, 450)
        // you set Home yourself (here: the very same spot): it is the start; the door and the last fix are not read
        XCTAssertEqual(SchoolOrigin.from(savedHome: bus, homeIsSeed: false, door: door, lastAtHome: lastSeen),
                       .spot(lat: bus.lat, lon: bus.lon))
        // the app's default Home: never its bus station; your door as learned
        let fromSeed: SchoolOrigin.From = SchoolOrigin.from(savedHome: bus, homeIsSeed: true, door: door, lastAtHome: lastSeen)
        XCTAssertEqual(fromSeed, .spot(lat: door.lat, lon: door.lon))
        XCTAssertNotEqual(fromSeed, .spot(lat: bus.lat, lon: bus.lon))
        // no door learned yet: where it last saw you at home, as before (so the walk to the stop still counts)
        XCTAssertEqual(SchoolOrigin.from(savedHome: bus, homeIsSeed: true, door: nil, lastAtHome: lastSeen),
                       .spot(lat: lastSeen.lat, lon: lastSeen.lon))
        // nothing known: Home's stops (never the bus station's own spot)
        XCTAssertEqual(SchoolOrigin.from(savedHome: bus, homeIsSeed: true, door: nil, lastAtHome: nil), .homeStops)
        XCTAssertEqual(SchoolOrigin.from(savedHome: nil, homeIsSeed: true, door: nil, lastAtHome: nil), .homeStops)
    }

    /// A Home you set yourself wins over everything the phone saw, wherever it is.
    func test_ownHomeIsTheStart() {
        let h = GeoPoint(lat: -33.9, lon: 151.2)
        XCTAssertEqual(SchoolOrigin.from(savedHome: h, homeIsSeed: false, door: nil, lastAtHome: nil), .spot(lat: -33.9, lon: 151.2))
        XCTAssertEqual(SchoolOrigin.from(savedHome: h, homeIsSeed: false, door: north(h, 900), lastAtHome: north(h, 3000)),
                       .spot(lat: -33.9, lon: 151.2))
    }

    func test_unusableSpotsAreSkipped() {
        let zero = GeoPoint(lat: 0, lon: 0), nan = GeoPoint(lat: .nan, lon: 34.5)
        XCTAssertEqual(SchoolOrigin.from(savedHome: zero, homeIsSeed: false, door: nil, lastAtHome: nil), .homeStops)
        XCTAssertEqual(SchoolOrigin.from(savedHome: nan, homeIsSeed: false, door: nil, lastAtHome: home), .spot(lat: home.lat, lon: home.lon))
        XCTAssertEqual(SchoolOrigin.from(savedHome: nil, homeIsSeed: true, door: GeoPoint(lat: 91, lon: 0), lastAtHome: nil), .homeStops)
        XCTAssertEqual(SchoolOrigin.from(savedHome: nil, homeIsSeed: true, door: nil, lastAtHome: GeoPoint(lat: 1, lon: -181)), .homeStops)
        XCTAssertTrue(SchoolOrigin.usable(lat: 0, lon: 34.5))
        XCTAssertTrue(SchoolOrigin.usable(lat: 90, lon: -180))
        XCTAssertFalse(SchoolOrigin.usable(lat: 12.5, lon: .infinity))
    }

    /// The default Home as the places list seeds it (and saves and reads it back) is the seed; one you moved is not.
    func test_seedHomeIsKnown() throws {
        let l: RolePlace = RoleLogic.legacyHome
        let seeded = SavedPlace(id: "home", name: "Home", kind: .home, lat: l.lat, lon: l.lon, stopIds: l.ids)
        let back: SavedPlace = try XCTUnwrap(PlacesLogic.decode(PlacesLogic.encode([seeded]))?.first)
        XCTAssertTrue(SchoolOrigin.isSeed(back.point, seed: l.point))
        XCTAssertFalse(SchoolOrigin.isSeed(north(l.point, 30), seed: l.point), "a Home you put 30 m away is yours")
        XCTAssertFalse(SchoolOrigin.isSeed(north(l.point, 600), seed: l.point))
    }

    // MARK: your door, learned at night

    func test_firstStillNightLookIsTheDoor() {
        let door = north(home, 600)
        XCTAssertEqual(SchoolOrigin.learn(nil, seen: seen(door), idle: true, home: home), SchoolOrigin.Door(spot: door))
        XCTAssertEqual(SchoolOrigin.learn(nil, seen: seen(door, hour: 5), idle: true, home: home)?.spot, door)
        XCTAssertEqual(SchoolOrigin.learn(nil, seen: seen(door, hour: 20, speed: -1), idle: true, home: home)?.spot, door,
                       "an unknown speed (a fix from wifi) is still")
    }

    /// Never from a ride, a bus stop by day, a rough or old fix, or far from Home.
    func test_noDoorFromAnythingElse() {
        let door = north(home, 600)
        let none: SchoolOrigin.Door? = nil
        XCTAssertEqual(SchoolOrigin.learn(none, seen: seen(door), idle: false, home: home), none, "a trip runs")
        XCTAssertEqual(SchoolOrigin.learn(none, seen: seen(door, hour: 7), idle: true, home: home), none, "morning: maybe at the stop")
        XCTAssertEqual(SchoolOrigin.learn(none, seen: seen(door, hour: 18), idle: true, home: home), none, "on the way home")
        XCTAssertEqual(SchoolOrigin.learn(none, seen: seen(door, speed: 8), idle: true, home: home), none, "moving: on a bus")
        XCTAssertEqual(SchoolOrigin.learn(none, seen: seen(door, acc: 150), idle: true, home: home), none, "rough")
        XCTAssertEqual(SchoolOrigin.learn(none, seen: seen(door, age: 600), idle: true, home: home), none, "old")
        XCTAssertEqual(SchoolOrigin.learn(none, seen: seen(door, sinceRide: 240), idle: true, home: home), none, "just off a bus")
        XCTAssertEqual(SchoolOrigin.learn(none, seen: seen(door, sinceRide: -60), idle: true, home: home), none, "a fix from the ride")
        XCTAssertEqual(SchoolOrigin.learn(none, seen: seen(north(home, 7000)), idle: true, home: home), none, "not near Home")
        XCTAssertEqual(SchoolOrigin.learn(none, seen: seen(north(home, 40)), idle: true, home: home), none, "the bus station itself")
        XCTAssertEqual(SchoolOrigin.learn(none, seen: nil, idle: true, home: home), none)
        XCTAssertEqual(SchoolOrigin.learn(none, seen: seen(door, sinceRide: 900), idle: true, home: home)?.spot, door)
    }

    /// Re-planned all evening from wherever the phone lies: the door does not move, so the wake time does not move.
    func test_doorStaysPut() {
        let door = north(home, 600)
        var d: SchoolOrigin.Door? = SchoolOrigin.learn(nil, seen: seen(door), idle: true, home: home)
        let looks: [(Double, Int)] = [(80, 21), (-120, 23), (140, 1), (0, 4)]
        for (m, h) in looks {
            d = SchoolOrigin.learn(d, seen: seen(north(door, m), hour: h), idle: true, home: home)
            XCTAssertEqual(d, SchoolOrigin.Door(spot: door))
        }
    }

    /// One night somewhere else does not move it; two nights there with none at the door in between do (you moved).
    func test_doorMovesOnlyAfterTwoNightsElsewhere() {
        let door = north(home, 600), other = north(home, 2500)
        var d: SchoolOrigin.Door? = SchoolOrigin.Door(spot: door)
        d = SchoolOrigin.learn(d, seen: seen(other, night: "n1"), idle: true, home: home)
        XCTAssertEqual(d?.spot, door)
        d = SchoolOrigin.learn(d, seen: seen(north(other, 50), hour: 2, night: "n1"), idle: true, home: home)
        XCTAssertEqual(d?.spot, door, "the same night twice is one night")
        // back at the door: the other spot starts over
        d = SchoolOrigin.learn(d, seen: seen(door, night: "n2"), idle: true, home: home)
        XCTAssertEqual(d, SchoolOrigin.Door(spot: door))
        d = SchoolOrigin.learn(d, seen: seen(other, night: "n3"), idle: true, home: home)
        XCTAssertEqual(d?.spot, door)
        d = SchoolOrigin.learn(d, seen: seen(other, night: "n4"), idle: true, home: home)
        XCTAssertEqual(d, SchoolOrigin.Door(spot: other))
    }

    func test_doorSavesAndReads() {
        let d = SchoolOrigin.Door(spot: north(home, 600), newSpot: north(home, 2500), newNights: ["n1"])
        XCTAssertEqual(SchoolOrigin.decode(SchoolOrigin.encode(d)), d)
        XCTAssertNil(SchoolOrigin.decode(nil))
        XCTAssertNil(SchoolOrigin.decode(Data("{}".utf8)))
    }

    // MARK: the host

    /// `homeStart()` returns only what `SchoolOrigin` says, as a "lat,lon" place or Home's stops: no fix, no remembered
    /// spot and no Home of its own reaches a `return`; the default Home is checked against the app's seed; the door is
    /// learned only while Home is the default. The remembered spot is still written as on main (the on-the-way rule).
    func test_homeStartPlansOnlyFromSchoolOrigin() throws {
        let text = try TravelFiles.source("ios/App/School.swift")
        let code = SourceScan.code(text)
        let r = try XCTUnwrap(try SourceScan.bodyRange(text, "private func homeStart\\(\\)"), "homeStart() in School.swift")
        let body = SourceScan.slice(code, r)
        XCTAssertNotNil(try SourceScan.finds("SchoolOrigin\\.from\\(savedHome: saved, homeIsSeed: seed, door: door, lastAtHome: seed \\? lastAtHome\\(\\) : nil\\)", body))
        XCTAssertNotNil(try SourceScan.finds("PlacesStore\\.shared\\.home\\b", body))
        XCTAssertNotNil(try SourceScan.finds("SchoolOrigin\\.isSeed\\(\\$0, seed: RoleLogic\\.legacyHome\\.point\\)", body))
        XCTAssertNotNil(try SourceScan.finds("seed \\? learnDoor\\(", body))
        // every return comes from a SchoolOrigin case, and only the case's own lat and lon make the "lat,lon" place
        let returns: [String] = body.components(separatedBy: "\n").filter { $0.range(of: "\\breturn\\b", options: .regularExpression) != nil }
        XCTAssertEqual(returns.count, 2, "one return per SchoolOrigin case")
        for line in returns {
            for bad in ["lastFix", "coordinate", "CLLocation", "object(forKey", "saved", "door", "home."] {
                XCTAssertFalse(line.contains(bad), "a return reads \(bad): \(line)")
            }
        }
        XCTAssertNotNil(try SourceScan.finds("case \\.spot\\(let lat, let lon\\): return \\.here\\(\\.init\\(latitude: lat, longitude: lon\\)\\)", body))
        XCTAssertNotNil(try SourceScan.finds("case \\.homeStops: return StopsStore\\.shared\\.homePlace", body))
        let heres: Int = try NSRegularExpression(pattern: "\\.here\\(").numberOfMatches(in: body, range: NSRange(body.startIndex..., in: body))
        XCTAssertEqual(heres, 1, "the one place made from a spot is the SchoolOrigin case's")
        // still remembered exactly as on main, for `homeFix` (the on-the-way rule)
        let kept = SourceScan.slice(SourceScan.code(text, keepStrings: true), r)
        XCTAssertNotNil(try SourceScan.finds("d\\.set\\(l\\.coordinate\\.latitude, forKey: \"school\\.homeLat\"\\)", kept))
        XCTAssertNotNil(try SourceScan.finds("d\\.set\\(l\\.coordinate\\.longitude, forKey: \"school\\.homeLon\"\\)", kept))
        let plan = try XCTUnwrap(try SourceScan.body(text, "private func plan\\(force"), "plan(force:) in School.swift")
        XCTAssertNotNil(try SourceScan.finds("Transit\\.plan\\(from: homeStart\\(\\), to: \\.school", plan))
    }

    /// The door is learned only from a still phone with no trip running and not just off a ride, and saved apart.
    func test_learnDoorHost() throws {
        let text = try TravelFiles.source("ios/App/School.swift")
        let body = try XCTUnwrap(try SourceScan.body(text, "private func learnDoor\\(home: GeoPoint\\)"), "learnDoor in School.swift")
        XCTAssertNotNil(try SourceScan.finds("SchoolOrigin\\.learn\\(was, seen: seen, idle: idle, home: home\\)", body))
        XCTAssertNotNil(try SourceScan.finds("\\$0\\.phase != \\.idle && \\$0\\.phase != \\.finished", body))
        XCTAssertNotNil(try SourceScan.finds("sinceRideS: trip\\?\\.rideEndedAt", body))
        XCTAssertNotNil(try SourceScan.finds("forKey: Self\\.doorKey", body))
    }
}
