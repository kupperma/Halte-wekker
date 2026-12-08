import XCTest

/// (0.55.0) The T2 chosen trip page's ring, times, steps and button against docs/chosen-trip-vectors.json (Android checks
/// the same).
final class ChosenTripTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "chosen-trip-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/chosen-trip-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private static func num(_ o: Any?) -> Double { (o as? NSNumber)?.doubleValue ?? 0 }
    private static func opt(_ o: Any?) -> Double? { (o as? NSNumber)?.doubleValue }
    private static func int(_ o: Any?) -> Int { (o as? NSNumber)?.intValue ?? 0 }
    private static func str(_ o: Any?) -> String { o as? String ?? "" }
    private static func optStr(_ o: Any?) -> String? { o as? String }
    private static func bool(_ o: Any?) -> Bool { o as? Bool ?? false }
    private static func strs(_ o: Any?) -> [String] { (o as? [Any] ?? []).map { str($0) } }
    private func cases(_ k: String) throws -> [[String: Any]] { try XCTUnwrap(v[k] as? [[String: Any]], k) }

    func testConstants() throws {
        let c = try XCTUnwrap(v["constants"] as? [String: Any])
        XCTAssertEqual(Self.int(c["ringFull"]), ChosenTrip.ringFull)
        XCTAssertEqual(Self.num(c["ringSize"]), ChosenTrip.ringSize(largeText: false), accuracy: 0.001)
        XCTAssertEqual(Self.num(c["ringSizeLarge"]), ChosenTrip.ringSize(largeText: true), accuracy: 0.001)
        XCTAssertEqual(Self.num(c["heroShare"]), ChosenTrip.heroShare, accuracy: 0.001)
        XCTAssertEqual(Self.int(c["soon"]), ChosenTrip.soonAt)
        XCTAssertEqual(Self.int(c["now"]), ChosenTrip.nowAt)
    }

    /// (0.54.23) The in-app notice never covers the page's header and ring.
    func testNoticeSpot() throws {
        for c in try cases("noticeSpot") {
            let got = ChosenTrip.noticeSpot(kind: Self.str(c["kind"]), pageUp: c["pageUp"] as? Bool ?? false)
            XCTAssertEqual(got.rawValue, Self.str(c["expect"]), Self.str(c["kind"]))
        }
    }

    func testRing() throws {
        for c in try cases("ring") {
            let m: Int = Self.int(c["minutes"])
            let r = ChosenTrip.ring(m)
            XCTAssertEqual(r.tone.rawValue, Self.str(c["tone"]), "tone \(m)")
            XCTAssertEqual(r.progress, Self.num(c["progress"]), accuracy: 0.001, "progress \(m)")
        }
    }

    func testTimes() throws {
        for c in try cases("times") {
            let all: [ChosenTrip.Time] = (c["all"] as? [[String: Any]] ?? []).map {
                ChosenTrip.Time(id: Self.str($0["id"]), departure: Self.num($0["departure"]), lines: Self.strs($0["lines"]))
            }
            let got = ChosenTrip.times(anchor: Self.str(c["anchor"]), all: all, now: Self.num(c["now"]))
            XCTAssertEqual(got, Self.strs(c["expect"]), Self.str(c["name"]))
            XCTAssertLessThanOrEqual(got.count, 3)
        }
    }

    private static func ride(_ o: [String: Any]) -> ChosenTrip.Ride {
        ChosenTrip.Ride(line: str(o["line"]), isTrain: bool(o["isTrain"]), departure: num(o["departure"]), arrival: num(o["arrival"]),
                        fromStop: str(o["fromStop"]), toStop: str(o["toStop"]), platform: optStr(o["platform"]), walkBefore: int(o["walkBefore"]))
    }

    func testSteps() throws {
        for c in try cases("steps") {
            let rides: [ChosenTrip.Ride] = (c["rides"] as? [[String: Any]] ?? []).map(Self.ride)
            let got = ChosenTrip.steps(leave: Self.num(c["leave"]), end: Self.num(c["end"]), rides: rides, dest: Self.str(c["dest"]),
                                       home: Self.bool(c["home"]), walkAfter: Self.int(c["walkAfter"]))
            let want: [[String: Any]] = c["expect"] as? [[String: Any]] ?? []
            let name: String = Self.str(c["name"])
            XCTAssertEqual(got.count, want.count, name)
            for (k, w) in want.enumerated() where k < got.count {
                XCTAssertEqual(got[k].kind.rawValue, Self.str(w["kind"]), "\(name) kind \(k)")
                XCTAssertEqual(got[k].at, Self.num(w["at"]), accuracy: 0.001, "\(name) at \(k)")
                XCTAssertEqual(got[k].what, Self.str(w["what"]), "\(name) what \(k)")
                XCTAssertEqual(got[k].ride, (w["ride"] as? NSNumber)?.intValue, "\(name) ride \(k)")
                XCTAssertEqual(got[k].board, Self.bool(w["board"]), "\(name) board \(k)")
            }
            XCTAssertEqual(ChosenTrip.stepsTitle(got.count), Self.str(c["title"]), name)
        }
    }

    func testBetween() throws {
        for c in try cases("between") {
            let ts: [Double?] = (c["times"] as? [Any] ?? []).map { Self.opt($0) }
            let got = ChosenTrip.between(names: Self.strs(c["names"]), times: ts, departure: Self.num(c["departure"]), arrival: Self.num(c["arrival"]),
                                         from: Self.str(c["from"]), to: Self.str(c["to"]))
            XCTAssertEqual(got, Self.strs(c["expect"]), Self.str(c["name"]))
        }
    }

    func testSummary() throws {
        for c in try cases("summary") {
            XCTAssertEqual(ChosenTrip.summary(duration: Self.str(c["duration"]), changes: Self.strs(c["changes"])), Self.str(c["expect"]))
        }
    }

    func testButton() throws {
        for c in try cases("button") {
            let p = try XCTUnwrap(DockLine.Primary(rawValue: Self.str(c["primary"])))
            let b = ChosenTrip.button(docked: Self.bool(c["docked"]), primary: p, time: Self.str(c["time"]), walkTitle: Self.str(c["walkTitle"]),
                                      lineName: Self.str(c["lineName"]), nextTime: Self.optStr(c["nextTime"]))
            let e = try XCTUnwrap(c["expect"] as? [String: Any])
            XCTAssertEqual(b.kind.rawValue, Self.str(e["kind"]), Self.str(c["name"]))
            XCTAssertEqual(b.title, Self.optStr(e["title"]), Self.str(c["name"]))
        }
    }
}
