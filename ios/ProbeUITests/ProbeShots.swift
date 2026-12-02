import XCTest

/// PROBE ONLY (never merged): Fastest trip, before and after overhaul 3.2.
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
                let f = b.frame          // (it can go between the look and the tap: tap where it was)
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
    /// The dock's main button: "07:12 → 08:58 …" or "Finding your trip…".
    func dock(_ app: XCUIApplication) -> XCUIElement {
        let p = NSPredicate(format: "(label CONTAINS %@ OR label BEGINSWITH %@) AND NOT (label BEGINSWITH %@)", "→", "Finding your trip", "Leave")
        let all = app.buttons.matching(p).allElementsBoundByIndex
        // the lowest one on screen is the dock
        return all.filter { $0.isHittable }.max { $0.frame.minY < $1.frame.minY } ?? app.buttons.matching(p).firstMatch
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

    func test9Nearby() {
        for (variant, extra) in [("light", [String]()), ("dark", ["-probeDark", "YES"]),
                                 ("big", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])] {
            // the Trips tab's own way in (after only)
            let h = run(["-probeOpen", "home"] + extra); settle(14); shot("n0-home-\(variant)")
            if let s = find(h, lbl("Stops around you"), swipes: 0) { s.tap(); settle(14); shot("n0b-home-stops-\(variant)") }
            let a = run(["-probeOpen", "goDock"] + extra); settle(22)
            let d = dock(a)
            if d.exists && d.isHittable { d.tap() } else { NSLog("PROBE no dock") }
            settle(6); shot("n1-open-\(variant)")
            if variant == "light" { dump("n1-tree", a) }
            if let b = find(a, lbl("All stops around you")) { b.tap() }
            settle(14); shot("n2-stops-\(variant)")
            if variant == "light" { dump("n2-tree", a) }
            if let r = find(a, has("minutes walk, leaves"), swipes: 2) { r.tap() }
            settle(8); shot("n3-stop-\(variant)")
            if variant == "light" { dump("n3-tree", a) }
            if let w = find(a, has("Whole trip"), swipes: 0) { w.tap(); settle(2) }
            shot("n4-whole-\(variant)")
            a.swipeUp(); Thread.sleep(forTimeInterval: 1.5); shot("n4b-whole-\(variant)")
            a.swipeDown(); Thread.sleep(forTimeInterval: 1.5)
            // back: the stop's ‹ (after), else the stop's own sheet swiped down (before)
            if let b = find(a, lbl("All stops"), swipes: 0) { b.tap() } else {
                let w = a.windows.firstMatch
                w.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)).press(forDuration: 0.1, thenDragTo: w.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
            }
            settle(3); shot("n5-back-\(variant)")
            if let y = find(a, lbl("Your trip"), swipes: 0) { y.tap() }
            settle(3)
            if let s = find(a, lbl("How steady the lines are now"), swipes: 4) { s.tap() }
            settle(5); shot("n6-steady-\(variant)")
        }
    }
}
