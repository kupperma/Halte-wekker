import XCTest

/// PROBE ONLY (never merged): Friends, before and after overhaul 3.4.
final class ProbeShots: XCTestCase {
    let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let base = ["-probeReady", "YES", "-share.asked.v1", "YES", "-probeFriends", "YES"]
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
            if i < swipes { app.swipeUp(); Thread.sleep(forTimeInterval: 1) }
        }
        NSLog("PROBE not found \(p)")
        return nil
    }
    func lbl(_ s: String) -> NSPredicate { NSPredicate(format: "label == %@", s) }
    func has(_ s: String) -> NSPredicate { NSPredicate(format: "label CONTAINS %@", s) }
    func begins(_ s: String) -> NSPredicate { NSPredicate(format: "label BEGINSWITH %@", s) }
    func tab(_ app: XCUIApplication, _ name: String) {
        let b = app.tabBars.buttons[name]
        if b.exists { b.tap() } else { NSLog("PROBE no tab \(name)") }
    }

    func test9Friends() {
        for (variant, extra) in [("light", [String]()), ("dark", ["-probeDark", "YES"]),
                                 ("big", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])] {
            let a = run(extra); settle(40)
            shot("f0-trips-\(variant)")
            tab(a, "Friends"); settle(6)
            shot("f1-friends-\(variant)")
            if variant == "light" { dump("f1-tree", a) }
            a.swipeUp(); Thread.sleep(forTimeInterval: 1); shot("f1b-friends-\(variant)")
            a.swipeDown(); a.swipeDown(); Thread.sleep(forTimeInterval: 1)
            if let f = find(a, begins("Test friend"), swipes: 2) { f.tap() }
            settle(6); shot("f2-friend-\(variant)")
            if variant == "light" { dump("f2-tree", a) }
            a.swipeUp(); Thread.sleep(forTimeInterval: 1); shot("f2b-friend-\(variant)")
            a.swipeDown(); a.swipeDown(); Thread.sleep(forTimeInterval: 1)
            // the chat: the part (after) or the round chat button (before)
            if let c = find(a, begins("Chat, "), swipes: 0) ?? find(a, begins("Message Test friend"), swipes: 0) { c.tap() }
            settle(5); shot("f3-chat-\(variant)")
            if variant == "light" { dump("f3-tree", a) }
            // the timetable: the part (after); before: back to the page, then Compare
            if let t = find(a, begins("Timetable, "), swipes: 0) { t.tap() } else {
                a.navigationBars.buttons.element(boundBy: 0).tap(); settle(2)
                if let c = find(a, lbl("Compare"), swipes: 2) { c.tap() }
            }
            settle(8); shot("f4-timetable-\(variant)")
            if let m = find(a, lbl("Meet halfway"), swipes: 3) { m.tap(); settle(4); shot("f5-meet-\(variant)") }
            a.swipeDown(); settle(2)
            tab(a, "Trips"); settle(6); shot("f6-trips-faces-\(variant)")
        }
    }
}
