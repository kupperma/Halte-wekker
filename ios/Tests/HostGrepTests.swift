import XCTest

/// SPEC A.5: source checks for fixes in host code the core cannot see, from docs/travel/host-greps.json (rule in its
/// `about`). Each ios entry gets `func test_<method>() throws { try check("<method>") }` in the step that adds it.
/// S0: none yet. Android's twin is HostGrepTest.kt.
final class HostGrepTests: XCTestCase {
    private func greps() throws -> [[String: Any]] {
        try TravelFiles.object("host-greps.json")["greps"] as? [[String: Any]] ?? []
    }

    /// Runs the ios entry named `method`.
    func check(_ method: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let mine = try greps().filter { $0["method"] as? String == method && ($0["file"] as? String ?? "").hasPrefix("ios/") }
        guard mine.count == 1, let e = mine.first, let path = e["file"] as? String else {
            XCTFail("no single ios entry \(method) in host-greps.json", file: file, line: line)
            return
        }
        let bad = try Self.problems(e, TravelFiles.source(path))
        XCTAssertEqual(bad, [], "\(method) (SPEC A.5):\n" + bad.joined(separator: "\n"), file: file, line: line)
    }

    /// The failed rules of one entry on `text`.
    static func problems(_ e: [String: Any], _ text: String) throws -> [String] {
        let within = e["within"] as? String
        let noComments = SourceScan.code(text, keepStrings: true)
        var scope = noComments
        if let w = within {
            guard let r = try SourceScan.bodyRange(text, w) else { return ["no body for \(w)"] }
            scope = SourceScan.slice(noComments, r)
        }
        var out: [String] = []
        for rx in TravelFiles.strings(e["mustContain"]) {
            let found = try SourceScan.finds(rx, scope)
            if found == nil { out.append("missing /\(rx)/" + (within.map { " in \($0)" } ?? "")) }
        }
        for rx in TravelFiles.strings(e["mustNotContain"]) {
            if let found = try SourceScan.finds(rx, scope) { out.append("found /\(rx)/: \(found)") }
        }
        return out
    }

    /// S1c (known-K12, INV-01): Wait for me's on-board arrival is the frame's leg arrival (`TC.Project.friends`), never
    /// the legacy times.
    func test_friendsReadFrame() throws { try check("friendsReadFrame") }

    /// S2a (match-15): Go's board candidates carry each one's own GPS age from its own judgement (`Match.gpsAge`), never
    /// the age of whichever look ran last (the shared `lastJudged` / `roughGPSAge`).
    func test_noSharedGPSAge() throws { try check("noSharedGPSAge") }

    /// S2b (dock-12, INV-12): the which-one list's "your trip" row is near only when its bus is near you
    /// (`BoardAsk.near`), never `seen: true` for any distance, and another row starts only through the gate's `byHand`;
    /// so "Start anyway?" comes back far from the stop.
    func test_byHandRows() throws { try check("byHandRows") }

    /// S2b (dock-12, SPEC 4.6 rule 8): Go's start by hand goes through the start gate (`.user` with the row:
    /// `TC.Start.byHand`) and starts only on its `startRide`; it no longer asks `FarStart` by itself.
    func test_byHandThroughCore() throws { try check("byHandThroughCore") }

    /// S3b (change-22, logs-11): the change outcome when the next leg starts goes into your change odds only when made or
    /// missed (`TC.Change.outcome`), never for a ride a Switch, Faster or a pick by hand took instead ("took another"),
    /// and against the plan's own ride for the leg (never the one picked at the change, `plannedRide(index)`).
    func test_oddsSkipsTookAnother() throws { try check("oddsSkipsTookAnother") }

    /// S5 (plan-8, INV-22): Remind me plans on the tapped trip by its TripKey (`setArrive(take:)`), tells the core
    /// (`remind`), and shows and logs what happened (the reminder's time, or why none comes), never the old fixed
    /// "a reminder comes ten minutes before you have to leave" whatever the planner picked.
    func test_remindPassesKey() throws { try check("remindPassesKey") }

    /// S5 (plan-9, INV-22): By train's tap makes the plan on the tapped train by its TripKey (`Planner.set(key:)`), never
    /// on whichever train the planner finds nearest the minute, and tells the core (`byTrain`).
    func test_byTrainPassesKey() throws { try check("byTrainPassesKey") }

    /// S6b (logs-13, F17): "Continue your trip" after an end by hand goes on only when the ride had got going: at a
    /// change, or when the core's resume rule on the ride frame says so (`TC.Project.resume`), never at a finished trip.
    func test_resumeFromFrame() throws { try check("resumeFromFrame") }

    /// S7 (match-5, change-9): the wrong-bus check and usual-line learning compare with the ride of your latest version
    /// (`TC.Itinerary.meant` on the frame), not a stored copy that follows the engine's switches.
    func test_noStoredMeant() throws { try check("noStoredMeant") }

    /// S7 (change-1, INV-29): a trip starts the itinerary from how it started (a guessed auto start, a pick, your plan),
    /// never through a `take` edit.
    func test_seedFromHowItStarted() throws { try check("seedFromHowItStarted") }

    /// S7 (INV-29): the itinerary's start goes through `ItinStart.edits` (the same edits as Android), not a seed.
    func test_itinStartThroughEdits() throws { try check("itinStartThroughEdits") }

    /// S7 (change-1): boarding a planned way hands the core your own legs (`yours`).
    func test_boardPassesYours() throws { try check("boardPassesYours") }

    /// S7 (change-1): a ride picked by hand starts as picked (`ItinStart.pickedHow`), never as a guess.
    func test_runPickedHow() throws { try check("runPickedHow") }

    /// S7 (match-5): the wrong-bus check compares with the ride of your latest version (`meantRide`, `meantTo`).
    func test_wrongBusAgainstMeant() throws { try check("wrongBusAgainstMeant") }

    /// S7 (change-9): usual-line learning compares with the ride of your latest version (`meantRide`).
    func test_learnsAgainstMeant() throws { try check("learnsAgainstMeant") }

    /// S7 (change-7, INV-31): staying on goes through the itinerary's `stayOn` edit and the RebuildGate.
    func test_stayOnThroughGate() throws { try check("stayOnThroughGate") }

    /// S7 (change-7): a stay route drops the old version's legs (`dropOldVersion`).
    func test_stayRouteDropsOldVersion() throws { try check("stayRouteDropsOldVersion") }

    /// S7 (INV-32): the change snapshot carries the itinerary's version from the frame, to both of its parts.
    func test_changeCarriesVersion() throws { try check("changeCarriesVersion") }

    /// S8a (plan-17): the chart's window comes from `frame.plan` (`TC.Plan.window`), never `ResultsChart.initialStart`.
    func test_chartWindowFromFrame() throws { try check("chartWindowFromFrame") }

    /// S8b (live-13, INV-35): Plan's NS merge lays the board only with the board's own time (`TC.Feed.nsLays`, `asOf: at`),
    /// never the merge's now.
    func test_nsAsOfInMerge() throws { try check("nsAsOfInMerge") }

    /// S8b (live-19): the platform board's cancelled and changed flags are this answer's (`TC.Feed.flags`), never kept.
    func test_nsFlagsPerAnswer() throws { try check("nsFlagsPerAnswer") }

    /// S8b (live-17): the bus and train position fetches each have their own in-flight flag.
    func test_twoFetchFlags() throws { try check("twoFetchFlags") }

    /// S8b (known-K8): the Go map's live reason says "Starts here" for a run that begins at your stop.
    func test_goMapStartsHere() throws { try check("goMapStartsHere") }

    /// Improve A1: a leg begun on another ride at a change is armed as `nextLeg` arms one: the trip's sound, then the
    /// backup (and with it the time ring before a German stop), then `beginLeg`.
    func test_replanArmsBackup() throws { try check("replanArmsBackup") }

    /// Improve A3: Start next leg on the notification takes the in-app buttons' path (the leg ends with its own why, never
    /// the "by hand" that teaches the wake learning; then the start gate's `nextLegByHand`), only through
    /// `NextLegNudge.acts`, and writes no leg number itself.
    func test_nextLegActionUsesButtonPath() throws { try check("nextLegActionUsesButtonPath") }

    /// Improve A3: every leg begins with its own look for the underground change's notification (the last one's goes).
    func test_nudgeTaskPerLeg() throws { try check("nudgeTaskPerLeg") }

    /// Improve A3: the trip's end stops that look and takes its notification away.
    func test_nudgeEndsWithTrip() throws { try check("nudgeEndsWithTrip") }

    /// Improve B18: your seat picker is not offered on a plainly German leg (no coaches on a U-Bahn, tram or S-Bahn).
    func test_seatPickerNotOnGermanLeg() throws { try check("seatPickerNotOnGermanLeg") }

    /// Improve B18: nor a friend's, on a ride with both ends plainly German.
    func test_friendSeatPickerNotOnGermanRide() throws { try check("friendSeatPickerNotOnGermanRide") }

    /// Improve B18: the change guide's platforms read a German bay's "Pos. 16" as "16".
    func test_changePlatformsStand() throws { try check("changePlatformsStand") }

    /// Improve B13: Transit reads no route short name but through `LineLabel` (`germanShort`), so a German line has one name.
    func test_transitShortNamesThroughGermanShort() throws { try check("transitShortNamesThroughGermanShort") }

    /// Improve B16: the board's twins are dropped on the screens only, never in the ride.
    func test_boardTwinsNotInTheRide() throws { try check("boardTwinsNotInTheRide") }

    /// Improve A3 (review): the nudge is held back while a by-time ring of the leg is still to come, waits for the next
    /// ride's live departure, and never says "no GPS" while the last good fix is at the change (unless in a vehicle).
    func test_nextLegNudgeGated() throws { try check("nextLegNudgeGated") }

    /// Improve A3 (review): the nudge is the usual sound (none without headphones when only headphones may sound), never
    /// critical or time-sensitive, never the alarm.
    func test_nextLegNoticeNotLoud() throws { try check("nextLegNoticeNotLoud") }

    /// Improve A3/A4 (review): "a ring by time still to come" is the time ring or the backup later than now.
    func test_ringPendingComparesNow() throws { try check("ringPendingComparesNow") }

    /// Improve A4 (review): the short-leg notice's words follow a by-time ring still to come.
    func test_shortWordsHonest() throws { try check("shortWordsHonest") }

    /// Improve A3 (review): with the app open the nudge is the system's banner (its action stays reachable).
    func test_nextLegNoticeInFront() throws { try check("nextLegNoticeInFront") }

    /// Improve B17 (review): the Live Activity's kind from the trip's own mode (`RideModes`, `VehicleKind.rideMode`).
    func test_rideKindRideMode() throws { try check("rideKindRideMode") }

    /// Improve B19 (review): a leg with an end in Belgium asks "RAIL" alone, as before.
    func test_replanBelgianAsBefore() throws { try check("replanBelgianAsBefore") }

    /// Improve B16 (review): From-stop lists the twins once, never dropping your ride's own row.
    func test_fromStopTwinsOnce() throws { try check("fromStopTwinsOnce") }

    /// Improve B16 (review): the home's cards list the twins once.
    func test_homeBoardTwinsOnce() throws { try check("homeBoardTwinsOnce") }

    /// Improve B17 (review): the live map's pills draw by the shown mode (a German S-Bahn as a train).
    func test_mapKindShownMode() throws { try check("mapKindShownMode") }

    /// Improve B17 (review): the home map's ghost dots too.
    func test_ghostDotShownMode() throws { try check("ghostDotShownMode") }

    /// Every ios entry has its method here and every method here its entry; methods are unique per platform.
    func test_entries() throws {
        let all = try greps()
        let mine = all.filter { ($0["file"] as? String ?? "").hasPrefix("ios/") }.map { $0["method"] as? String ?? "" }
        XCTAssertEqual(mine.count, Set(mine).count, "one entry per method")
        let own = SourceScan.code(try TravelFiles.source("ios/Tests/HostGrepTests.swift"))
        let re = try NSRegularExpression(pattern: "func\\s+(test_[A-Za-z0-9_]+)\\s*\\(")
        let methods = Set(re.matches(in: own, range: NSRange(own.startIndex..., in: own)).compactMap { m in
            Range(m.range(at: 1), in: own).map { String(own[$0]) }
        })
        XCTAssertTrue(methods.contains("test_entries") && methods.contains("test_harness"), "\(methods)")
        for m in mine { XCTAssertTrue(methods.contains("test_" + m), "HostGrepTests.test_\(m)() exists") }
        for m in methods.subtracting(["test_entries", "test_harness"]) {
            XCTAssertTrue(mine.contains(String(m.dropFirst("test_".count))), "an ios entry for \(m)")
        }
        for e in all {
            let path = e["file"] as? String ?? ""
            XCTAssertTrue(path.hasPrefix("ios/") || path.hasPrefix("android/"), "platform folder of \(path)")
            let rules = TravelFiles.strings(e["mustContain"]) + TravelFiles.strings(e["mustNotContain"])
            XCTAssertFalse(rules.isEmpty, "rules in \(e["method"] ?? "?")")
            if path.hasPrefix("ios/") { XCTAssertTrue(TravelFiles.sourceExists(path), "\(path) exists") }
        }
    }

    /// Self-test: `within` limits the check to one body; comments never count, strings do.
    func test_harness() throws {
        let src = """
        func timeToGo() {
            RideService.notifyTimeToGo()   // Locator.last in a comment does not count
            let s = "Leave now"
        }
        func ui() { Locator.last }
        """
        let e: [String: Any] = ["method": "x", "file": "ios/x.swift", "within": "func timeToGo\\b",
                                "mustContain": ["RideService\\.notifyTimeToGo", "Leave now"], "mustNotContain": ["Locator\\.last"]]
        XCTAssertEqual(try Self.problems(e, src), [])
        let whole: [String: Any] = ["method": "x", "file": "ios/x.swift", "mustContain": [String](),
                                    "mustNotContain": ["Locator\\.last"]]
        XCTAssertEqual(try Self.problems(whole, src), ["found /Locator\\.last/: Locator.last"])
        var miss = e
        miss["mustContain"] = ["TripDock\\.leaveWords"]
        XCTAssertEqual(try Self.problems(miss, src), ["missing /TripDock\\.leaveWords/ in func timeToGo\\b"])
        var gone = e
        gone["within"] = "func nothing\\b"
        XCTAssertEqual(try Self.problems(gone, src), ["no body for func nothing\\b"])
    }
}
