import XCTest

/// U8 (logs-20; SPEC 7.2 R5, 7.3 U8): the school wake alarm plans the coming days from the Home you saved, never from
/// where the phone is (`SchoolOrigin`), and `SchoolAlarm.homeStart()` gives the planner exactly that. The spot it last
/// saw you at home is still remembered as before, for the on-the-way rule only (`homeFix`).
final class SchoolOriginTests: XCTestCase {
    // MARK: the rule

    func test_savedHomeIsTheStart() {
        XCTAssertEqual(SchoolOrigin.from(savedHome: (lat: 12.5, lon: 34.5)), .spot(lat: 12.5, lon: 34.5))
        XCTAssertEqual(SchoolOrigin.from(savedHome: (lat: -33.9, lon: 151.2)), .spot(lat: -33.9, lon: 151.2))
    }

    /// Asked again and again (every re-plan of the evening), the same saved Home gives the same start: nothing else is
    /// an input, so the alarm cannot move with the phone.
    func test_sameHomeSameStartEveryTime() {
        let home = (lat: 12.5, lon: 34.5)
        let first = SchoolOrigin.from(savedHome: home)
        for _ in 0..<6 { XCTAssertEqual(SchoolOrigin.from(savedHome: home), first) }
    }

    func test_noSavedHomeIsHomesStops() {
        XCTAssertEqual(SchoolOrigin.from(savedHome: nil), .homeStops)
    }

    func test_unusableHomeIsHomesStops() {
        XCTAssertEqual(SchoolOrigin.from(savedHome: (lat: 0, lon: 0)), .homeStops)
        XCTAssertEqual(SchoolOrigin.from(savedHome: (lat: .nan, lon: 34.5)), .homeStops)
        XCTAssertEqual(SchoolOrigin.from(savedHome: (lat: 12.5, lon: .infinity)), .homeStops)
        XCTAssertEqual(SchoolOrigin.from(savedHome: (lat: 91, lon: 34.5)), .homeStops)
        XCTAssertEqual(SchoolOrigin.from(savedHome: (lat: 12.5, lon: -181)), .homeStops)
        XCTAssertTrue(SchoolOrigin.usable(lat: 0, lon: 34.5))
        XCTAssertTrue(SchoolOrigin.usable(lat: 90, lon: -180))
    }

    // MARK: the host

    /// `homeStart()` starts the trip only from `SchoolOrigin` (the saved Home, else Home's stops): the last fix and the
    /// remembered spot are never returned. The remembered spot is still written as on main (the on-the-way rule reads it).
    func test_homeStartPlansFromSavedHomeOnly() throws {
        let text = try TravelFiles.source("ios/App/School.swift")
        let code = SourceScan.code(text)
        let r = try XCTUnwrap(try SourceScan.bodyRange(text, "private func homeStart\\(\\)"), "homeStart() in School.swift")
        let body = SourceScan.slice(code, r)
        XCTAssertNotNil(try SourceScan.finds("SchoolOrigin\\.from\\(savedHome:", body))
        XCTAssertNotNil(try SourceScan.finds("PlacesStore\\.shared\\.home\\b", body))
        XCTAssertNotNil(try SourceScan.finds("StopsStore\\.shared\\.homePlace", body))
        XCTAssertNil(try SourceScan.finds("\\.here\\(\\s*l\\b", body), "the last fix is never the start")
        XCTAssertNil(try SourceScan.finds("d\\.object\\(forKey:", body), "the remembered spot is never the start")
        let returns = try NSRegularExpression(pattern: "\\breturn\\b").numberOfMatches(in: body, range: NSRange(body.startIndex..., in: body))
        XCTAssertEqual(returns, 2, "one return per SchoolOrigin case")
        // still remembered exactly as on main, for `homeFix` (the on-the-way rule)
        let kept = SourceScan.slice(SourceScan.code(text, keepStrings: true), r)
        XCTAssertNotNil(try SourceScan.finds("d\\.set\\(l\\.coordinate\\.latitude, forKey: \"school\\.homeLat\"\\)", kept))
        XCTAssertNotNil(try SourceScan.finds("d\\.set\\(l\\.coordinate\\.longitude, forKey: \"school\\.homeLon\"\\)", kept))
        let plan = try XCTUnwrap(try SourceScan.body(text, "private func plan\\(force"), "plan(force:) in School.swift")
        XCTAssertNotNil(try SourceScan.finds("Transit\\.plan\\(from: homeStart\\(\\), to: \\.school", plan))
    }
}
