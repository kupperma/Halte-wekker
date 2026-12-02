import XCTest

/// PROBE ONLY (never merged): the home and its search, light, dark and large text.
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

    func test1Look() {
        for (v, extra) in [("light", [String]()), ("dark", ["-probeDark", "YES"]),
                           ("big", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])] {
            var a = run(["-probeOpen", "setup"] + extra); settle(8)
            a = run(extra); settle(18); shot("home-\(v)")
            a.swipeUp(); settle(2); shot("home-up-\(v)")
            a = run(["-probeOpen", "search"] + extra); settle(14); shot("search-\(v)")
            let to = a.textFields.firstMatch
            if to.waitForExistence(timeout: 3) && to.isHittable {
                to.tap(); settle(1); to.typeText("Eindh"); settle(6); shot("search-typed-\(v)")
                to.typeText("\n"); settle(10); shot("search-picked-\(v)")
            } else { NSLog("PROBE no To field") }
        }
    }
}
