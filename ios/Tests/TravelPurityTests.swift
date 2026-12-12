import XCTest

/// SPEC A.4 and 2.3: the travel core (ios/App/TravelCore) is pure. Every file imports Foundation only and reaches no
/// clock, store, network, location, main actor, shared object, app formatter or `WalkPlan.mine`; nor, from SPEC 2.3
/// ("no ambient inputs"), the current calendar, time zone or locale, process info, randomness, threads or tasks, files,
/// bundles or notifications. Code only: comments and string contents do not count. Calls into app types outside the
/// pure helpers of 2.3 fail to build, because the test target holds only those. Android's twin is TravelPurityTest.kt.
final class TravelPurityTests: XCTestCase {
    /// A.4's list first, then the 2.3 additions.
    static let forbidden: [(String, String)] = [
        ("Date()", "\\bDate\\s*\\(\\s*\\)"),
        ("UserDefaults", "\\bUserDefaults\\b"),
        ("URLSession", "\\bURLSession\\b"),
        ("DispatchQueue", "\\bDispatchQueue\\b"),
        ("CLLocation", "\\bCLLocation"),
        ("@MainActor", "@MainActor\\b"),
        (".shared", "\\.shared\\b"),
        ("Fmt.", "\\bFmt\\."),
        ("WalkPlan.mine", "\\bWalkPlan\\.mine\\b"),
        ("Date.now", "\\bDate\\.now\\b|\\btimeIntervalSinceNow\\b|\\bCFAbsoluteTimeGetCurrent\\b"),
        ("current calendar, zone or locale", "\\b(Calendar|TimeZone|Locale)\\.(current|autoupdatingCurrent)\\b"),
        ("ProcessInfo", "\\bProcessInfo\\b"),
        ("random", "\\.random\\s*\\(|\\barc4random|\\bSystemRandomNumberGenerator\\b"),
        ("Thread or Task", "\\b(Thread|Task|OperationQueue)\\b|\\bawait\\b"),
        ("FileManager, Bundle or NotificationCenter", "\\b(FileManager|Bundle|NotificationCenter)\\b"),
        // (S4 review) SPEC 2.3: the one rounding is TC.Num.round (floor(x + 0.5)), never the platform's own
        (".rounded()", "\\.rounded\\s*\\("),
    ]

    /// The problems of one core file: forbidden tokens in code and imports other than Foundation, "name:line: what".
    static func problems(_ name: String, _ text: String) throws -> [String] {
        let rules = try forbidden.map { ($0.0, try NSRegularExpression(pattern: $0.1)) }
        let importRule = try NSRegularExpression(pattern: "^\\s*(?:@\\w+\\s+)*import\\s+(?:\\w+\\s+)?([A-Za-z0-9_.]+)")
        var out: [String] = []
        for (ln, line) in SourceScan.lines(SourceScan.code(text)).enumerated() {
            let all = NSRange(line.startIndex..., in: line)
            for (what, rx) in rules where rx.firstMatch(in: line, range: all) != nil {
                out.append("\(name):\(ln + 1): \(what)")
            }
            if let m = importRule.firstMatch(in: line, range: all), let r = Range(m.range(at: 1), in: line) {
                let module = String(line[r])
                if module != "Foundation" || line.contains("@") { out.append("\(name):\(ln + 1): import \(module)") }
            }
        }
        return out
    }

    func test_core() throws {
        let files = TravelFiles.files(under: "ios/App/TravelCore", ext: "swift")
        let names = files.map { ($0 as NSString).lastPathComponent }
        XCTAssertTrue(names.contains("TCNum.swift") && names.contains("TCTime.swift"), "the core has its S0 files: \(files)")
        var bad: [String] = []
        for f in files { bad += try Self.problems((f as NSString).lastPathComponent, TravelFiles.source(f)) }
        XCTAssertEqual(bad, [], "travel core purity (SPEC A.4):\n" + bad.joined(separator: "\n"))
    }

    /// Self-test: each rule catches its case, and clean code, comments and strings pass.
    func test_harness() throws {
        let clean = """
        import Foundation
        // Date() and UserDefaults.standard in a comment are fine
        /* so is DispatchQueue.main /* nested */ and .shared */
        let s = "URLSession in a string is fine"
        extension TC { enum X { static func f(_ t: Double) -> Double { floor(t) } } }
        """
        XCTAssertEqual(try Self.problems("clean.swift", clean), [])
        let cases: [(String, String)] = [
            ("import UIKit", "import UIKit"),
            ("@testable import Haltewekker", "import Haltewekker"),
            ("import struct Foundation.Date", "import Foundation.Date"),
            ("let n = Date()", "Date()"),
            ("let d = UserDefaults.standard", "UserDefaults"),
            ("let u = URLSession.shared", "URLSession"),
            ("DispatchQueue.main.async {}", "DispatchQueue"),
            ("var l: CLLocationCoordinate2D?", "CLLocation"),
            ("@MainActor final class X {}", "@MainActor"),
            ("let h = HabitStore.shared.walks", ".shared"),
            ("let s = Fmt.clock(t)", "Fmt."),
            ("let w = WalkPlan.mine(a)", "WalkPlan.mine"),
            ("let t = Date.now.timeIntervalSince1970", "Date.now"),
            ("let z = TimeZone.current.secondsFromGMT()", "current calendar, zone or locale"),
            ("let c = Calendar.current", "current calendar, zone or locale"),
            ("let p = ProcessInfo.processInfo.systemUptime", "ProcessInfo"),
            ("let r = Int.random(in: 0...9)", "random"),
            ("Task { await f() }", "Thread or Task"),
            ("let b = Bundle.main", "FileManager, Bundle or NotificationCenter"),
            ("let m = Int((s / 60).rounded())", ".rounded()"),
        ]
        for (line, want) in cases {
            let got = try Self.problems("bad.swift", "import Foundation\n" + line + "\n")
            XCTAssertTrue(got.contains { $0.hasSuffix(": " + want) }, "\(line) -> \(got)")
        }
    }
}
