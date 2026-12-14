import XCTest

/// SPEC 2.6, A.2: once a step moves a screen's fields to the frame, the listed files and builder bodies no longer read
/// the legacy fields. The lists are shared with Android in docs/travel/legacy-readers.json (rule in its `about`). Each
/// step adds `func test_<step>() throws { try checkStep("<step>") }` with its entries; S0 has none, only the self-test.
final class LegacyReaderTests: XCTestCase {
    private func checks() throws -> [[String: Any]] {
        try TravelFiles.object("legacy-readers.json")["checks"] as? [[String: Any]] ?? []
    }

    /// The ios entries of `step`, each read and checked; a shipped step needs at least one.
    func checkStep(_ step: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let mine = try checks().filter { $0["step"] as? String == step && $0["platform"] as? String == "ios" }
        if try TravelSteps.shipped(step) {
            XCTAssertFalse(mine.isEmpty, "\(step) has no ios entry in legacy-readers.json", file: file, line: line)
        }
        var bad: [String] = []
        for c in mine { bad += try Self.violations(c) }
        XCTAssertEqual(bad, [], "legacy reads left in \(step) (SPEC A.2):\n" + bad.joined(separator: "\n"),
                       file: file, line: line)
    }

    /// The forbidden reads of one entry in its file, "<path> (<within>) line N: <line>".
    static func violations(_ c: [String: Any]) throws -> [String] {
        let path = try XCTUnwrap(c["file"] as? String, "file of \(c)")
        XCTAssertTrue(TravelFiles.sourceExists(path), "\(path) exists")
        return try violations(c, TravelFiles.source(path))
    }

    static func violations(_ c: [String: Any], _ text: String) throws -> [String] {
        let path = c["file"] as? String ?? "?"
        let within = c["within"] as? String
        var scope = text
        if let w = within {
            guard let r = try SourceScan.bodyRange(text, w) else { return ["\(path): no body for \(w)"] }
            scope = SourceScan.slice(text, r)
        }
        var roots = TravelFiles.strings(c["roots"])
        if roots.isEmpty { roots = ["frame"] }
        let place = path + (within.map { " (\($0))" } ?? "")
        return try SourceScan.reads(scope, TravelFiles.strings(c["forbidden"]), roots: roots).map { place + " " + $0 }
    }

    /// S1b (SPEC A.2): the dock's ride row and the Live Activity's builders read the frame (`TC.Project.dockRide`,
    /// `TC.Project.activity`), never the legacy times. The shared entries, and SPEC A.2's own iOS list checked here
    /// too, so the step is held to it whatever the shared file's regexes.
    func test_s1b() throws {
        try checkStep("s1b")
        let own: [[String: Any]] = [
            ["file": "ios/App/TripDockBar.swift", "within": "struct DockRide\\b",
             "forbidden": ["shownArrival", "legArrival", "legTo", "rideEta", "notStopping", "etaPick"]],
            // (S1b review) no title from the leg's planned stop either, also before the frame has a ride
            ["file": "ios/App/TripDockBar.swift", "within": "struct DockRide\\b", "forbidden": ["short"]],
            ["file": "ios/App/TripManager.swift", "within": "private var state: TripAttributes\\.ContentState\\b",
             "forbidden": ["shownArrival", "legTo", "distance", "notStopping", "mode"]],
            ["file": "ios/App/TripManager.swift", "within": "func progress\\(at\\b",
             "forbidden": ["distance", "legArrival", "shownArrival"]],
            ["file": "ios/App/TripManager.swift", "within": "private var lockExtras\\b", "forbidden": ["shownArrival", "nextStop"]],
        ]
        var bad: [String] = []
        for c in own { bad += try Self.violations(c) }
        XCTAssertEqual(bad, [], "legacy reads left in s1b (SPEC A.2):\n" + bad.joined(separator: "\n"))
    }

    /// S1c (SPEC A.2, ride-8, K12, match-14): the ride screen, the tabs, the pick sheet's off-plan card, friends, the
    /// live link and the live-bus sheet read the frame (`TravelScreens.swift`: `TC.Project.rideHero`, `tab`, `friends`,
    /// `liveLink`, `bus`), never the legacy times, the legacy "doesn't stop" words or the legacy match fields. The
    /// shared entries, and SPEC A.2's own iOS list checked here too (RideNew's `nextStop` and `legStops` stay until S4).
    /// (S2a carry-over, shared entries) the S1b names `mode` and `distance` too, on the ride screen of the leg you're on
    /// (`RideViewNew`): its kind is the frame's vehicle kind (`frameIsTrain`; a rail-replacement bus is no train), its
    /// metres the frame's. Left out on purpose: `Fmt.distance` (a formatter) and `CLLocation.distance(from:)` (roots),
    /// the next leg's mode (`ArrivalViewNew`, S3a) and the alarm screens (`AlarmViewNew`, `GentleArriveView`: A0).
    func test_s1c() throws {
        try checkStep("s1c")
        let names: [String] = ["shownArrival", "legArrival", "legTo", "rideEta", "notStopping", "etaPick", "byTimetable",
                               "matchMeters"]
        let files: [String] = ["ios/App/RideNew.swift", "ios/App/RideTabsViews.swift", "ios/App/RidePickSheet.swift",
                               "ios/App/FriendExtrasStore.swift", "ios/App/FriendTravelShare.swift", "ios/App/LiveLinkStore.swift",
                               "ios/App/LiveBus.swift", "ios/App/TravelScreens.swift"]
        var bad: [String] = []
        for f in files { bad += try Self.violations(["file": f, "forbidden": names]) }
        XCTAssertEqual(bad, [], "legacy reads left in s1c (SPEC A.2):\n" + bad.joined(separator: "\n"))
    }

    /// S3a (SPEC A.2, ride-5, change-2): tab k+1, the change footer, the arrival card, friends, the live link, the chosen
    /// trip and the Go to card read the frame's next ride and trip end (`frame.change`, `frame.trip`: `TC.Project.next`,
    /// `legsS3a`, `activityS3a`), never the app's own next ride, its options, its trip arrival or its change guide; the
    /// Live Activity's next line, its state and its change part neither. The shared entries when the shared file has
    /// them, and SPEC A.2's own iOS list checked here: member reads of `next`, `nextOptions`, `changeGuide` anywhere in
    /// those files, and the trip's `arrival` (a ride's or a stop's own `arrival` is not the trip's).
    func test_s3a() throws {
        let shared = try checks().filter { $0["step"] as? String == "s3a" && $0["platform"] as? String == "ios" }
        if !shared.isEmpty { try checkStep("s3a") }
        let files: [String] = ["ios/App/RideTabsViews.swift", "ios/App/LiveLinkStore.swift", "ios/App/FriendTravelShare.swift",
                               "ios/App/ChosenTrip.swift", "ios/App/GoToCard.swift"]
        var bad: [String] = []
        for f in files {
            bad += try Self.violations(["file": f, "forbidden": [".next", ".nextOptions", ".changeGuide"]])
            bad += try Self.tripReads(TravelFiles.source(f), ["next", "nextOptions", "arrival", "changeGuide"]).map { f + " " + $0 }
        }
        // (S3a review) friends' "wait for me" target and ride list, and the change page (`ArrivalViewNew`): the same
        // reads, in those bodies only (the rest of those files has other `next`s: a school alarm's, a delay's)
        let scoped: [(file: String, within: String)] = [
            ("ios/App/FriendExtrasStore.swift", "func rideWaitTarget\\("),
            ("ios/App/FriendExtrasStore.swift", "private func myRides\\("),
            ("ios/App/RideNew.swift", "struct ArrivalViewNew\\b"),
        ]
        for x in scoped {
            let text: String = try TravelFiles.source(x.file)
            guard let r = try SourceScan.bodyRange(text, x.within) else {
                bad.append(x.file + ": no body for " + x.within)
                continue
            }
            let body: String = SourceScan.slice(text, r)
            bad += try Self.violations(["file": x.file, "within": x.within, "forbidden": [".next", ".nextOptions", ".changeGuide"]])
            bad += try Self.tripReads(body, ["next", "nextOptions", "arrival", "changeGuide"]).map { x.file + " (" + x.within + ") " + $0 }
        }
        let bodies: [[String: Any]] = [
            // (S3a review, INV-36) the plan timeline's "you're there" row: the end its caller gives (`doorEnd(of:)`),
            // never the planned trip's own
            ["file": "ios/App/Go.swift", "within": "private var layout:", "forbidden": [".end"]],
            ["file": "ios/App/TripManager.swift", "within": "var nextText: String\\?", "forbidden": ["next"]],
            // (`a` is the activity projection of the frame: its arrival is the frame's, INV-01)
            ["file": "ios/App/TripManager.swift", "within": "private var state: TripAttributes\\.ContentState\\b",
             "roots": ["frame", "a"], "forbidden": ["arrival"]],
            ["file": "ios/App/TripManager.swift", "within": "private var lockExtras\\b", "forbidden": ["changeGuide", "next"]],
        ]
        for c in bodies { bad += try Self.violations(c) }
        XCTAssertEqual(bad, [], "legacy reads left in s3a (SPEC A.2):\n" + bad.joined(separator: "\n"))
    }

    /// S4 (SPEC A.2, ride-2, live-6, ride-14, live-20): the ride screen's stops, bar dots, long run and "Next:", and the
    /// live link's stops read the frame's rows (`frame.ride.stops`, `TC.Project.rideRows`), never the app's own next stop,
    /// its stops cut by the clock or `RideStops.bar`/`run`'s time filters; the Live Activity's stops are the frame's
    /// (`TC.Project.activityS4`), never `stopMarks`. The shared entries when the shared file has them, and SPEC A.2's own
    /// iOS list checked here, through any root (`trip.vehicleStops` too).
    func test_s4() throws {
        let shared = try checks().filter { $0["step"] as? String == "s4" && $0["platform"] as? String == "ios" }
        if !shared.isEmpty { try checkStep("s4") }
        let names: [String] = ["nextStop", "vehicleStops", "RideStops.bar", "RideStops.run"]
        let files: [String] = ["ios/App/RideNew.swift", "ios/App/TripDockBar.swift", "ios/App/LiveLinkStore.swift"]
        var bad: [String] = []
        for f in files { bad += try Self.violations(["file": f, "forbidden": names]) }
        let bodies: [[String: Any]] = [
            ["file": "ios/App/TripManager.swift", "within": "private var state: TripAttributes\\.ContentState\\b",
             "forbidden": ["stopMarks"]],
            ["file": "ios/App/TripManager.swift", "within": "private func activityContent\\(", "forbidden": ["stopMarks", "vehicleStops"]],
        ]
        for c in bodies { bad += try Self.violations(c) }
        XCTAssertEqual(bad, [], "legacy reads left in s4 (SPEC A.2):\n" + bad.joined(separator: "\n"))
    }

    /// S6a (SPEC 4.12, A.2, dock-14): the dock, the chosen trip page and the home card read the dock machine
    /// (`frame.dock`: its state, at-stop bit, ring and ask, through `DockRead`), never their own at-stop, hurry or
    /// may-be-late. The shared entries, and SPEC's own iOS list checked here too.
    func test_s6a() throws {
        let shared = try checks().filter { $0["step"] as? String == "s6a" && $0["platform"] as? String == "ios" }
        if !shared.isEmpty { try checkStep("s6a") }
        let names: [String] = ["TripDock.atStop", "DockLine.atBoardingStop", "DockWalker.near", "walker.near", "hurry", "dueLate",
                               "outside"]
        var bad: [String] = []
        for f in ["ios/App/TripDockBar.swift", "ios/App/ChosenTripView.swift"] {
            bad += try Self.violations(["file": f, "forbidden": names])
        }
        bad += try Self.violations(["file": "ios/App/HomeMap.swift", "within": "private func heroContent\\(", "forbidden": names])
        // (S6a review) the Go card too: its at-stop button and "You're here", may be late and hurry are the dock machine's
        // (`DockRead.frame`), never GoStore's old flags or its own at-stop rule
        bad += try Self.violations(["file": "ios/App/GoNew.swift", "forbidden": names + ["overdue", "isHere", "DueLeft.verdict"]])
        XCTAssertEqual(bad, [], "legacy reads left in s6a (SPEC A.2):\n" + bad.joined(separator: "\n"))
    }

    /// S6b (SPEC A.2, dock-15, INV-27): one leave clock. The dock, the chosen page, the home card and the Go card read
    /// the leave time from the dock machine (`DockRead.leave`: `frame.dock.leaveAt`, else the same `TC.Reach.leaveAt`),
    /// never their own `WalkPlan.mine` / `WalkPlan.leave` or a Time to go of their own; GoStore paces its run loop to
    /// `frame.dock.leaveAt`, never to its own pick's start (`leaveIn: self.best`), and its own `timeToGo` is gone (the
    /// core's `dock.timeToGo` notice); TripManager offers "Continue your trip" from the core's resume rule (logs-13).
    /// iOS's Leave widget keeps its own school plan only (R6): it has no docked part
    /// (no App Group to share the frame; SPEC 2.7 forbids a new entitlement), so it has nothing to check here.
    func test_s6b() throws {
        let shared = try checks().filter { $0["step"] as? String == "s6b" && $0["platform"] as? String == "ios" }
        if !shared.isEmpty { try checkStep("s6b") }
        let names: [String] = ["WalkPlan.mine", "WalkPlan.leave", "timeToGo"]
        var bad: [String] = []
        for f in ["ios/App/TripDockBar.swift", "ios/App/ChosenTripView.swift", "ios/App/GoNew.swift"] {
            bad += try Self.violations(["file": f, "forbidden": names])
        }
        bad += try Self.violations(["file": "ios/App/HomeMap.swift", "within": "private func heroContent\\(", "forbidden": names])
        let go: String = SourceScan.code(try TravelFiles.source("ios/App/Go.swift"))
        for rx in ["leaveIn:\\s*self\\.best", "\\btimeToGo\\s*\\(", "\\bWalkPlan\\.(mine|leave)\\b"] {
            if let found = try SourceScan.finds(rx, go) { bad.append("ios/App/Go.swift /" + rx + "/: " + found) }
        }
        // logs-13 (F17): "Continue your trip" after an end by hand asks the core's resume rule on the ride frame, as
        // HostGrepTests.test_resumeFromFrame will once host-greps.json has its ios entry
        let resume: [String: Any] = ["within": "func endTrip\\(", "mustContain": ["TC\\.Project\\.resume\\(TravelHost\\.shared\\.frame\\)"]]
        bad += try HostGrepTests.problems(resume, TravelFiles.source("ios/App/TripManager.swift")).map { "ios/App/TripManager.swift " + $0 }
        // (S6b review) the rest of the Go page says the hero's leave minute too: the compare row of the trip you watch
        // (and of the docked one) and "You · leave by" on the trip line, never the planner's start beside the dock's
        // leaveAt; the Go card's walk words take the leave clock's own inputs (no map route beside the core's fix)
        let page: [(String, [String: Any])] = [
            ("ios/App/GoNew.swift", ["within": "private func compareRow\\(", "mustContain": ["DockRead\\.leave\\(o\\)"],
                                     "mustNotContain": ["Fmt\\.hhmm\\(o\\.start\\)"]]),
            ("ios/App/GoNew.swift", ["mustContain": ["TripLine\\(trip: t,[^\\n]*leave: DockRead\\.leave\\(t\\)"],
                                     "mustNotContain": ["DockRead\\.walkShown\\([^)]*metres"]]),
            ("ios/App/Go.swift", ["within": "private var layout:", "mustContain": ["Stop\\(name: \"You\", time: youLeave"],
                                  "mustNotContain": ["time: trip\\.start"]]),
            // an on-board trip has no walk: an S6a look, no leave clock or late notices for it (as Android's DockFeed)
            ("ios/App/Go.swift", ["within": "private func lookIn\\(",
                                  "mustContain": ["look\\.walkBefore = f\\.fromId != \"onboard\" \\? f\\.walkBefore : nil"]]),
            // (K10) while the dock machine has the missed trip docked with its leave clock, it tells "has left" itself
            // (held while you wait at the stop for a bus with no live time): the store's own words never come first
            ("ios/App/Go.swift", ["mustContain": ["coreTold\\(\\[\"left\", \"tooLate\"\\], m\\.trip\\.first\\) \\|\\| Self\\.coreOwns\\(m\\.trip\\)"]]),
        ]
        for (f, e) in page { bad += try HostGrepTests.problems(e, TravelFiles.source(f)).map { f + " " + $0 } }
        XCTAssertEqual(bad, [], "legacy reads left in s6b (SPEC A.2):\n" + bad.joined(separator: "\n"))
    }

    /// S8a (plan-4, plan-17, INV-33): Plan's results read the plan frame. Whether a row can be caught is the core's
    /// (`frame.plan` rows by Reach, the door start and the deadline), never the chart's own `catchable`; the chart window
    /// opens at `TC.Plan.window` and follows `frame.plan.window`, never `ResultsChart.initialStart`.
    /// (S8a review, SPEC A.2's S8a row) The chart's own clock decider (`ResultsChart.state`, `catchable`, `initialStart`,
    /// and the `now:`-only `best` and `label` built on them) stays only inside the chart (ResultsChart.swift,
    /// TripVariety.swift: the shared results-chart vectors test it): every other app source reads the frame. Each
    /// `ResultsChart.rows`, `ResultsChart.best` and `TripVariety.pick` call outside them passes the frame's `open:`, so
    /// a new caller that leaves it out (and falls back to the door start rule) fails here.
    func test_s8a() throws {
        try checkStep("s8a")
        var bad: [String] = []
        var calls: Int = 0
        for dir in ["ios/App", "ios/Shared", "ios/Widget"] {
            for f in TravelFiles.files(under: dir, ext: "swift")
            where f != "ios/App/ResultsChart.swift" && f != "ios/App/TripVariety.swift" {
                let found = try Self.chartCalls(SourceScan.code(try TravelFiles.source(f)))
                calls += found.count
                bad += found.filter { !$0.ok }.map { f + " line \($0.line): " + $0.call }
            }
        }
        XCTAssertGreaterThanOrEqual(calls, 4, "PlanResultsView's chart calls are seen")
        XCTAssertEqual(bad, [], "the chart's clock decider outside the chart (SPEC A.2, S8a):\n" + bad.joined(separator: "\n"))
    }

    /// The chart calls of `code` (comments and strings blanked), each with its arguments up to the closing parenthesis:
    /// `state`/`catchable`/`initialStart` never ok, `label` ok without `now:`, `rows`/`best`/`pick` ok with `open:`.
    static func chartCalls(_ code: String) throws -> [(call: String, line: Int, ok: Bool)] {
        let re = try NSRegularExpression(pattern: "(?<![A-Za-z0-9_$.])(ResultsChart\\s*\\.\\s*(state|catchable|initialStart|label|rows|best)|TripVariety\\s*\\.\\s*(pick))\\s*\\(")
        let chars: [Character] = Array(code)
        var out: [(call: String, line: Int, ok: Bool)] = []
        for m in re.matches(in: code, range: NSRange(code.startIndex..., in: code)) {
            guard let whole = Range(m.range, in: code) else { continue }
            let nameRange: NSRange = m.range(at: 2).location != NSNotFound ? m.range(at: 2) : m.range(at: 3)
            guard let nr = Range(nameRange, in: code) else { continue }
            let name: String = String(code[nr])
            // the arguments: from the opening parenthesis to its match
            var k: Int = code.distance(from: code.startIndex, to: whole.upperBound)
            var depth: Int = 1
            var args: [Character] = []
            while k < chars.count, depth > 0 {
                let c: Character = chars[k]
                if c == "(" { depth += 1 } else if c == ")" { depth -= 1 }
                if depth > 0 { args.append(c) }
                k += 1
            }
            let a: String = String(args)
            let ok: Bool
            switch name {
            case "label": ok = !a.contains("now:")
            case "rows", "best", "pick": ok = a.contains("open:")
            default: ok = false
            }
            let line: Int = code[..<whole.lowerBound].filter { $0 == "\n" }.count + 1
            out.append((call: String(code[whole]) + String(a.prefix(80)) + ")", line: line, ok: ok))
        }
        return out
    }

    /// The check itself: a caller without `open:` or with the old clock is found, the frame's are not.
    func test_s8aChartCalls() throws {
        let src: String = """
        let a = ResultsChart.rows(all, start: s, now: n, best: b, open: canTake)
        let b = ResultsChart.best(all, open: { rows[$0.id]?.takeable ?? false },
                                  sure: { rows[$0.id]?.state == TC.Plan.open }, fastest: f)
        let c = ResultsChart.label(t, row: rowState(t), best: true, bestWord: w, off: o)
        let d = ResultsChart.rows(all, start: s, now: n, best: b)
        let e = TripVariety.pick(all, now: n, best: b, max: 6)
        let g = ResultsChart.best(all, now: n, fastest: f)
        let h = ResultsChart.label(t, now: n, best: true, bestWord: w, off: o)
        let i = ResultsChart.state(t, now: n)
        let j = ResultsChart.catchable(t, now: n)
        """
        let got = try Self.chartCalls(SourceScan.code(src))
        XCTAssertEqual(got.map { $0.ok }, [true, true, true, false, false, false, false, false, false])
        XCTAssertEqual(got.map { $0.line }, [1, 2, 4, 5, 6, 7, 8, 9, 10])
    }

    /// The trip's own fields read through the trip (`trip.next`, `t.arrival`, `self.changeGuide`): "line N: <line>".
    static func tripReads(_ text: String, _ names: [String]) throws -> [String] {
        let alt: String = names.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        let re = try NSRegularExpression(pattern: "(?<![A-Za-z0-9_$.])(trip|t|self)\\s*[?!]?\\s*\\.(" + alt + ")(?![A-Za-z0-9_])")
        let codeLines: [String] = SourceScan.code(text).components(separatedBy: "\n")
        let raw: [String] = text.components(separatedBy: "\n")
        var out: [String] = []
        for (i, line) in codeLines.enumerated() where re.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil {
            out.append("line \(i + 1): " + (i < raw.count ? raw[i].trimmingCharacters(in: .whitespaces) : ""))
        }
        return out
    }

    /// Self-test of `tripReads`.
    func test_tripReads() throws {
        let src = "let a = trip.next\nlet b = r.arrival\nlet c = t?.changeGuide // trip.next\nlet d = trip.nextText\n"
        XCTAssertEqual(try Self.tripReads(src, ["next", "arrival", "changeGuide"]), ["line 1: let a = trip.next",
                                                                                     "line 3: let c = t?.changeGuide // trip.next"])
    }

    /// Every entry is well formed, and every step with ios entries has its test method here.
    func test_schema() throws {
        let own = SourceScan.code(try TravelFiles.source("ios/Tests/LegacyReaderTests.swift"))
        for c in try checks() {
            let step = try XCTUnwrap(c["step"] as? String, "step of \(c)")
            XCTAssertTrue(try TravelSteps.known(step), "known step \(step)")
            let platform = c["platform"] as? String ?? ""
            XCTAssertTrue(["ios", "android"].contains(platform), "platform of \(c)")
            XCTAssertFalse(TravelFiles.strings(c["forbidden"]).isEmpty, "forbidden names in \(c)")
            XCTAssertNotNil(c["file"] as? String, "file of \(c)")
            if let w = c["within"] as? String { XCTAssertNoThrow(try NSRegularExpression(pattern: w), w) }
            if platform == "ios" {
                let method = "func\\s+test_" + NSRegularExpression.escapedPattern(for: step) + "\\s*\\("
                XCTAssertNotNil(try SourceScan.finds(method, own), "LegacyReaderTests.test_\(step)() exists")
            }
        }
    }

    /// Self-test of the read rule (legacy-readers.json `about`) and of the body extraction.
    func test_harness() throws {
        let src = """
        func title(frame: Frame, s: RideState) -> String {
            let a = frame.ride.nextStop            // passes: rooted at frame
            let b = frame.ride?.arrival!.at        // passes
            // nextStop in a comment passes
            let c = "nextStop in a string passes"
            return nextStop + s.shownArrival + self.nextStop + trip.legTo + list[0].nextStop + $0.nextStop
        }
        func other() { let x = shownArrival }
        """
        func lineNumbers(_ hits: [String]) -> [Int] {
            hits.compactMap { h in
                h.components(separatedBy: "line ").dropFirst().first?.components(separatedBy: ":").first.flatMap { Int($0) }
            }
        }
        let hits = try SourceScan.reads(src, ["nextStop", "shownArrival", "legTo"])
        XCTAssertEqual(lineNumbers(hits), [6, 8])
        let body = try XCTUnwrap(try SourceScan.body(src, "func title\\b"))
        XCTAssertTrue(body.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("}"))
        XCTAssertFalse(body.contains("func other"))
        XCTAssertEqual(lineNumbers(try SourceScan.reads(body, ["legTo"])), [6])
        XCTAssertEqual(SourceScan.root("x = frame.ride?.to!.name", "x = frame.ride?.to!.".count), "frame")
        XCTAssertEqual(SourceScan.root("self.nextStop", 5), "self")
        XCTAssertNil(SourceScan.root("nextStop", 0))
        XCTAssertEqual(SourceScan.root("rows[0].nextStop", 8), "?")
        XCTAssertEqual(SourceScan.root("$0.nextStop", 3), "$0")

        // With `within` only that body counts; other roots can be allowed; a body that is not there fails.
        let entry: [String: Any] = ["file": "ios/App/X.swift", "within": "func title\\b", "forbidden": ["shownArrival"]]
        XCTAssertEqual(try Self.violations(entry, src), ["ios/App/X.swift (func title\\b) line 6: "
            + "return nextStop + s.shownArrival + self.nextStop + trip.legTo + list[0].nextStop + $0.nextStop"])
        let rooted: [String: Any] = ["file": "x", "within": "func title\\b", "forbidden": ["nextStop"], "roots": ["frame", "self"]]
        XCTAssertEqual(lineNumbers(try Self.violations(rooted, src)), [6])
        let missing: [String: Any] = ["file": "x", "within": "func nowhere\\b", "forbidden": ["nextStop"]]
        XCTAssertEqual(try Self.violations(missing, src), ["x: no body for func nowhere\\b"])

        // A leading dot (".eta") counts member reads only: s?.eta fails, a bare eta (a local) passes, share.eta is rooted.
        let member = """
        let eta = s?.eta
        let x = eta
        let y = share.eta
        """
        XCTAssertEqual(lineNumbers(try SourceScan.reads(member, [".eta"], roots: ["frame", "share"])), [1])
        XCTAssertEqual(lineNumbers(try SourceScan.reads(member, ["eta"], roots: ["frame", "share"])), [1, 2])
    }

    /// An interpolation is code: a legacy read inside `\(…)` counts. Line 1 is RideNew.swift on main (its line 754), which
    /// reads `trip.distance` only inside an interpolation, as its lines 709 and 757 do; a scanner that blanked whole
    /// strings let them pass. A string inside an interpolation is a string again; in a raw string `\(` is text and `\#(`
    /// the interpolation.
    func test_interpolation() throws {
        let src = ##"""
        Text("There at \(Fmt.hhmm(a)) · \(Fmt.distance(trip.distance ?? 0)) to go").font(DS.body).monospacedDigit()
        Text("\(frame.ride.metres ?? 0) m")
        Text("\(approach ? "distance to go" : "at the stop")")
        Text(#"a \(distance) in a raw string is text"#)
        Text(#"but \#(trip.distance) in a raw string is read"#)
        let m = """
            \(s.distance) to go, "\(trip.legTo)"
            """
        let n = "\(rows.map { "\($0.distance)" }.joined()) left"
        """##
        func lineNumbers(_ hits: [String]) -> [Int] {
            hits.compactMap { h in
                h.components(separatedBy: "line ").dropFirst().first?.components(separatedBy: ":").first.flatMap { Int($0) }
            }
        }
        XCTAssertEqual(lineNumbers(try SourceScan.reads(src, ["distance"], roots: ["frame", "Fmt"])), [1, 5, 7, 9])
        XCTAssertEqual(lineNumbers(try SourceScan.reads(src, ["legTo"])), [7])
        XCTAssertEqual(lineNumbers(try SourceScan.reads(src, ["metres", "approach"])), [3])

        // Lines and characters stay; with keepStrings a text without comments is unchanged.
        let blanked = SourceScan.code(src)
        XCTAssertEqual(SourceScan.lines(blanked).count, SourceScan.lines(src).count)
        XCTAssertEqual(blanked.count, src.count)
        XCTAssertEqual(SourceScan.code(src, keepStrings: true), src)
        XCTAssertFalse(blanked.contains("to go"))
        XCTAssertTrue(blanked.contains("trip.distance ?? 0"))

        // A brace in a string inside an interpolation is text, the closure's braces are code: the body of f ends on
        // its own line (a scanner that blanked whole strings found no end at all).
        let two = "func f() { let n = \"\\(rows.map { \"{\\($0.x)\" })\" }\nfunc g() { }"
        let body = try XCTUnwrap(try SourceScan.body(two, "func f\\b"))
        XCTAssertFalse(body.contains("func g"))
        XCTAssertEqual(SourceScan.lines(body).count, 1)
    }
}
