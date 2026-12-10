import XCTest

/// Appendix A.4: the travel core is pure. Every ios/App/TravelCore/*.swift imports Foundation only and reaches no clock,
/// store, network, location, main actor, shared object, app formatter or `WalkPlan.mine` (SPEC 2.3). Whole-line
/// comments are not read.
final class TravelPurityTests: XCTestCase {
    static let forbidden: [String] = ["Date()", "UserDefaults", "URLSession", "DispatchQueue", "CLLocation", "@MainActor",
                                      ".shared", "Fmt.", "WalkPlan.mine"]

    /// What makes `source` impure, one entry per finding ("line 3: import UIKit").
    static func problems(_ source: String) -> [String] {
        var out: [String] = []
        for (n, line) in source.components(separatedBy: "\n").enumerated() {
            if SourceScan.isComment(line) { continue }
            let code = line.trimmingCharacters(in: .whitespaces)
            let words = code.split(separator: " ").map(String.init)
            if let k = words.firstIndex(of: "import"), words[..<k].allSatisfy({ $0.hasPrefix("@") }) {
                let module = k + 1 < words.count ? words[k + 1] : ""
                if module != "Foundation" { out.append("line \(n + 1): import \(module)") }
            }
            for f in forbidden where line.contains(f) {
                out.append("line \(n + 1): \(f)")
            }
        }
        return out
    }

    func test_coreIsPure() throws {
        let files = TravelFiles.files(under: "ios/App/TravelCore", ext: "swift")
        XCTAssertTrue(files.contains("ios/App/TravelCore/TCNum.swift"), "TravelCore not found at \(files)")
        XCTAssertTrue(files.contains("ios/App/TravelCore/TCTime.swift"))
        for f in files {
            let text = try TravelFiles.source(f)
            XCTAssertEqual(Self.problems(text), [], f)
        }
    }

    func test_selfTest() {
        let clean = "import Foundation\n\n/// Uses no Date() (a comment)\nenum A { static func f(_ t: Double) -> Double { t } }\n"
        XCTAssertEqual(Self.problems(clean), [])
        let bad = "import Foundation\nimport UIKit\n@testable import Haltewekker\nlet a = Date()\nlet b = Store.shared.x\n"
        XCTAssertEqual(Self.problems(bad), ["line 2: import UIKit", "line 3: import Haltewekker", "line 4: Date()",
                                            "line 5: .shared"])
        XCTAssertEqual(Self.problems("@MainActor final class X {}"), ["line 1: @MainActor"])
        XCTAssertEqual(Self.problems("let w = WalkPlan.mine(a)"), ["line 1: WalkPlan.mine"])
    }
}
