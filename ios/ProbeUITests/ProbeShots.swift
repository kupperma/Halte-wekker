import XCTest

/// PROBE ONLY (never merged): the You tab, before and after overhaul 3.5.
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

    func back(_ a: XCUIApplication) {
        let b = a.navigationBars.buttons.element(boundBy: 0)
        if b.exists && b.isHittable { b.tap() } else { a.swipeDown() }
        settle(2)
    }

    func test10You() {
        for (variant, extra) in [("light", [String]()), ("dark", ["-probeDark", "YES"]),
                                 ("big", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])] {
            let a = run(extra); settle(30)
            tab(a, "You"); settle(4)
            shot("y1-you-\(variant)")
            if variant == "light" { dump("y1-tree", a) }
            a.swipeUp(); Thread.sleep(forTimeInterval: 1); shot("y1b-you-\(variant)")
            a.swipeUp(); Thread.sleep(forTimeInterval: 1); shot("y1c-you-\(variant)")
            tab(a, "You"); tab(a, "You"); settle(2)
            // a You row: a page now (before: a sheet)
            if let w = find(a, begins("What to wear"), swipes: 1) { w.tap(); settle(5); shot("y2-wear-\(variant)"); back(a) }
            tab(a, "You"); settle(1)
            if let w = find(a, begins("Your week"), swipes: 1) { w.tap(); settle(5); shot("y3-week-\(variant)"); back(a) }
            tab(a, "You"); settle(1)
            // Leaderboard: a row of You (after); before, in Trips & alarm
            if let l = find(a, begins("Leaderboard"), swipes: 2) { l.tap() } else if let t = find(a, begins("Trips & alarm"), swipes: 2) {
                t.tap(); settle(2)
                if let l = find(a, begins("Leaderboard"), swipes: 8) { l.tap() }
            }
            settle(4); shot("y4-leaderboard-\(variant)"); back(a)
            tab(a, "You"); tab(a, "You"); settle(1)
            if let n = find(a, begins("Before you nap"), swipes: 2) { n.tap() } else if let t = find(a, begins("Trips & alarm"), swipes: 2) {
                t.tap(); settle(2)
                if let l = find(a, begins("Before you nap"), swipes: 8) { l.tap() }
            }
            settle(3); shot("y5-tips-\(variant)")
            tab(a, "You"); tab(a, "You"); settle(1)
            if let t = find(a, begins("Trips & alarm"), swipes: 2) { t.tap(); settle(3); shot("y6-trips-\(variant)")
                for _ in 0..<7 { a.swipeUp() }; Thread.sleep(forTimeInterval: 1); shot("y6b-trips-end-\(variant)") }
            tab(a, "You"); tab(a, "You"); settle(1)
            let f = a.searchFields.firstMatch
            if f.exists { f.tap(); f.typeText("leader"); settle(2); shot("y7-search-\(variant)") }
        }
    }
}

