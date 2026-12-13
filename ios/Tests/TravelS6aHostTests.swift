import XCTest

/// S6a host checks on iOS (SPEC 6 S6a): what the host hands the core around the dock, read from the app's sources and
/// run through `TC.step` (the test target never imports the app).
final class TravelS6aHostTests: XCTestCase {
    /// (S5 carry-over, plan-9, INV-22, INV-24) By train hands the core one trip, once: the door trip the planner made on
    /// the tapped train, when it docks (`PlannedDockStore.dockIfReady`: GoStore's `syncDock` with how `.byTrain`, or, for
    /// a train later than GoStore watches, one `byTrain` event). The tap itself (`take`) no longer tells the core: that
    /// was a second handoff with the train row's key, two `ride plan · by train` lines and the itinerary version + 2.
    func test_byTrainOneHandoff() throws {
        let src: String = SourceScan.code(try TravelFiles.source("ios/App/PlanByTrain.swift"), keepStrings: true)
        let take = try XCTUnwrap(try SourceScan.bodyRange(src, "func take\\(_ t: DoorTrip"), "take's body")
        XCTAssertNil(try SourceScan.finds("byTrain:", SourceScan.slice(src, take)), "take sends no byTrain")
        XCTAssertNil(try SourceScan.finds("TravelHost", SourceScan.slice(src, take)), "take tells the core nothing")
        let dock = try XCTUnwrap(try SourceScan.bodyRange(src, "func dockIfReady\\("), "dockIfReady's body")
        let body: String = SourceScan.slice(src, dock)
        XCTAssertNotNil(try SourceScan.finds("how: \\.byTrain", body), "GoStore docks it by train")
        XCTAssertNotNil(try SourceScan.finds("byTrain: door\\.tripIn", body), "a later train: the door trip, once")
        let sends: Int = try NSRegularExpression(pattern: "UserIn\\([^)]*byTrain:")
            .numberOfMatches(in: src, range: NSRange(src.startIndex..., in: src))
        XCTAssertEqual(sends, 1, "one byTrain event in the file")
        // and the core writes one line and one version for it
        var s = TC.State()
        let door = TC.DoorTripIn(rides: [TC.DoorTripIn.Ride(trip: "T306a", line: "306", from: "S1", dep: 1_797_000_600),
                                         TC.DoorTripIn.Ride(trip: "T-IC-A", line: "IC", from: "S2", dep: 1_797_002_400)])
        let r: TC.Step = TC.step(&s, .user(TC.UserIn(t: 1_797_000_000, byTrain: door, tz: 3600)))
        let lines: [String] = r.effects.compactMap { e in
            if case .log(_, let l) = e, l.hasPrefix("ride plan ·") { return l }
            return nil
        }
        XCTAssertEqual(lines.count, 1, "\(lines)")
        XCTAssertTrue(lines.first?.hasPrefix("ride plan · by train ") ?? false, "\(lines)")
        XCTAssertEqual(r.frame.itinerary?.version, 1)
        XCTAssertEqual(r.frame.dock?.tripKey, TC.Keys.tripKey(door))
    }
}
