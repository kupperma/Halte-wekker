import XCTest

/// PROBE ONLY (never merged): the plan-time and trip-dock shots in the simulator.
final class ProbeShots: XCTestCase {
    let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let base = ["-probeReady", "YES", "-share.asked.v1", "YES", "-ui.homeStyle", "nextTrip"]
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
            if b.exists && b.isHittable { b.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        }
    }
    func settle(_ s: Int) { Thread.sleep(forTimeInterval: Double(s)) }
    func settleAllowing(_ s: Int) { for _ in 0..<s { allow(); Thread.sleep(forTimeInterval: 1) } }

    @discardableResult
    func run(_ args: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.terminate()
        app.launchArguments = base + args
        app.launch()
        return app
    }

    func testPlantime() {
        // warm up (first launch: permissions, the map's tiles)
        run([]); settleAllowing(15)
        let p = run(["-probeOpen", "plan"]); settle(10); shot("1-plan-fastest-picked")
        dump("plan-tree", p)
        // tap the second card (07:3x, the 305): it becomes the pick
        let second = p.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Option'")).firstMatch
        if second.exists && second.isHittable { second.tap() } else {
            p.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.55)).tap()
        }
        settle(3); shot("2-plan-tapped-second-card")
        run(["-probeOpen", "planPick"]); settle(12); shot("3-plan-pick-0734")
        run(["-probeOpen", "planLater"]); settle(13); shot("4-plan-other-time-picked")
        run(["-probeOpen", "dock"]); settle(12); shot("5-dock-over-home")
        run(["-probeOpen", "dockFriends"]); settle(14); shot("6-dock-over-friends")
        run(["-probeOpen", "dockExpand"]); settle(12); shot("7-dock-expanded")
        let r = run(["-probeOpen", "dockRide"]); settle(10); shot("8a-dock-before-boarding")
        settle(8); shot("8b-ride-after-boarding")
        dump("ride-tree", r)
        run(["-probeOpen", "standing"]); settle(10); shot("10-dock-standing-yes-no")
        let lo = run(["-probeOpen", "lookOff"]); settle(10); shot("11a-dock-looking-in-background")
        _ = lo
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton")); Thread.sleep(forTimeInterval: 2)
        XCUIDevice.shared.press(.home); Thread.sleep(forTimeInterval: 3); shot("11b-lock-screen-looking-live-activity")
        let rt = run(["-probeOpen", "rideTabs"]); settle(10); shot("12a-ride-full")
        let small = rt.buttons["Make the ride smaller"]
        if small.exists { small.tap() }
        settle(4); shot("12b-ride-small-tabs-reachable")
        run(["-probeOpen", "busyRide"]); settle(14); shot("13-busy-ask-over-the-ride")
        run(["-probeOpen", "dock", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]); settle(12); shot("14-dock-big-text")
        run(["-probeOpen", "trainForm"]); settle(10); shot("9a-train-time-before")
        run(["-probeOpen", "trainDock"]); settle(12); shot("9b-train-time-docked")
    }
}
