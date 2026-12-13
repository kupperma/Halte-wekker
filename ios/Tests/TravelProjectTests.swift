import XCTest

/// The projections' unit vectors (SPEC 3.6, 4.5, VECTORS-PLAN 3.4): docs/travel/tc-project-vectors.json, shared with
/// Android's TravelCoreTest. Each case is a canonical frame and `now`; the dock row's detail layout is this platform's,
/// so only the substrings it must and must not hold are shared.
final class TravelProjectTests: XCTestCase {
    /// (S3a's sections `next`, `activityS3a`, `notificationS3a`, `legsS3a`: TravelS3aTests.)
    private static let sections: Set<String> = ["dockRide", "activity", "notification", "rideHero", "tab", "bus", "friends",
                                                "liveLink", "next", "activityS3a", "notificationS3a", "legsS3a",
                                                // (S4) the Live Activity's stop marks: TravelS4Tests.test_activityS4
                                                "activityS4",
                                                // (S6b) the widget's docked entry: TravelS6bTests.test_projectWidget
                                                "widget"]
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        v = try TravelFiles.object("tc-project-vectors.json")
    }

    func test_sections() {
        let present = Set(v.filter { $0.value is [Any] }.keys)
        XCTAssertEqual(present, Self.sections, "tc-project-vectors.json sections and this test's list differ")
    }

    /// The dock's ride row: the title, the countdown (none while boarding or not calling), the detail, the arrival.
    func test_dockRide() throws {
        for c in try cases("dockRide") {
            let name = c["name"] as? String ?? ""
            let (f, now) = try input(c, name)
            let d = try XCTUnwrap(TC.Project.dockRide(f, now: now), name)
            let want = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(d.title, want["title"] as? String, name + ": title")
            let cd = want["countdown"] as? [String: Any]
            XCTAssertEqual(d.countdown?.value, cd?["value"] as? String, name + ": countdown value")
            XCTAssertEqual(d.countdown?.unit, cd?["unit"] as? String, name + ": countdown unit")
            for s in TravelFiles.strings(want["detailContains"]) {
                XCTAssertTrue(d.detail.contains(s), name + ": detail '" + d.detail + "' holds '" + s + "'")
            }
            for s in TravelFiles.strings(want["detailNotContains"]) {
                XCTAssertFalse(d.detail.contains(s), name + ": detail '" + d.detail + "' without '" + s + "'")
            }
            XCTAssertEqual(d.arrival, TravelJSON.int(want["arrival"]), name + ": arrival")
        }
    }

    /// The Live Activity's ride values (the change only while the frame shows one).
    func test_activity() throws {
        for c in try cases("activity") {
            let name = c["name"] as? String ?? ""
            let (f, now) = try input(c, name)
            let legacy: String? = (c["in"] as? [String: Any])?["legacyChangeText"] as? String
            let a = try XCTUnwrap(TC.Project.activity(f, now: now, legacyChange: (text: legacy, leaves: nil)), name)
            let want = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(a.legTitle, want["legTitle"] as? String, name + ": legTitle")
            XCTAssertEqual(a.stopName, want["stopName"] as? String, name + ": stopName")
            XCTAssertEqual(a.arrival, TravelJSON.int(want["legTo"]), name + ": legTo")
            XCTAssertEqual(a.distanceText, want["distanceText"] as? String, name + ": distanceText")
            XCTAssertEqual(a.progress, TravelJSON.num(want["progress"]) ?? -1, accuracy: 1e-9, name + ": progress")
            XCTAssertEqual(a.isTrain, want["isTrain"] as? Bool, name + ": isTrain")
            XCTAssertEqual(a.next, want["nextStop"] as? String, name + ": nextStop")
            XCTAssertEqual(a.delay, TravelJSON.int(want["delay"]), name + ": delay")
            XCTAssertEqual(a.changeText, want["changeText"] as? String, name + ": changeText")
        }
    }

    /// The ride notification's title, parts, text, bar and chronometer.
    func test_notification() throws {
        for c in try cases("notification") {
            let name = c["name"] as? String ?? ""
            let (f, now) = try input(c, name)
            let n = try XCTUnwrap(TC.Project.notification(f, now: now), name)
            let want = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(n.title, want["title"] as? String, name + ": title")
            XCTAssertEqual(n.parts, TravelFiles.strings(want["parts"]), name + ": parts")
            XCTAssertEqual(n.text, want["text"] as? String, name + ": text")
            XCTAssertEqual(n.progress, TravelJSON.num(want["progress"]) ?? -1, accuracy: 1e-9, name + ": progress")
            XCTAssertEqual(n.chronometer, TravelJSON.int(want["chronometer"]), name + ": chronometer")
        }
    }

    /// Every surface shows the frame's arrival (INV-01) for every case's frame.
    func test_oneLegTime() throws {
        for s in Self.sections {
            for c in try cases(s) {
                let name = s + "/" + (c["name"] as? String ?? "")
                let i = try XCTUnwrap(c["in"] as? [String: Any], name + ": in")
                let f: TC.Frame = try TravelJSON.frameIn(try XCTUnwrap(i["frame"] as? [String: Any], name + ": frame"), name)
                let now: Double = TravelJSON.num(i["now"]) ?? Double(f.t)
                let x: TC.Project.Shown = TC.Project.shown(f, now: now)
                let want: Int? = f.ride?.arrival?.at
                XCTAssertEqual(x, TC.Project.Shown(dockRide: want, activity: want, notification: want, rideHero: want,
                                                   tab: want, friends: want, liveLink: want), name)
            }
        }
    }

    /// INV-01 at the surfaces themselves (S1b review: `shown` reads the projections, so `test_oneLegTime` cannot see a
    /// surface that takes its time elsewhere): the Live Activity's leg time and minutes late are the activity
    /// projection's, the dock row is the dockRide projection, the switch notice says the frame's arrival.
    func test_surfacesTakeTheProjection() throws {
        let tm = try TravelFiles.source("ios/App/TripManager.swift")
        let state = try XCTUnwrap(try SourceScan.body(tm, "private var state: TripAttributes\\.ContentState"))
        XCTAssertTrue(state.contains("let a: TC.Project.Activity? = travelActivity"), "state takes the activity projection")
        XCTAssertTrue(state.contains("arrive: a?.arrival"), "the Live Activity's leg time is the projection's arrival")
        let content = try XCTUnwrap(try SourceScan.body(tm, "private func activityContent\\("))
        XCTAssertTrue(content.contains("legTo: x.arrive"), "ContentState.legTo is the shown arrival")
        let act = try XCTUnwrap(try SourceScan.body(tm, "private var travelActivity\\b"))
        XCTAssertTrue(act.contains("TC.Project.activity(frame"), "travelActivity is the projection of the host's frame")
        XCTAssertTrue(act.contains("TravelHost.shared.frame"))
        let extras = try XCTUnwrap(try SourceScan.body(tm, "private var lockExtras\\b"))
        XCTAssertTrue(extras.contains("riding ? a?.delay : nil"), "the minutes late are the projection's")
        XCTAssertTrue(SourceScan.code(tm).contains("let when = frame.ride?.arrival.map"), "the switch notice's time is the frame's")
        let dock = try TravelFiles.source("ios/App/TripDockBar.swift")
        let row = try XCTUnwrap(try SourceScan.body(dock, "struct DockRide\\b"))
        XCTAssertTrue(row.contains("TC.Project.dockRide(travel.frame"), "the dock row is the dockRide projection")
    }

    // MARK: S1c

    /// The ride screen's hero: the frame's arrival, its label and the kicker.
    func test_rideHero() throws {
        let cs = try cases("rideHero")
        XCTAssertGreaterThanOrEqual(cs.count, 10)
        for c in cs {
            let name = c["name"] as? String ?? ""
            let (f, now) = try input(c, name)
            let h = try XCTUnwrap(TC.Project.rideHero(f, now: now), name)
            hero(name, c, arrival: h.arrival, label: h.label, kicker: h.kicker)
        }
    }

    /// The current tab: the same arrival, label and kicker (never its own "on time").
    func test_tab() throws {
        let cs = try cases("tab")
        XCTAssertGreaterThanOrEqual(cs.count, 10)
        for c in cs {
            let name = c["name"] as? String ?? ""
            let (f, _) = try input(c, name)
            let x = try XCTUnwrap(TC.Project.tab(f), name)
            hero(name, c, arrival: x.arrival, label: x.label, kicker: x.kicker)
        }
    }

    /// The live-bus sheet (live-11): the ride's own vehicle shows the hero; another its printed time, "on time" only
    /// when that time is live, else "timetable".
    func test_bus() throws {
        let cs = try cases("bus")
        XCTAssertGreaterThanOrEqual(cs.count, 5)
        for c in cs {
            let name = c["name"] as? String ?? ""
            let (f, now) = try input(c, name)
            let sh = try XCTUnwrap((c["in"] as? [String: Any])?["sheet"] as? [String: Any], name + ": sheet")
            let sheet = TC.Project.Sheet(key: sh["key"] as? String ?? "", at: TravelJSON.int(sh["at"]),
                                         live: sh["live"] as? Bool ?? false, delayMin: TravelJSON.int(sh["delayMin"]))
            let b = TC.Project.bus(f, now: now, sheet: sheet)
            hero(name, c, arrival: b.arrival, label: b.label, kicker: b.kicker)
        }
    }

    /// Friends, the leg you're on: your stop (none when not calling), the frame's arrival, and late only from a live
    /// time, or a last live or late one that is not 0.
    func test_friends() throws {
        try share("friends") { TC.Project.friends($0) }
    }

    /// The live link, the leg you're on: as friends.
    func test_liveLink() throws {
        try share("liveLink") { TC.Project.liveLink($0) }
    }

    private func share(_ section: String, _ fn: (TC.Frame) -> TC.Project.Share?) throws {
        let cs = try cases(section)
        XCTAssertGreaterThanOrEqual(cs.count, 10)
        for c in cs {
            let name = section + "/" + (c["name"] as? String ?? "")
            let i = try XCTUnwrap(c["in"] as? [String: Any], name + ": in")
            let f: TC.Frame = try TravelJSON.frameIn(try XCTUnwrap(i["frame"] as? [String: Any], name + ": frame"), name)
            let x = try XCTUnwrap(fn(f), name)
            let want = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(x.to, want["to"] as? String, name + ": to")
            XCTAssertEqual(x.eta, TravelJSON.int(want["eta"]), name + ": eta")
            XCTAssertEqual(x.late, TravelJSON.int(want["late"]), name + ": late")
            // the live link's page: "on time" (0) only from a live time
            if x.pageLate == 0 { XCTAssertEqual(f.ride?.arrival?.source, .live, name + ": page on time only live") }
        }
    }

    private func hero(_ name: String, _ c: [String: Any], arrival: Int?, label: String?, kicker: String?) {
        let want = c["want"] as? [String: Any] ?? [:]
        XCTAssertEqual(arrival, TravelJSON.int(want["arrival"]), name + ": arrival")
        XCTAssertEqual(label, want["label"] as? String, name + ": label")
        XCTAssertEqual(kicker, want["kicker"] as? String, name + ": kicker")
    }

    private func input(_ c: [String: Any], _ name: String) throws -> (TC.Frame, Double) {
        let i = try XCTUnwrap(c["in"] as? [String: Any], name + ": in")
        let f: TC.Frame = try TravelJSON.frameIn(try XCTUnwrap(i["frame"] as? [String: Any], name + ": frame"), name)
        let now: Double = try XCTUnwrap(TravelJSON.num(i["now"]), name + ": now")
        return (f, now)
    }

    private func cases(_ section: String) throws -> [[String: Any]] {
        try XCTUnwrap(v[section] as? [[String: Any]], "section " + section)
    }
}
