import XCTest

/// PROBE ONLY (never merged): walks the app's screens in the simulator and saves screenshots.
final class ProbeShots: XCTestCase {
    let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let base = ["-probeReady", "YES", "-share.asked.v1", "YES"]
    var out: String { (ProcessInfo.processInfo.environment["SIMULATOR_HOST_HOME"].map { $0 + "/probe-shots" }) ?? "/tmp/probe-shots" }

    override func setUp() { continueAfterFailure = true }

    func shot(_ name: String) {
        let s = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: s); a.name = name; a.lifetime = .keepAlways; add(a)
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        try? s.pngRepresentation.write(to: URL(fileURLWithPath: out + "/" + name + ".png"))
        NSLog("PROBE shot \(name)")
    }
    func dump(_ name: String, _ e: XCUIElement) {
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        try? e.debugDescription.write(toFile: out + "/" + name + ".txt", atomically: true, encoding: .utf8)
    }
    func allow() {
        for l in ["Allow", "Allow While Using App", "Always Allow", "Change to Always Allow", "OK", "Allow Full Access"] {
            let b = sb.alerts.buttons[l]
            if b.exists { b.tap() }
        }
    }
    func settle(_ s: Int) { for _ in 0..<s { allow(); Thread.sleep(forTimeInterval: 1) } }

    @discardableResult
    func run(_ args: [String], ready: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.terminate()
        app.launchArguments = (ready ? base : ["-share.asked.v1", "YES"]) + args
        app.launch()
        return app
    }
    func tapText(_ app: XCUIElement, _ t: String) -> Bool {
        for q in [app.buttons[t], app.staticTexts[t], app.cells[t], app.otherElements[t]] where q.exists {
            if q.isHittable { q.tap(); return true }
        }
        let p = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", t)).firstMatch
        if p.exists && p.isHittable { p.tap(); return true }
        return false
    }
    func back(_ app: XCUIApplication) {
        let b = app.navigationBars.buttons.element(boundBy: 0)
        if b.exists && b.isHittable { b.tap() }
        Thread.sleep(forTimeInterval: 1.5)
    }

    /// The in-app screens, in light, dark and big text.
    func test1Screens() {
        // first run: the welcome of a new install
        run([], ready: false); settle(10); shot("setup-0-welcome-fresh")
        // the setup again (filled in), each step
        for n in 1...7 { let a = run(["-probeOpen", "setup", "-probeStep", "\(n)"]); settle(9); shot("setup-\(n)"); a.swipeUp(); Thread.sleep(forTimeInterval: 1); shot("setup-\(n)-b") }

        let opens = ["home", "fastest", "fastestSchool", "plan", "day", "week", "wear", "friends", "demo", "year", "addPlace"]
        for (variant, extra) in [("light", [String]()), ("dark", ["-probeDark", "YES"]),
                                 ("big", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])] {
            for o in opens {
                if variant != "light" && ["demo", "year", "addPlace", "day"].contains(o) { continue }
                let a = run(["-probeOpen", o] + extra); settle(o == "home" ? 16 : 14); shot("\(o)-\(variant)")
                if ["fastest", "fastestSchool", "wear", "week", "friends", "plan"].contains(o) {
                    a.swipeUp(); Thread.sleep(forTimeInterval: 2); shot("\(o)-\(variant)-b")
                }
                if o == "home" && variant == "light" { dump("home-tree", a) }
                if o == "fastest" && variant == "light" { dump("fastest-tree", a) }
            }
            // Nearby with made-up ways (the earlier probe's data)
            for (n, args) in [("nearby-home", [String]()), ("nearby-wholetrip", ["-probePick=oprit", "-probeWhole"]),
                              ("nearby-why", ["-probePick=bolkenplein", "-probeWhy"]), ("nearby-school", ["-probeSchool"]),
                              ("nearby-school-wholetrip", ["-probeSchool", "-probePick=bolkenplein", "-probeWhole"])] {
                if variant != "light" && n != "nearby-home" && n != "nearby-school-wholetrip" { continue }
                run(["-probeNearby"] + args + extra); settle(12); shot("\(n)-\(variant)")
            }
            // Settings and each topic
            let s = run(["-probeOpen", "settings"] + extra); settle(10); shot("settings-\(variant)")
            if variant == "light" { dump("settings-tree", s) }
            let topics = variant == "light"
                ? ["Trips & alarm", "Your places", "School & mornings", "Friends", "Map & home", "Notifications", "Battery & data", "Help improve", "Advanced"]
                : ["Trips & alarm"]
            for t in topics {
                if tapText(s, t) {
                    Thread.sleep(forTimeInterval: 2.5); shot("settings-\(t.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "&", with: "-"))-\(variant)")
                    s.swipeUp(); Thread.sleep(forTimeInterval: 1); shot("settings-\(t.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "&", with: "-"))-\(variant)-b")
                    if t == "Trips & alarm" { s.swipeUp(); Thread.sleep(forTimeInterval: 1); shot("settings-Trips-alarm-\(variant)-c") }
                    back(s)
                } else { NSLog("PROBE no topic \(t)") }
            }
        }
    }

    /// The pretend trips: Fastest trip with pretend buses, then the pretend ride with the Live Activity, the Dynamic
    /// Island, the lock screen and the alarm.
    func test2Ride() {
        let g = run(["-probeOpen", "gofull"]); settle(8); shot("gofull-0")
        for i in 1...6 { settle(12); shot("gofull-\(i)") }
        dump("gofull-tree", g)
        g.terminate()

        let a = run(["-probeOpen", "ride"]); settle(10); shot("ride-0")
        settle(8); shot("ride-1"); a.swipeUp(); Thread.sleep(forTimeInterval: 1); shot("ride-1b"); a.swipeDown()
        dump("ride-tree", a)
        XCUIDevice.shared.press(.home); Thread.sleep(forTimeInterval: 3); shot("island-compact")
        sb.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.03)).press(forDuration: 1.2)
        Thread.sleep(forTimeInterval: 2); shot("island-expanded")
        XCUIDevice.shared.press(.home); Thread.sleep(forTimeInterval: 1)
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton")); Thread.sleep(forTimeInterval: 2)
        XCUIDevice.shared.press(.home); Thread.sleep(forTimeInterval: 2); shot("lock-1")
        for i in 2...9 { Thread.sleep(forTimeInterval: 15); shot("lock-\(i)") }
        dump("lock-tree", sb)
        a.activate(); settle(4); shot("ride-after-lock")
        settle(10); shot("ride-end")
    }

    /// The widgets on the home screen, in the default, dark, tinted and clear looks (best effort: Springboard's labels).
    func test3Widgets() {
        if ProcessInfo.processInfo.environment["PROBE_WIDGETS_ONLY"] != nil || true {
            let a = run([]); settle(15); a.terminate()
        }
        XCUIDevice.shared.press(.home); Thread.sleep(forTimeInterval: 2)
        sb.swipeLeft(); Thread.sleep(forTimeInterval: 1)
        func edit() {
            sb.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)).press(forDuration: 2.0)
            Thread.sleep(forTimeInterval: 2)
        }
        for page in 0..<4 {
            edit(); shot("w-edit-\(page)"); if page == 0 { dump("w-edit-tree", sb) }
            if sb.buttons["Edit"].exists { sb.buttons["Edit"].tap(); Thread.sleep(forTimeInterval: 1.5); shot("w-editmenu-\(page)") ; if page == 0 { dump("w-editmenu-tree", sb) } }
            for l in ["Add Widget", "Add widget", "Widgets"] where sb.buttons[l].exists { sb.buttons[l].tap(); break }
            Thread.sleep(forTimeInterval: 2); shot("w-gallery-\(page)"); if page == 0 { dump("w-gallery-tree", sb) }
            let f = sb.searchFields.firstMatch
            if f.exists { f.tap(); f.typeText("Haltewekker"); Thread.sleep(forTimeInterval: 2) }
            let hit = sb.cells.containing(NSPredicate(format: "label CONTAINS[c] 'Haltewekker'")).firstMatch
            let hit2 = sb.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Haltewekker'")).firstMatch
            if hit.exists { hit.tap() } else if hit2.exists { hit2.tap() } else { sb.staticTexts["Haltewekker"].firstMatch.tap() }
            Thread.sleep(forTimeInterval: 2.5); shot("w-pick-\(page)"); if page == 0 { dump("w-pick-tree", sb) }
            for _ in 0..<page { sb.swipeLeft(); Thread.sleep(forTimeInterval: 1.2) }
            shot("w-pick-\(page)-paged")
            let add = sb.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Add Widget'")).firstMatch
            if add.exists { add.tap() }
            Thread.sleep(forTimeInterval: 2)
            if sb.buttons["Done"].exists { sb.buttons["Done"].tap() } else { XCUIDevice.shared.press(.home) }
            Thread.sleep(forTimeInterval: 2)
        }
        XCUIDevice.shared.press(.home); Thread.sleep(forTimeInterval: 2); sb.swipeLeft(); Thread.sleep(forTimeInterval: 2)
        settle(60); shot("widgets-default")
        for look in ["Dark", "Tinted", "Clear", "Light"] {
            edit()
            if sb.buttons["Edit"].exists { sb.buttons["Edit"].tap(); Thread.sleep(forTimeInterval: 1.5) }
            for l in ["Customize", "Customise"] where sb.buttons[l].exists { sb.buttons[l].tap(); break }
            Thread.sleep(forTimeInterval: 2); if look == "Dark" { dump("w-customize-tree", sb); shot("w-customize") }
            let b = sb.buttons.matching(NSPredicate(format: "label ==[c] %@", look)).firstMatch
            if b.exists { b.tap() } else { sb.staticTexts[look].firstMatch.tap() }
            Thread.sleep(forTimeInterval: 2); shot("w-customize-\(look)")
            sb.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap(); Thread.sleep(forTimeInterval: 1)
            if sb.buttons["Done"].exists { sb.buttons["Done"].tap() } else { XCUIDevice.shared.press(.home) }
            Thread.sleep(forTimeInterval: 2)
            XCUIDevice.shared.press(.home); Thread.sleep(forTimeInterval: 2); sb.swipeLeft(); Thread.sleep(forTimeInterval: 8)
            shot("widgets-\(look.lowercased())")
        }
    }

    /// OVERHAUL PROBE: the deep flows, one tap at a time, in light, dark and big text.
    func tapAny(_ app: XCUIApplication, _ ts: [String]) -> Bool { for t in ts where tapText(app, t) { return true }; return false }
    func close(_ app: XCUIApplication) {
        for l in ["Cancel", "Close", "Done"] { let b = app.buttons[l]; if b.exists && b.isHittable { b.tap(); Thread.sleep(forTimeInterval: 1.5); return } }
        app.swipeDown(velocity: .fast); Thread.sleep(forTimeInterval: 1.5)
    }
    func test4Deep() {
        let variants: [(String, [String])] = [("light", []), ("dark", ["-probeDark", "YES"]),
                                              ("big", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])]
        for (v, extra) in variants {
            // Plan › More ways › each
            var a = run(["-probeOpen", "plan"] + extra); settle(12); shot("d-plan-\(v)")
            for (name, labels) in [("traintime", ["Friend’s train", "Friend's train", "Plan by train time", "Your friend"]), ("bethere", ["Be there by"]),
                                   ("route", ["My route"]), ("wakestop", ["Wake me at a stop"])] {
                if tapAny(a, labels) {
                    Thread.sleep(forTimeInterval: 3); shot("d-plan-\(name)-\(v)")
                    a.swipeUp(); Thread.sleep(forTimeInterval: 1); shot("d-plan-\(name)-\(v)-b")
                    if name == "traintime" { dump("d-traintime-tree-\(v)", a) }
                    close(a); if name == "traintime" { close(a) }
                } else { NSLog("PROBE no \(name)") }
            }
            // Plan › Where to? › Breda › the ways › Go (Fastest trip)
            a = run(["-probeOpen", "plan"] + extra); settle(10)
            if tapAny(a, ["Where to?", "To"]) {
                Thread.sleep(forTimeInterval: 2); shot("d-plan-whereto-\(v)")
                let f = a.searchFields.firstMatch.exists ? a.searchFields.firstMatch : a.textFields.firstMatch
                if f.exists { f.tap(); f.typeText("Breda"); Thread.sleep(forTimeInterval: 5); shot("d-plan-whereto-typed-\(v)") }
                let hit = a.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Breda'")).element(boundBy: 0)
                if hit.exists && hit.isHittable { hit.tap(); settle(14); shot("d-plan-ways-\(v)"); dump("d-plan-ways-tree-\(v)", a) }
                if tapAny(a, ["Go · "]) { settle(14); shot("d-plan-go-fastest-\(v)"); a.swipeUp(); Thread.sleep(forTimeInterval: 1); shot("d-plan-go-fastest-\(v)-b") }
            }
            // Fastest trip (pretend buses) › Walk there, Its route
            a = run(["-probeOpen", "gofull"] + extra); settle(20); shot("d-gofull-\(v)")
            if tapAny(a, ["Your trip and other times"]) { Thread.sleep(forTimeInterval: 2); shot("d-gofull-cards-\(v)") }
            if tapAny(a, ["Walk there"]) { settle(5); shot("d-walkthere-\(v)"); close(a) }
            if tapAny(a, ["Its route"]) { settle(6); shot("d-itsroute-\(v)"); close(a) }
            dump("d-gofull-tree-\(v)", a)
            // Nearby › a stop › Whole trip › Go
            a = run(["-probeNearby", "-probePick=bolkenplein", "-probeWhole"] + extra); settle(12); shot("d-stop-whole-\(v)")
            if tapAny(a, ["Go · "]) { settle(5); shot("d-stop-go-\(v)") }
            // Home map: search, a stop's sheet, a station, Wake me at a stop
            for o in ["search", "stop", "station", "wakeAt"] {
                a = run(["-probeOpen", o] + extra); settle(14); shot("d-\(o)-\(v)")
                a.swipeUp(); Thread.sleep(forTimeInterval: 1.5); shot("d-\(o)-\(v)-b")
                if o == "stop" { dump("d-stop-tree-\(v)", a) }
            }
            // Friends › backup code
            a = run(["-probeOpen", "friends"] + extra); settle(12)
            if tapAny(a, ["I have a backup code"]) { Thread.sleep(forTimeInterval: 2); shot("d-friends-backup-\(v)"); close(a) }
            // Settings subpages, two levels down
            let s = run(["-probeOpen", "settings"] + extra); settle(10)
            for (topic, subs) in [("Trips & alarm", ["Before you nap", "Leaderboard", "How steady are they now?"]), ("Your places", ["Home", "BUas"]),
                                  ("Battery & data", ["Battery and data use"]), ("Advanced", ["Your year in travel"]), ("Your school and home", [String]())] {
                guard tapText(s, topic) else { NSLog("PROBE no topic \(topic)"); continue }
                Thread.sleep(forTimeInterval: 2.5)
                if subs.isEmpty { shot("d-set-\(topic.prefix(8).replacingOccurrences(of: " ", with: ""))-\(v)") }
                for sub in subs {
                    for _ in 0..<4 where !(s.buttons[sub].exists && s.buttons[sub].isHittable) && !(s.staticTexts[sub].exists && s.staticTexts[sub].isHittable) { s.swipeUp(); Thread.sleep(forTimeInterval: 0.8) }
                    if tapText(s, sub) {
                        Thread.sleep(forTimeInterval: 3); shot("d-set-\(sub.prefix(10).replacingOccurrences(of: " ", with: ""))-\(v)")
                        if sub.hasPrefix("How steady") { close(s) } else { back(s) }
                    }
                }
                back(s)
            }
        }
    }

    /// OVERHAUL PROBE: the trip dock (0.43.5) over the home, Friends, Settings and What to wear.
    func test5Dock() {
        for (v, extra) in [("light", [String]()), ("dark", ["-probeDark", "YES"]),
                           ("big", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])] {
            for o in ["dock", "dockFriends", "dockSettings", "dockWear"] {
                let a = run(["-probeOpen", o] + extra); settle(22); shot("k-\(o)-\(v)")
                if o == "dock" {
                    dump("k-dock-tree-\(v)", a)
                    for _ in 0..<3 { settle(10); shot("k-dock-\(v)-later") }
                    if tapAny(a, ["I’m on it"]) { settle(8); shot("k-dock-onit-\(v)") }
                }
            }
        }
    }

    /// DOCK2 PROBE: the dock over the home and the sheets, Fastest trip, the ride made smaller.
    func test6Dock2() {
        for (v, extra) in [("light", [String]()), ("dark", ["-probeDark", "YES"]),
                           ("big", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])] {
            for o in ["dock", "dockFriends", "dockSettings", "dockWear", "fastest"] {
                let a = run(["-probeOpen", o] + extra); settle(22); shot("q-\(o)-\(v)")
                if o == "dock" {
                    dump("q-dock-tree-\(v)", a)
                    if tapAny(a, ["Settings"]) { settle(4); shot("q-dock-tapsettings-\(v)"); close(a) }
                    if tapAny(a, ["Friends"]) { settle(5); shot("q-dock-tapfriends-\(v)") }
                }
            }
            let r = run(["-probeOpen", "ride"] + extra); settle(10); shot("q-ride-\(v)")
            if tapAny(r, ["Make the ride smaller", "Home"]) { settle(5); shot("q-ridesmall-\(v)"); dump("q-ridesmall-tree-\(v)", r) }
            if tapAny(r, ["Settings"]) { settle(4); shot("q-ridesmall-settings-\(v)") }
        }
    }

    func tab(_ a: XCUIApplication, _ name: String) -> Bool {
        let b = a.tabBars.buttons[name]
        if b.exists && b.isHittable { b.tap(); return true }
        return tapText(a, name)
    }

    /// (3.0) The three tabs with the dock over each, during a ride too.
    func test7Tabs() {
        for (v, extra) in [("light", [String]()), ("dark", ["-probeDark", "YES"]),
                           ("big", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])] {
            let a = run(["-probeOpen", "dock"] + extra); settle(22); shot("t-dock-trips-\(v)")
            if v == "light" { dump("t-dock-tree-\(v)", a) }
            if tab(a, "Friends") { settle(5); shot("t-dock-friends-\(v)") }
            if tab(a, "You") { settle(4); shot("t-dock-you-\(v)")
                a.swipeUp(); Thread.sleep(forTimeInterval: 1.5); shot("t-dock-you-b-\(v)")
                if tapAny(a, ["What to wear"]) { settle(5); shot("t-dock-you-wear-\(v)"); close(a) }
                if tapAny(a, ["Trips & alarm", "Trips and alarm", "Alarm"]) { settle(3); shot("t-dock-you-topic-\(v)") }
                if tab(a, "You") { settle(2); shot("t-dock-you-again-\(v)") }
            }
            if tab(a, "Trips") { settle(4); shot("t-dock-trips-back-\(v)") }
            let r = run(["-probeOpen", "ride"] + extra); settle(10); shot("t-ride-\(v)")
            if tapAny(r, ["Make the ride smaller", "Home"]) { settle(5); shot("t-ridesmall-trips-\(v)")
                if v == "light" { dump("t-ridesmall-tree", r) }
                if tab(r, "You") { settle(4); shot("t-ridesmall-you-\(v)") }
                if tab(r, "Friends") { settle(4); shot("t-ridesmall-friends-\(v)") }
            }
            run(["-probeOpen", "home"] + extra); settle(16); shot("t-home-\(v)")
        }
    }
}
