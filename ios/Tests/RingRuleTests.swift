import XCTest

/// (0.43.4) How the trip alarm rings (`RingRule`), against docs/ring-vectors.json (Android checks the same vectors), and
/// the safety rules on their own: never out loud by default, never less than a buzz, in use as usual after 30 s.
final class RingRuleTests: XCTestCase {
    private var v: [String: Any] = [:]
    private let t0 = Date(timeIntervalSince1970: 9_000_000)

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "ring-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/ring-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func b(_ c: [String: Any], _ k: String) -> Bool { c[k] as? Bool ?? false }
    private func num(_ c: [String: Any], _ k: String) -> Double? { (c[k] as? NSNumber)?.doubleValue }

    private func input(_ c: [String: Any]) -> RingRule.Input {
        RingRule.Input(inUse: b(c, "inUse"), quietWhenInUse: b(c, "quietWhenInUse"), headphonesOnly: b(c, "headphonesOnly"),
                       headphonesIn: b(c, "headphonesIn"), loudThisRide: b(c, "loudThisRide"), outLoudLater: b(c, "outLoudLater"), demo: b(c, "demo"))
    }

    private func name(_ k: RingShow.Kind) -> String {
        switch k {
        case .alarm: return "alarm"
        case .headphonesQuiet: return "headphonesQuiet"
        case .phoneInUse: return "phoneInUse"
        default: return "other"
        }
    }

    private func name(_ s: RingShow.Sound) -> String {
        switch s {
        case .loop: return "loop"
        case .vibrate(let later): return later ? "vibrateLoudAfter" : "vibrate"
        case .chimeOnce: return "chimeOnce"
        case .none: return "none"
        }
    }

    func test_constantsMatchTheVectors() throws {
        XCTAssertEqual(num(v, "inUseFullAfter"), RingRule.inUseFullAfter)
        XCTAssertEqual(num(v, "backupAfterArrival"), RingRule.backupAfterArrival)
        XCTAssertEqual(num(v, "backupMoveBy"), RingRule.backupMoveBy)
        XCTAssertEqual(v["buzzOnlyText"] as? String, RingRule.buzzOnlyText)
        XCTAssertEqual(v["loudThisRideTitle"] as? String, RingRule.loudThisRideTitle)
    }

    func test_decideAndFull() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["decide"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 128)
        for c in cases {
            let i: RingRule.Input = input(try XCTUnwrap(c["input"] as? [String: Any]))
            let d: RingRule.Decision = RingRule.decide(i)
            let label = "\(i)"
            XCTAssertEqual(name(d.kind), c["kind"] as? String, label)
            XCTAssertEqual(name(d.sound), c["sound"] as? String, label)
            XCTAssertEqual(d.fullAfter, num(c, "fullAfter"), label)
            let f: RingRule.Decision = RingRule.full(i)
            XCTAssertEqual(name(f.kind), c["fullKind"] as? String, label)
            XCTAssertEqual(name(f.sound), c["fullSound"] as? String, label)
            XCTAssertNil(f.fullAfter, label)
        }
    }

    func test_fullDue() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["fullDue"] as? [[String: Any]])
        for c in cases {
            let d = RingRule.decide(RingRule.Input(inUse: b(c, "inUse"), quietWhenInUse: true, headphonesOnly: true, headphonesIn: false,
                                                   loudThisRide: false, outLoudLater: false))
            XCTAssertEqual(RingRule.fullDue(d, rangFor: try XCTUnwrap(num(c, "rangFor")), stillRinging: b(c, "stillRinging")), b(c, "expect"), "\(c)")
        }
    }

    func test_buzzOnlyLine() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["buzzOnly"] as? [[String: Any]])
        for c in cases {
            XCTAssertEqual(RingRule.buzzOnly(wakeUpArmed: b(c, "wakeUpArmed"), headphonesOnly: b(c, "headphonesOnly"), headphonesIn: b(c, "headphonesIn"),
                                             loudThisRide: b(c, "loudThisRide"), outLoudLater: b(c, "outLoudLater")), b(c, "expect"), "\(c)")
        }
    }

    func test_backupSound() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["backupSound"] as? [[String: Any]])
        for c in cases {
            XCTAssertEqual(RingRule.backupSound(headphonesOnly: b(c, "headphonesOnly"), headphonesIn: b(c, "headphonesIn"),
                                                loudThisRide: b(c, "loudThisRide"), outLoudLater: b(c, "outLoudLater")), b(c, "expect"), "\(c)")
        }
    }

    private func mode(_ c: [String: Any]) -> RingRule.Backup {
        switch c["mode"] as? String {
        case "off": return .off
        case "after": return .after(minutes: (c["minutes"] as? Int) ?? 0)
        default: return .atArrival
        }
    }

    func test_backupStored() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["backupStored"] as? [[String: Any]])
        for c in cases {
            XCTAssertEqual(RingRule.backup(stored: c["stored"] as? Int), mode(c), "\(c)")
        }
        // never set: on (the new default); a choice of Off stays off
        XCTAssertEqual(RingRule.backup(stored: nil), .atArrival)
        XCTAssertEqual(RingRule.backup(stored: 0), .off)
    }

    func test_backupAt() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["backupAt"] as? [[String: Any]])
        for c in cases {
            let arrival: Date? = num(c, "arrival").map { t0.addingTimeInterval($0) }
            let now: Date = t0.addingTimeInterval(try XCTUnwrap(num(c, "now")))
            let at: Date? = RingRule.backupAt(mode(c), arrival: arrival, legStart: t0, now: now, wakeUp: b(c, "wakeUp"))
            XCTAssertEqual(at.map { $0.timeIntervalSince(t0) }, num(c, "expect"), c["name"] as? String ?? "")
        }
    }

    func test_backupMoves() throws {
        let cases: [[String: Any]] = try XCTUnwrap(v["backupMoves"] as? [[String: Any]])
        for c in cases {
            let was: Date? = num(c, "was").map { t0.addingTimeInterval($0) }
            let to: Date? = num(c, "to").map { t0.addingTimeInterval($0) }
            XCTAssertEqual(RingRule.backupMoves(was: was, to: to), b(c, "expect"), "\(c)")
        }
    }

    // MARK: the safety rules, on their own

    func test_neverOutLoudByDefault() {
        // the defaults: headphones only on, out loud later off, nothing tapped, no headphones in, phone locked
        let d = RingRule.decide(RingRule.Input(inUse: false, quietWhenInUse: true, headphonesOnly: true, headphonesIn: false,
                                               loudThisRide: false, outLoudLater: false))
        XCTAssertEqual(d.sound, .vibrate(loudAfter: false))
        XCTAssertEqual(RingRule.full(RingRule.Input(inUse: true, quietWhenInUse: true, headphonesOnly: true, headphonesIn: false,
                                                    loudThisRide: false, outLoudLater: false)).sound, .vibrate(loudAfter: false))
    }

    func test_neverLessThanABuzzAndInUseRingsAsUsualAfter30s() {
        for bits in 0..<128 {
            func bit(_ k: Int) -> Bool { bits & (1 << k) != 0 }
            let i = RingRule.Input(inUse: bit(0), quietWhenInUse: bit(1), headphonesOnly: bit(2), headphonesIn: bit(3),
                                   loudThisRide: bit(4), outLoudLater: bit(5), demo: bit(6))
            let d = RingRule.decide(i)
            XCTAssertNotEqual(d.sound, RingShow.Sound.none, "\(i)")
            if d.sound == .chimeOnce {
                // the one chime is only ever the first 30 s: then the loop or the buzz on repeat
                XCTAssertEqual(d.fullAfter, 30, "\(i)")
                let f = RingRule.full(i).sound
                XCTAssertTrue(f == .loop || f == .vibrate(loudAfter: i.outLoudLater), "\(i)")
            }
            // out of the speaker without headphones only when you asked for it
            if d.sound == .loop, i.headphonesOnly, !i.headphonesIn { XCTAssertTrue(i.loudThisRide, "\(i)") }
        }
    }

    func test_staleDate() {
        XCTAssertEqual(LiveStale.after(secondsToStop: nil), 240)
        XCTAssertEqual(LiveStale.after(secondsToStop: 600), 240)
        XCTAssertEqual(LiveStale.after(secondsToStop: 3600), 600)
        XCTAssertFalse(LiveStale.refreshDue(sinceLast: 100, secondsToStop: 600))
        XCTAssertTrue(LiveStale.refreshDue(sinceLast: 180, secondsToStop: 600))
        XCTAssertFalse(LiveStale.refreshDue(sinceLast: 400, secondsToStop: 3600))
        XCTAssertTrue(LiveStale.refreshDue(sinceLast: 540, secondsToStop: 3600))
    }
}
