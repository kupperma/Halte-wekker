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

    func test9Fastest() {
        for (variant, extra) in [("light", [String]()), ("dark", ["-probeDark", "YES"]),
                                 ("big", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])] {
            let a = run(["-probeOpen", "goDock"] + extra); settle(22); shot("f1-dock-\(variant)")
            if variant == "light" { dump("f1-tree", a) }
            let d = dock(a)
            if d.exists && d.isHittable { d.tap() } else { NSLog("PROBE no dock") }
            settle(6); shot("f2-open-\(variant)")
            if variant == "light" { dump("f2-tree", a) }
            a.swipeUp(); Thread.sleep(forTimeInterval: 1.5); shot("f2-open-\(variant)-b")
            // swipe down from the top: back to the dock
            let w = a.windows.firstMatch
            w.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.09)).press(forDuration: 0.1, thenDragTo: w.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
            settle(4); shot("f3-back-\(variant)")
            let x = a.buttons["Clear this trip. This stops the watching."]
            if x.exists && x.isHittable { x.tap(); Thread.sleep(forTimeInterval: 1); shot("f6-cleared-\(variant)") } else { NSLog("PROBE no clear") }
            if variant == "light" {
                let b = run(["-probeOpen", "goDockSearch"] + extra); settle(26); shot("f4-search-\(variant)")
                dump("f4-tree", b)
                let d2 = dock(b)
                if d2.exists && d2.isHittable { d2.tap() } else { NSLog("PROBE no dock in search") }
                settle(6); shot("f5-fromsheet-\(variant)")
            }
        }
    }
}
