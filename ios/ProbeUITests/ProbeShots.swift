import XCTest

/// PROBE ONLY (never merged): the same screens as the Android probe, for the Android look comparison.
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
    func allow() {
        for l in ["Allow", "Allow While Using App", "Always Allow", "Change to Always Allow", "OK", "Allow Full Access"] {
            let b = sb.alerts.buttons[l]
            if b.exists {
                let f = b.frame
                if f.width > 0 { sb.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.midX, dy: f.midY)).tap() }
            }
        }
    }
    func settle(_ s: Int) { for _ in 0..<s { allow(); Thread.sleep(forTimeInterval: 1) } }
    @discardableResult func run(_ args: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.terminate()
        app.launchArguments = base + args
        app.launch()
        return app
    }
    func find(_ app: XCUIApplication, _ p: NSPredicate, swipes: Int = 3) -> XCUIElement? {
        for i in 0...swipes {
            let all = app.buttons.matching(p).allElementsBoundByIndex.filter { $0.exists && $0.isHittable }
            if let e = all.first { return e }
            let o = app.otherElements.matching(p).allElementsBoundByIndex.filter { $0.exists && $0.isHittable }
            if let e = o.first { return e }
            let t = app.staticTexts.matching(p).allElementsBoundByIndex.filter { $0.exists && $0.isHittable }
            if let e = t.first { return e }
            if i < swipes { app.swipeUp(); Thread.sleep(forTimeInterval: 1) }
        }
        NSLog("PROBE not found \(p)")
        return nil
    }
    func begins(_ s: String) -> NSPredicate { NSPredicate(format: "label BEGINSWITH %@", s) }

    func test1Look() {
        for (v, extra) in [("light", [String]()), ("dark", ["-probeDark", "YES"]),
                           ("big", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])] {
            var a = run(["-probeOpen", "setup"] + extra); settle(10); shot("setup-\(v)")
            a.swipeUp(); Thread.sleep(forTimeInterval: 1); shot("setup-b-\(v)")
            a = run(extra); settle(18); shot("home-\(v)")
            a.swipeUp(); settle(2); shot("home-up-\(v)")
            for o in ["stop", "plan", "search", "dock", "ride", "change"] {
                a = run(["-probeOpen", o] + extra); settle(o == "dock" ? 22 : 15); shot("\(o)-\(v)")
                if o == "stop" || o == "plan" || o == "ride" { a.swipeUp(); settle(2); shot("\(o)-up-\(v)") }
                if o == "ride" || o == "change" { a.terminate() }
            }
            a = run(["-probeOpen", "you"] + extra); settle(12); shot("you-\(v)")
            a.swipeUp(); Thread.sleep(forTimeInterval: 1); shot("you-up-\(v)")
            a.swipeUp(); Thread.sleep(forTimeInterval: 1); shot("you-up2-\(v)")
            for p in ["wear", "day", "week", "year", "leaderboard", "tips", "topic:trips", "topic:places", "topic:school", "topic:friends",
                      "topic:map", "topic:notifications", "topic:battery", "topic:share", "topic:advanced"] {
                if v == "big" && !["wear", "topic:trips", "topic:map"].contains(p) { continue }
                let n = p.replacingOccurrences(of: "topic:", with: "t-")
                a = run(["-probeOpen", "you:" + p] + extra); settle(12); shot("you-\(n)-\(v)")
                a.swipeUp(); Thread.sleep(forTimeInterval: 1); shot("you-\(n)-up-\(v)")
            }
            a = run(["-probeOpen", "friends", "-probeFriends", "YES"] + extra); settle(30); shot("friends-\(v)")
            if let f = find(a, begins("Test friend"), swipes: 2) { f.tap(); settle(6); shot("friend-\(v)")
                a.swipeUp(); settle(2); shot("friend-up-\(v)")
                for tab in ["Chat", "Trips", "Timetable"] {
                    let b = a.buttons[tab]
                    if b.exists && b.isHittable { b.tap(); settle(5); shot("friend-\(tab.lowercased())-\(v)") }
                }
            }
        }
    }

    func test2Results() {
        for (v, extra) in [("light", [String]()), ("dark", ["-probeDark", "YES"]),
                           ("big", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])] {
            let a = run(["-probeOpen", "plan"] + extra); settle(25); shot("plan-\(v)")
            // drag the chart left (later), then a row
            let w = a.windows.firstMatch
            let from = w.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5))
            let to = w.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5))
            from.press(forDuration: 0.05, thenDragTo: to); settle(4); shot("plan-later-\(v)")
            w.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.47)).tap(); settle(3); shot("plan-tap-\(v)")
        }
    }

    func test3Dock() {
        for (v, extra) in [("light", [String]()), ("dark", ["-probeDark", "YES"]),
                           ("big", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]),
                           ("xxl", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryExtraExtraLarge"])] {
            let a = run(["-probeOpen", "dock"] + extra); settle(24); shot("dock-\(v)")
            settle(20); shot("dock-later-\(v)")
            let w = a.windows.firstMatch
            w.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.80)).press(forDuration: 0.05, thenDragTo: w.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)))
            settle(3); shot("dock-medium-\(v)")
            w.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62)).press(forDuration: 0.05, thenDragTo: w.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)))
            settle(3); shot("dock-large-\(v)")
            w.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)).press(forDuration: 0.05, thenDragTo: w.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)))
            settle(2); shot("dock-large-end-\(v)")
            w.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)).press(forDuration: 0.05, thenDragTo: w.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)))
            settle(2); shot("dock-large-end2-\(v)")
            let b = run(["-probeOpen", "dock"] + extra); settle(24)
            let more = b.buttons["More"]
            if more.exists && more.isHittable { more.tap(); settle(2); shot("dock-more-\(v)") }
        }
    }

    /// T2: the chosen trip page, the dock opened all the way: its steps open, another time.
    func test4Chosen() {
        for (v, extra) in [("light", [String]()), ("dark", ["-probeDark", "YES"]),
                           ("big", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])] {
            let a = run(["-probeOpen", "dock"] + extra); settle(24); shot("1-dock-\(v)")
            let w = a.windows.firstMatch
            w.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.80)).press(forDuration: 0.05, thenDragTo: w.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)))
            settle(3); shot("2-medium-\(v)")
            w.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62)).press(forDuration: 0.05, thenDragTo: w.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)))
            settle(4); shot("3-large-\(v)")
            if let s = find(a, NSPredicate(format: "label ENDSWITH %@ OR label ENDSWITH %@", "steps", "step"), swipes: 2) {
                s.tap(); settle(2); shot("4-steps-\(v)")
                a.swipeUp(); settle(1); shot("5-steps-up-\(v)")
                a.swipeDown(); settle(1)
            }
            let times = a.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "Leave ", ", there ")).allElementsBoundByIndex.filter { $0.exists && $0.isHittable }
            if times.count > 1 { times[times.count - 1].tap(); settle(2); shot("6-swapped-\(v)") }
        }
    }
}
