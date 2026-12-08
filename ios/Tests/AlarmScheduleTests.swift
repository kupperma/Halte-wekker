import XCTest

/// (0.54.19) The school wake-up's alarms against docs/alarm-schedule-vectors.json (Android checks the same:
/// `AlarmScheduleTest`): a day turned off after its alarm was set, the timetable moving 10:00 → 10:30, the morning check
/// and the repeats on a day that's off, and starting the app again.
final class AlarmScheduleTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "alarm-schedule-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/alarm-schedule-vectors.json")
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private static func num(_ o: Any?) -> Double? { (o as? NSNumber)?.doubleValue }

    func test_constants() {
        XCTAssertEqual(Self.num(v["repeats"]).map { Int($0) }, AlarmSchedule.repeats)
        XCTAssertEqual(Self.num(v["repeatGap"]), AlarmSchedule.repeatGap)
        XCTAssertEqual(AlarmSchedule.repeats, AlarmStop.wakeCount)
    }

    func test_ids() throws {
        let ids = try XCTUnwrap(v["ids"] as? [[String: Any]])
        XCTAssertFalse(ids.isEmpty)
        for c in ids {
            let day = c["day"] as? String ?? ""
            XCTAssertEqual(AlarmSchedule.wakeId(day), c["wakeId"] as? String, day)
            XCTAssertNotNil(UUID(uuidString: AlarmSchedule.wakeId(day)), day)
        }
        XCTAssertNotEqual(AlarmSchedule.wakeId("2026-12-08"), AlarmSchedule.wakeId("2026-12-09"))
        XCTAssertEqual(AlarmSchedule.noteIds("2026-12-08"), ["wake-2026-12-08-0", "wake-2026-12-08-1", "wake-2026-12-08-2"])
    }

    func test_reconcile() throws {
        let cases = try XCTUnwrap(v["reconcile"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 15)
        for c in cases {
            let name = c["name"] as? String ?? ""
            let days: [AlarmSchedule.Day] = (c["days"] as? [[String: Any]] ?? []).map {
                AlarmSchedule.Day(day: $0["day"] as? String ?? "", alarm: Self.num($0["alarm"]), off: $0["off"] as? Bool ?? false)
            }
            let pending: [AlarmSchedule.Pending] = (c["pending"] as? [[String: Any]] ?? []).map {
                AlarmSchedule.Pending(id: $0["id"] as? String ?? "", at: Self.num($0["at"]), alerting: $0["alerting"] as? Bool ?? false)
            }
            let now = try XCTUnwrap(Self.num(c["now"]), name)
            let w = try XCTUnwrap(c["want"] as? [String: Any], name)
            let got = AlarmSchedule.reconcile(days: days, pending: pending, now: now)
            let rem: [AlarmSchedule.Removal] = (w["remove"] as? [[String: Any]] ?? []).map {
                AlarmSchedule.Removal(id: $0["id"] as? String ?? "", day: $0["day"] as? String, why: AlarmSchedule.Why(rawValue: $0["why"] as? String ?? "") ?? .old)
            }
            let add: [AlarmSchedule.Want] = (w["add"] as? [[String: Any]] ?? []).map {
                AlarmSchedule.Want(day: $0["day"] as? String ?? "", at: Self.num($0["at"]) ?? 0)
            }
            XCTAssertEqual(got.remove, rem, name)
            XCTAssertEqual(got.add, add, name)
            XCTAssertEqual(got.keep, w["keep"] as? [String] ?? [], name)
        }
    }

    func test_offDayNeverWantsAnAlarm() {
        let now: Double = 1_796_700_000
        let days = [AlarmSchedule.Day(day: "2026-12-08", alarm: now + 3600, off: true)]
        XCTAssertTrue(AlarmSchedule.want(days, now: now).isEmpty)
        let p = AlarmSchedule.reconcile(days: days, pending: [], now: now)
        XCTAssertTrue(p.add.isEmpty)
    }

    func test_header() throws {
        let cases = try XCTUnwrap(v["header"] as? [[String: Any]])
        for c in cases {
            let name = c["name"] as? String ?? ""
            let i = try XCTUnwrap(c["input"] as? [String: Any], name)
            let w = try XCTUnwrap(c["want"] as? [String: String], name)
            let got = AlarmSchedule.header(dayWord: i["dayWord"] as? String ?? "", off: i["off"] as? Bool ?? false, offWhy: i["offWhy"] as? String,
                                           alarm: i["alarm"] as? String, leave: i["leave"] as? String,
                                           classStart: i["classStart"] as? String ?? "", title: i["title"] as? String ?? "")
            XCTAssertEqual(got.title, w["title"], name)
            XCTAssertEqual(got.body, w["body"], name)
        }
    }

    func test_planNotice() throws {
        let cases = try XCTUnwrap(v["planNotice"] as? [[String: Any]])
        for c in cases {
            let k = c["key"] as? String ?? ""
            XCTAssertEqual(AlarmSchedule.isPlanNotice(k), c["want"] as? Bool, k)
        }
    }
}
