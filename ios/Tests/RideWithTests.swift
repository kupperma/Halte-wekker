import XCTest

final class RideWithTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)       // a Friday, 09:00 in Amsterdam
    var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Amsterdam")!
        return c
    }
    let home = GeoPoint(lat: 51.6167, lon: 5.5486)
    let school = GeoPoint(lat: 51.5866, lon: 4.7745)

    private func ride(_ mode: String, _ trip: String, dep: TimeInterval, mins: Double) -> TripCard.Ride {
        TripCard.Ride(mode: mode, line: mode == "train" ? "IC" : "305", trip: trip, from: TripCard.Spot(name: "From"),
                      to: TripCard.Spot(name: "To"), dep: now.addingTimeInterval(dep), arr: now.addingTimeInterval(dep + mins * 60))
    }

    private func card(_ rides: [TripCard.Ride], to: GeoPoint? = nil) -> TripCard {
        TripCard(rides: rides, to: TripCard.Spot(name: "BUas", lat: to?.lat, lon: to?.lon))
    }

    func testLatestKeepsNewestUpcomingCardPerFriend() {
        let old = card([ride("train", "a", dep: 3600, mins: 30)])
        let new = card([ride("train", "b", dep: 7200, mins: 30)])
        let gone = card([ride("train", "c", dep: -600, mins: 30)])
        let sent = [
            RideWithPick.Sent(from: "sam", at: now.addingTimeInterval(-300), card: old),
            RideWithPick.Sent(from: "sam", at: now.addingTimeInterval(-60), card: new),
            RideWithPick.Sent(from: "noor", at: now, card: gone),
            RideWithPick.Sent(from: "stranger", at: now, card: new),
        ]
        let got = RideWithPick.latest(sent, friends: ["sam", "noor"], now: now)
        XCTAssertEqual(got["sam"]?.rides.first?.trip, "b")
        XCTAssertNil(got["noor"], "a ride that left isn't offered")
        XCTAssertNil(got["stranger"], "only friends")
    }

    func testPlanUsesTrainArrivalToSchoolAndDepartureHome() {
        let bus = ride("bus", "x", dep: 0, mins: 10)
        let train = ride("train", "t", dep: 86_400, mins: 37)      // tomorrow
        let toSchool = RideWithPick.plan(card([bus, train], to: school), home: home, school: school, now: now, calendar: cal)
        XCTAssertEqual(toSchool?.out, true)
        XCTAssertEqual(toSchool?.time, train.arr)
        XCTAssertEqual(toSchool?.tomorrow, true)
        let goingHome = RideWithPick.plan(card([ride("train", "t", dep: 3600, mins: 37)], to: home), home: home, school: school, now: now, calendar: cal)
        XCTAssertEqual(goingHome?.out, false)
        XCTAssertEqual(goingHome?.time, now.addingTimeInterval(3600))
        XCTAssertEqual(goingHome?.tomorrow, false)
    }

    func testPlanNeedsATrainTodayOrTomorrow() {
        XCTAssertNil(RideWithPick.plan(card([ride("bus", "x", dep: 600, mins: 30)], to: school), home: home, school: school, now: now, calendar: cal))
        XCTAssertNil(RideWithPick.plan(card([ride("train", "t", dep: 3 * 86_400, mins: 30)], to: school), home: home, school: school, now: now, calendar: cal))
    }

    func testCaption() {
        XCTAssertNil(RideWithPick.caption(nil))
        let c = card([ride("bus", "x", dep: 0, mins: 10), ride("train", "t", dep: 1800, mins: 37)])
        XCTAssertEqual(RideWithPick.caption(c), "IC 09:30")
    }

    func testChoiceMatchesByTripOrSameLineNearTheTime() {
        let c = RideWithChoice(account: "sam", name: "Sam", trip: "t1", line: "IC", dep: now)
        XCTAssertTrue(c.matches(tripId: "t1", line: "SPR", dep: now.addingTimeInterval(3600)))
        XCTAssertTrue(c.matches(tripId: "other", line: "ic", dep: now.addingTimeInterval(90)))
        XCTAssertFalse(c.matches(tripId: "other", line: "IC", dep: now.addingTimeInterval(600)))
        XCTAssertFalse(c.matches(tripId: "other", line: "SPR", dep: now))
    }

    func testChoiceSavesAndClears() {
        let d = UserDefaults(suiteName: "RideWithTests")!
        d.removePersistentDomain(forName: "RideWithTests")
        let c = RideWithChoice(account: "sam", name: "Sam", trip: "t1", line: "IC", dep: now)
        RideWithChoice.save(c, d)
        XCTAssertEqual(RideWithChoice.load(d), c)
        RideWithChoice.save(nil, d)
        XCTAssertNil(RideWithChoice.load(d))
    }

    func testLinkRoundTripsAndKeepsTheRides() {
        var r = ride("train", "t", dep: 1800, mins: 37)
        r.plat = "5"
        r.num = "3512"
        var c = card([ride("bus", "x", dep: 0, mins: 34), r], to: school)
        c.from = TripCard.Spot(name: "Home")
        let url = TripLink.url(c, who: "  Nana  ")
        XCTAssertNotNil(url)
        XCTAssertTrue(url!.absoluteString.hasPrefix(TripLink.base + "#"))
        let f = url!.fragment ?? ""
        XCTAssertFalse(f.contains("+") || f.contains("/") || f.contains("="), "URL-safe base64")
        let body = TripLink.decode(url!.fragment ?? "")
        XCTAssertEqual(body?.r.count, 2)
        XCTAssertEqual(body?.r[1].p, "5")
        XCTAssertEqual(body?.r[1].n, "3512")
        XCTAssertEqual(body?.r[1].d, Int(r.dep.timeIntervalSince1970))
        XCTAssertEqual(body?.to, "BUas")
        XCTAssertEqual(body?.who, "Nana")
        XCTAssertNil(TripLink.body(c, who: "   ").who)
    }

    func testNoLinkWithoutRides() {
        XCTAssertNil(TripLink.url(TripCard(rides: [], to: TripCard.Spot(name: "BUas")), who: nil))
    }

    func testMessageSaysTheTrain() {
        let today = card([ride("train", "t", dep: 1800, mins: 37)], to: school)
        XCTAssertEqual(TripLink.message(today, now: now), "I’m taking the IC at 09:30 to BUas. Here’s my trip:")
        let tomorrow = card([ride("bus", "x", dep: 86_400, mins: 20)], to: school)
        XCTAssertEqual(TripLink.message(tomorrow, now: now), "I’m taking the bus 305 at 09:00 tomorrow to BUas. Here’s my trip:")
    }
}
