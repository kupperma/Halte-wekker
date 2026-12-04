import XCTest

/// (0.54.5, Android 0.21.5 IcsTest) Calendar links: the ICS parser, the repeats and the link rules, against
/// docs/ics-vectors.json (the vectors Android checks too).
final class IcsTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "ics-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/ics-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func date(_ s: String) -> Date {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s) ?? .distantPast
    }

    private func iso(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = TimeZone(identifier: "UTC")
        return f.string(from: d)
    }

    func test_expand() throws {
        let zoneName: String = try XCTUnwrap(v["fallbackZone"] as? String)
        let zone: TimeZone = try XCTUnwrap(TimeZone(identifier: zoneName))
        let part: [String: Any] = try XCTUnwrap(v["expand"] as? [String: Any])
        let cases: [[String: Any]] = try XCTUnwrap(part["cases"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(cases.count, 12)
        for c in cases {
            let name: String = c["name"] as? String ?? ""
            let text: String = try XCTUnwrap(c["ics"] as? String, name)
            let feed = Ics.parse(text, fallback: zone)
            XCTAssertEqual(feed.name, c["calName"] as? String, name)
            XCTAssertEqual(feed.isCalendar, c["isCalendar"] as? Bool, name)
            let from = date(c["from"] as? String ?? "")
            let to = date(c["to"] as? String ?? "")
            let got: [IcsOccurrence] = IcsExpand.occurrences(feed, from: from, to: to, fallback: zone)
            let want: [[String: Any]] = try XCTUnwrap(c["expect"] as? [[String: Any]], name)
            XCTAssertEqual(got.count, want.count, "\(name): \(got.map { iso($0.start) + " " + $0.title })")
            for (w, g) in zip(want, got) {
                XCTAssertEqual(g.title, w["title"] as? String, name)
                XCTAssertEqual(g.location, w["location"] as? String, name)
                XCTAssertEqual(iso(g.start), w["start"] as? String, name)
                XCTAssertEqual(iso(g.end), w["end"] as? String, name)
                XCTAssertEqual(g.allDay, w["allDay"] as? Bool, name)
                XCTAssertEqual(g.cancelled, w["cancelled"] as? Bool, name)
            }
        }
    }

    func test_links() throws {
        let l: [String: Any] = try XCTUnwrap(v["links"] as? [String: Any])
        for c in try XCTUnwrap(l["normalize"] as? [[String: Any]]) {
            let input: String = c["in"] as? String ?? ""
            XCTAssertEqual(CalLinkRules.normalize(input), c["out"] as? String, input)
        }
        for c in try XCTUnwrap(l["name"] as? [[String: Any]]) {
            let url: String = c["url"] as? String ?? ""
            XCTAssertEqual(CalLinkRules.name(c["calName"] as? String, url: url), c["out"] as? String, url)
        }
        for c in try XCTUnwrap(l["due"] as? [[String: Any]]) {
            let last: Double? = (c["lastTry"] as? NSNumber)?.doubleValue
            let now: Double = (c["now"] as? NSNumber)?.doubleValue ?? 0
            let failed: Bool = c["failed"] as? Bool ?? false
            let retry: Bool = c["retry"] as? Bool ?? false
            XCTAssertEqual(CalLinkRules.due(lastTry: last, now: now, failed: failed, retry: retry), c["out"] as? Bool, "\(c)")
        }
        for c in try XCTUnwrap(l["error"] as? [[String: Any]]) {
            let status: Int? = (c["status"] as? NSNumber)?.intValue
            let isCal: Bool = c["isCalendar"] as? Bool ?? false
            XCTAssertEqual(CalLinkRules.error(status: status, isCalendar: isCal), c["out"] as? String, "\(c)")
        }
    }

    func test_parts() {
        XCTAssertEqual(Ics.duration("PT1H30M"), 5400)
        XCTAssertEqual(Ics.duration("P1D"), 86400)
        XCTAssertEqual(Ics.duration("-PT15M"), -900)
        XCTAssertEqual(Ics.zone("/mozilla.org/20050126_1/Europe/Amsterdam", fallback: Ics.amsterdam).identifier, "Europe/Amsterdam")
        XCTAssertEqual(Ics.zone("Nowhere/Special", fallback: Ics.amsterdam).identifier, "Europe/Amsterdam")
        XCTAssertEqual(Ics.zone("W. Europe Standard Time", fallback: Ics.utc).identifier, "Europe/Amsterdam")
        XCTAssertEqual(Ics.text("a\\,b\\;c\\nd"), "a,b;c\nd")
        // day numbers both ways, and the weekday (1970-01-01 was a Thursday)
        XCTAssertEqual(Ics.days(1970, 1, 1), 0)
        XCTAssertEqual(Ics.weekday(0), 3)
        let d = Ics.days(2026, 12, 7)
        XCTAssertEqual(Ics.weekday(d), 0)
        XCTAssertEqual(Ics.civil(d).y, 2026)
        XCTAssertEqual(Ics.civil(d).m, 12)
        XCTAssertEqual(Ics.civil(d).d, 7)
        // garbage doesn't crash
        let junk = Ics.parse("BEGIN:VEVENT\nDTSTART:nonsense\nEND:VEVENT")
        XCTAssertTrue(IcsExpand.occurrences(junk, from: .distantPast, to: .distantFuture).isEmpty)
        // a rule with no end is cut at the window
        let feed = Ics.parse("BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:x\nDTSTART:20000103T080000Z\nDTEND:20000103T090000Z\nRRULE:FREQ=DAILY\nEND:VEVENT\nEND:VCALENDAR")
        let week = IcsExpand.occurrences(feed, from: date("2026-12-07T00:00:00Z"), to: date("2026-12-14T00:00:00Z"))
        XCTAssertEqual(week.count, 7)
    }
}
