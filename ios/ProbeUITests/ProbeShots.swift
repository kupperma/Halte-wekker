import XCTest

/// PROBE ONLY (never merged): plan by train time, before and after overhaul 3.1.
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
    @discardableResult func run(_ args: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.terminate()
        app.launchArguments = base + args
        app.launch()
        return app
    }
    @discardableResult func tapText(_ app: XCUIElement, _ t: String) -> Bool {
        for q in [app.buttons[t], app.staticTexts[t], app.cells[t], app.otherElements[t]] where q.exists {
            if q.isHittable { q.tap(); return true }
        }
        let p = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", t)).firstMatch
        if p.exists && p.isHittable { p.tap(); return true }
        let s = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", t)).firstMatch
        if s.exists && s.isHittable { s.tap(); return true }
        NSLog("PROBE no \(t)")
        return false
    }

    func test8PlanTrain() {
        for (variant, extra) in [("light", [String]()), ("dark", ["-probeDark", "YES"]),
                                 ("big", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])] {
            // level 1: Plan with nowhere picked (More ways)
            let a = run(["-probeOpen", "plan"] + extra); settle(12); shot("p1-plan-\(variant)")
            if variant == "light" { dump("p1-plan-tree", a) }
            // the old way: Friend's train (its form), the new way: To school › When › By train
            if tapText(a, "Friend’s train") || tapText(a, "A train’s time") {
                settle(5); shot("p2-friendstrain-\(variant)"); a.swipeUp(); Thread.sleep(forTimeInterval: 1); shot("p2-friendstrain-\(variant)-b")
                if variant == "light" { dump("p2-tree", a) }
            }
            let b = run(["-probeOpen", "planTrain"] + extra); settle(16); shot("p3-trains-\(variant)")
            if variant == "light" { dump("p3-tree", b) }
            if tapText(b, "By train") { settle(3); shot("p3-when-\(variant)"); tapText(b, "Cancel"); settle(2) }
            let row = b.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "IC ")).firstMatch
            if row.exists && row.isHittable { row.tap() } else { NSLog("PROBE no train row") }
            settle(14); shot("p4-docked-\(variant)")
            if variant == "light" { dump("p4-tree", b) }
            let dk = b.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Leave at")).firstMatch
            if dk.exists && dk.isHittable { dk.tap(); settle(6); shot("p5-planned-\(variant)") } else { NSLog("PROBE no planned dock") }
        }
    }
}
