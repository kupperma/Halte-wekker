import XCTest

/// (0.56.0, power wave P1 "measure first", Android `PowerMeasureTest`) The battery and data log's new rows and shared
/// lines against docs/power-vectors.json (Android checks the same file), and the iPhone's own rules: the cause of a
/// Live Activity update, the watch a GPS reason stands for, behind the screen running or asleep (a background task 30 s at
/// most), a wake only when it woke the app, the phone's meters counted to the day they cover. Made-up numbers and days only.
final class PowerMeasureTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "power-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/power-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func num(_ x: Any?) -> Double? { (x as? NSNumber)?.doubleValue }
    private func int(_ x: Any?) -> Int? { num(x).map { Int($0) } }
    private func flag(_ x: Any?) -> Bool? { (x as? NSNumber)?.boolValue }
    private func str(_ x: Any?) -> String? { x as? String }
    private func obj(_ x: Any?) -> [String: Any] { (x as? [String: Any]) ?? [:] }
    private func list(_ k: String) -> [[String: Any]] { (v[k] as? [[String: Any]]) ?? [] }
    private func items(_ x: Any?) -> [[String: Any]] { (x as? [[String: Any]]) ?? [] }
    private func nums(_ x: Any?) -> [String: Double] { obj(x).compactMapValues { num($0) } }
    private func ints(_ x: Any?) -> [String: Int] { obj(x).compactMapValues { int($0) } }
    private func net(_ x: Any?) -> [String: NetCount] {
        obj(x).mapValues { e in
            let n = obj(e)
            var c = NetCount()
            c.requests = int(n["requests"]) ?? 0; c.body = int(n["body"]) ?? 0; c.wire = int(n["wire"]) ?? 0
            c.mobile = int(n["mobile"]) ?? 0; c.measured = int(n["measured"]) ?? 0
            return c
        }
    }

    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Amsterdam")!
        return c
    }()
    /// A synthetic day start (01:00 there), so the vectors' few hours stay on one day.
    private var base: Date { cal.date(from: DateComponents(year: 2001, month: 3, day: 4, hour: 1))! }
    private func at(_ t: Any?) -> Date { base.addingTimeInterval(num(t) ?? 0) }
    private func epoch(_ t: Any?) -> Date? { num(t).map { Date(timeIntervalSince1970: $0) } }

    private final class Box: @unchecked Sendable { var data: Data? }

    private func log(_ box: Box = Box(), app: String = "") -> BatteryLog {
        let l = BatteryLog(load: { box.data }, store: { box.data = $0 }, every: .infinity, calendar: cal)
        l.app = app
        return l
    }

    // MARK: the vectors

    func test_costKindsAndLabels() {
        let kinds = list("costKinds")
        XCTAssertEqual(Set(kinds.compactMap { str($0["key"]) }), Set(CostKind.allCases.map(\.rawValue)))
        for k in kinds { XCTAssertEqual(CostKind(rawValue: str(k["key"]) ?? "")?.label, str(k["label"]), "\(k)") }
        XCTAssertGreaterThan(list("costKindOf").count, 20)
        for c in list("costKindOf") {
            XCTAssertEqual(CostKind.of(path: str(c["path"]) ?? "", host: str(c["host"])).rawValue, str(c["kind"]), "\(c)")
        }
    }

    func test_askedRows() {
        for c in list("asked") {
            let week = items(c["week"]).map { (ago: int($0["ago"]) ?? -1, net: net($0["net"])) }
            let today = week.first { $0.ago == 0 }?.net ?? [:]
            let rows = PowerReport.asked(today: today, week: week, hoursToday: num(c["hoursToday"]) ?? 0)
            let want = items(c["rows"])
            let name = str(c["name"]) ?? ""
            XCTAssertEqual(rows.map(\.kind.rawValue), want.compactMap { str($0["kind"]) }, name)
            for (w, r) in zip(want, rows) {
                XCTAssertEqual(r.kind.label, str(w["label"]), name)
                XCTAssertEqual(r.value, str(w["value"]), name)
                XCTAssertEqual(r.detail, str(w["detail"]), name)
            }
        }
    }

    func test_wakesByReason() {
        XCTAssertEqual(list("wakeReasons").compactMap { str($0["key"]) }, WakeReason.allCases.map(\.rawValue))
        XCTAssertEqual(list("wakeReasons").compactMap { str($0["label"]) }, WakeReason.allCases.map(\.label))
        for c in list("wakes") {
            let l = log()
            var t = base
            for e in items(c["events"]) {
                l.wake(WakeReason(rawValue: str(e["reason"]) ?? "")!, front: flag(e["front"]) ?? false, at: t)
                t += 60
            }
            let d = l.snapshot(at: t).days.last ?? BatteryDay(day: "x")
            let name = str(c["name"]) ?? ""
            XCTAssertEqual(d.wakes, ints(c["wakes"]), name)
            XCTAssertEqual(PowerReport.wakeTotal(d.wakes), int(c["total"]), name)
            XCTAssertEqual(PowerReport.wakesPage(d.wakes), str(c["page"]), name)
            XCTAssertEqual(PowerReport.wakesDay(d.wakes), str(c["day"]), name)
        }
    }

    private func watch(_ o: [String: Any], app: String?) -> WatchCost {
        WatchCost(kind: str(o["kind"]) ?? "", start: epoch(o["start"]) ?? Date(timeIntervalSince1970: 0), end: epoch(o["end"]),
                  batteryStart: num(o["batteryStart"]), batteryEnd: num(o["batteryEnd"]), unplugged: flag(o["unplugged"]) ?? true,
                  gps: nums(o["gps"]), net: net(o["net"]), bursts: int(o["bursts"]) ?? 0, cpu: num(o["cpu"]) ?? 0, app: app)
    }

    func test_watchRowsAndLines() {
        XCTAssertEqual(list("watchKinds").compactMap { str($0["key"]) }, WatchKind.allCases.map(\.rawValue))
        XCTAssertEqual(list("watchKinds").compactMap { str($0["label"]) }, WatchKind.allCases.map(\.label))
        let cls = obj(v["gpsClass"])
        XCTAssertEqual(str(cls[GPSMode.best.rawValue]), "full")
        XCTAssertEqual(str(cls[GPSMode.tenMetres.rawValue]), "full")
        XCTAssertEqual(str(cls[GPSMode.hundredMetres.rawValue]), "cheap")
        XCTAssertFalse(list("watches").isEmpty)
        for c in list("watches") {
            let w = watch(obj(c["watch"]), app: str(c["app"]))
            let name = str(c["name"]) ?? ""
            XCTAssertEqual(w.fullGPS, num(c["fullGPS"]) ?? -1, accuracy: 1e-9, name)
            XCTAssertEqual(w.cheap, num(c["cheap"]) ?? -1, accuracy: 1e-9, name)
            XCTAssertEqual(w.requests, int(c["requests"]), name)
            XCTAssertEqual(w.bytes, int(c["bytes"]), name)
            XCTAssertEqual(PowerReport.watchRow(w), str(c["row"]), name)
            XCTAssertEqual(PowerReport.watchDetail(w), str(c["detail"]), name)
            XCTAssertEqual(PowerReport.watchLine(w), str(c["line"]), name)
        }
    }

    func test_watchThroughTheLog() {
        XCTAssertFalse(list("watchLog").isEmpty)
        for c in list("watchLog") {
            let l = log(app: str(c["app"]) ?? "")
            var last: WatchCost?
            for e in items(c["calls"]) {
                let t = at(e["t"])
                let kind = str(e["kind"]) ?? ""
                switch str(e["call"]) {
                case "watchStart": l.watchStart(WatchKind(rawValue: kind)!, at: t, battery: num(e["battery"]), unplugged: flag(e["unplugged"]) ?? true)
                case "gps": l.gps(str(e["channel"]) ?? "", mode: GPSMode(rawValue: str(e["mode"]) ?? ""), reason: GPSReason(rawValue: str(e["reason"]) ?? ""), at: t)
                case "request": l.request(CostKind(rawValue: kind)!, body: int(e["body"]) ?? 0, at: t)
                case "wire": l.wire(CostKind(rawValue: kind)!, bytes: int(e["bytes"]) ?? 0, mobile: flag(e["mobile"]) ?? false, at: t)
                case "watchEnd": last = l.watchEnd(at: t, battery: num(e["battery"]), unplugged: flag(e["unplugged"]) ?? true)
                case "rideStart": last = l.rideStart(at: t, battery: num(e["battery"]), unplugged: flag(e["unplugged"]) ?? true)
                default: XCTFail("call \(e)")
                }
            }
            let name = str(c["name"]) ?? ""
            guard let w = last else { XCTFail(name); continue }
            XCTAssertEqual(w.gps, nums(c["gps"]), name)
            XCTAssertEqual(w.requests, int(c["requests"]), name)
            XCTAssertEqual(w.bytes, int(c["bytes"]), name)
            XCTAssertEqual(w.bursts, int(c["bursts"]), name)
            XCTAssertEqual(PowerReport.watchLine(w), str(c["line"]), name)
            let s = l.snapshot(at: base + 3000)
            XCTAssertNil(s.watch, name)
            XCTAssertEqual(s.watches, [w], name)
        }
    }

    func test_honestBattery() {
        XCTAssertFalse(list("battery").isEmpty)
        for c in list("battery") {
            let l = log()
            for e in items(c["calls"]) {
                let t = at(e["t"])
                switch str(e["call"]) {
                case "rideStart": l.rideStart(at: t)
                case "rideEnd": l.rideEnd(at: t)
                default: l.battery(level: num(e["level"]) ?? -1, unplugged: flag(e["unplugged"]) ?? false, at: t)
                }
            }
            let d = l.snapshot(at: base + 30_000).days.last ?? BatteryDay(day: "x")
            let name = str(c["name"]) ?? ""
            XCTAssertEqual(d.drop, num(c["drop"]) ?? -1, accuracy: 1e-6, name)
            XCTAssertEqual(d.unplugged, num(c["unplugged"]) ?? -1, accuracy: 1e-6, name)
            XCTAssertEqual(d.offDrop, num(c["offDrop"]) ?? -1, accuracy: 1e-6, name)
            XCTAssertEqual(d.offUnplugged, num(c["offUnplugged"]) ?? -1, accuracy: 1e-6, name)
            XCTAssertEqual(d.skipped, int(c["skipped"]), name)
            XCTAssertEqual(BatteryReport.perHour(d), str(c["perHour"]), name)
            XCTAssertEqual(PowerReport.offPerHour(d), str(c["offPerHour"]), name)
        }
    }

    func test_updatesByCause() {
        XCTAssertEqual(list("updateCauses").compactMap { str($0["key"]) }, ActivityCause.allCases.map(\.rawValue))
        XCTAssertEqual(list("updateCauses").compactMap { str($0["label"]) }, ActivityCause.allCases.map(\.label))
        for c in list("updates") {
            let start = epoch(c["start"])!, end = epoch(c["end"]), total = int(c["total"]) ?? -1, causes = ints(c["causes"])
            let name = str(c["name"]) ?? ""
            XCTAssertEqual(PowerReport.updatesPage(start: start, end: end, total: total, causes: causes), str(c["page"]), name)
            XCTAssertEqual(PowerReport.updatesLine(start: start, end: end, total: total, causes: causes), str(c["line"]), name)
        }
    }

    func test_updatesCountedWithTheRide() {
        let l = log()
        l.activityUpdate(at: base - 10, cause: .say)                     // no ride on: the day only
        l.rideStart(at: base)
        l.activityUpdate(at: base + 1, cause: .say)
        l.activityUpdate(at: base + 2, cause: .meaningful)
        l.activityUpdate(at: base + 3, cause: .meaningful)
        l.activityUpdate(at: base + 4)
        let r = l.rideEnd(at: base + 600)!
        XCTAssertEqual(r.activityUpdates, 4)
        XCTAssertEqual(r.updates, ["say": 1, "meaningful": 2])
        XCTAssertEqual(PowerReport.updatesPage(r), "4 lock-screen updates · 0.4/min · status 1, times and stops 2")
        XCTAssertEqual(l.snapshot(at: base + 700).days.map(\.activityUpdates).reduce(0, +), 5)
    }

    func test_phoneMeters() {
        XCTAssertEqual(list("osKeys").compactMap { str($0["key"]) }, PowerReport.osKeys.map(\.key))
        XCTAssertEqual(list("osKeys").compactMap { str($0["label"]) }, PowerReport.osKeys.map(\.label))
        XCTAssertEqual(list("osKeys").compactMap { str($0["unit"]) }, PowerReport.osKeys.map(\.unit.rawValue))
        for c in list("os") { XCTAssertEqual(PowerReport.osLine(nums(c["os"])), str(c["line"]), str(c["name"]) ?? "") }
    }

    func test_dayLinesDue() {
        for c in list("dayDue") {
            let days = (c["days"] as? [String]) ?? []
            let today = str(c["today"]) ?? ""
            let due = PowerReport.dayDue(days, through: str(c["through"]), today: today)
            XCTAssertEqual(due, (c["due"] as? [String]) ?? ["?"], "\(c)")
            XCTAssertEqual(due.map { PowerReport.ago($0, today: today) }, ((c["ago"] as? [NSNumber]) ?? []).map(\.intValue), "\(c)")
        }
    }

    private func day(_ o: [String: Any]) -> BatteryDay {
        var d = BatteryDay(day: "2001-01-01")
        d.gps = nums(o["gps"]); d.net = net(o["net"])
        d.bursts = int(o["bursts"]) ?? 0; d.cpu = num(o["cpu"]) ?? 0; d.foreground = num(o["foreground"]) ?? 0; d.background = num(o["background"]) ?? 0
        d.activityUpdates = int(o["activityUpdates"]) ?? 0; d.checks = int(o["checks"]) ?? 0
        d.drop = num(o["drop"]) ?? 0; d.unplugged = num(o["unplugged"]) ?? 0; d.offDrop = num(o["offDrop"]) ?? 0; d.offUnplugged = num(o["offUnplugged"]) ?? 0
        d.skipped = int(o["skipped"]) ?? 0; d.starts = int(o["starts"]) ?? 0; d.circleSets = int(o["circleSets"]) ?? 0
        d.circles = int(o["circles"]) ?? 0; d.circleFires = int(o["circleFires"]) ?? 0
        d.wakes = ints(o["wakes"]); d.os = nums(o["os"]); d.apps = (o["apps"] as? [String]) ?? []
        return d
    }

    func test_dayLines() {
        XCTAssertEqual(list("gpsReasons").compactMap { str($0["key"]) }, GPSReason.allCases.map(\.rawValue))
        XCTAssertEqual(list("gpsReasons").compactMap { str($0["label"]) }, GPSReason.allCases.map(\.label))
        XCTAssertFalse(list("day").isEmpty)
        for c in list("day") {
            XCTAssertEqual(PowerReport.dayLine(day(obj(c["day"])), ago: int(c["ago"]) ?? -1, longRides: flag(c["longRides"]) ?? false),
                           str(c["line"]), str(c["name"]) ?? "")
        }
        XCTAssertEqual(PowerReport.agoWords(0), "today")
        XCTAssertEqual(PowerReport.agoWords(4), "4 days ago")
    }

    /// The day line's part of what it asked for: the top 5 kinds by bytes, each with its count and size.
    func test_askedDay() {
        XCTAssertFalse(list("askedDay").isEmpty)
        for c in list("askedDay") { XCTAssertEqual(PowerReport.askedDay(net(c["net"])), str(c["part"]), str(c["name"]) ?? "") }
    }

    /// The log writes each finished day's line once, at the first flush of a new day (none written yet: only the latest).
    func test_dayLinesFromTheLog() {
        let box = Box()
        let l = log(box, app: "0.56.0 (238)")
        let d1 = base, d2 = base + 86_400, d3 = base + 2 * 86_400
        l.request(.plan, body: 1000, at: d1)
        XCTAssertTrue(l.dayLinesDue(at: d1 + 60, longRides: true).isEmpty)
        l.request(.plan, body: 1000, at: d2)
        let first = l.dayLinesDue(at: d2 + 60, longRides: true)
        XCTAssertEqual(first.count, 1)
        XCTAssertTrue(first.first?.hasPrefix("day · yesterday · GPS full 0 min") ?? false, first.first ?? "")
        XCTAssertTrue(first.first?.hasSuffix(" · long rides saver on · version 0.56.0 (238)") ?? false, first.first ?? "")
        XCTAssertTrue(l.dayLinesDue(at: d2 + 120, longRides: true).isEmpty)
        l.flush(at: d2 + 130)
        let again = log(box, app: "0.56.0 (238)")
        XCTAssertTrue(again.dayLinesDue(at: d2 + 200, longRides: true).isEmpty)
        let next = again.dayLinesDue(at: d3 + 10, longRides: false)
        XCTAssertEqual(next.count, 1)
        XCTAssertTrue(next.first?.contains("1 requests") ?? false)
        XCTAssertTrue(next.first?.contains("long rides saver off") ?? false)
    }

    /// The day lines are handed out once and count as written only once they're kept (the field log written): handed out
    /// meanwhile, none again; not kept before the app stopped, due again at the next start.
    func test_dayLinesKeptBeforeWritten() {
        let box = Box()
        let l = log(box, app: "0.56.0 (238)")
        let d1 = base, d2 = base + 86_400
        l.request(.plan, body: 1000, at: d1)
        l.request(.plan, body: 1000, at: d2)
        let first = l.dayLinesPending(at: d2 + 60, longRides: true)
        XCTAssertEqual(first.lines.count, 1)
        XCTAssertEqual(first.through, l.dayKey(d1))
        XCTAssertTrue(l.dayLinesPending(at: d2 + 61, longRides: true).lines.isEmpty)      // (the field log's flush comes back)
        l.flush(at: d2 + 62)
        let again = log(box, app: "0.56.0 (238)")                                         // stopped before they were kept
        XCTAssertEqual(again.dayLinesPending(at: d2 + 120, longRides: true).lines, first.lines)
        again.dayLinesKept(l.dayKey(d1))
        XCTAssertNil(again.dayLinesPending(at: d2 + 130, longRides: true).through)
        again.flush(at: d2 + 140)
        XCTAssertTrue(log(box).dayLinesDue(at: d2 + 200, longRides: true).isEmpty)
        // an older day kept later never moves the mark back
        again.dayLinesKept("2000-01-01")
        XCTAssertEqual(again.snapshot(at: d2 + 210).dayLines, l.dayKey(d1))
    }

    /// The battery's last reading and the last ride's end are kept with the log: a span between two runs of the app counts
    /// (outside rides too); after a run that stopped during a ride, that span isn't counted.
    func test_batteryAcrossRuns() {
        let box = Box()
        let a = log(box)
        a.battery(level: 0.9, unplugged: true, at: base)
        a.flush(at: base + 1)
        let b = log(box)
        b.battery(level: 0.88, unplugged: true, at: base + 3600)
        let d = b.snapshot(at: base + 3601).days.last!
        XCTAssertEqual(d.drop, 2, accuracy: 1e-6)
        XCTAssertEqual(d.offDrop, 2, accuracy: 1e-6)
        XCTAssertEqual(d.offUnplugged, 3600, accuracy: 1e-6)
        b.rideStart(at: base + 3700)
        b.battery(level: 0.87, unplugged: true, at: base + 4000)
        b.flush(at: base + 4001)                                               // stopped during the ride
        let c = log(box)
        c.battery(level: 0.80, unplugged: true, at: base + 7200)
        let e = c.snapshot(at: base + 7201).days.last!
        XCTAssertEqual(e.drop, 3, accuracy: 1e-6)                              // 2 before, 1 in the ride: not the 7 after
        XCTAssertEqual(e.offDrop, 2, accuracy: 1e-6)
        // a ride that ended: the span it ended in isn't outside rides, the next one is
        c.rideStart(at: base + 7300)
        c.rideEnd(at: base + 7400)
        c.flush(at: base + 7401)
        let f = log(box)
        f.battery(level: 0.79, unplugged: true, at: base + 9000)
        f.battery(level: 0.78, unplugged: true, at: base + 10_000)
        let g = f.snapshot(at: base + 10_001).days.last!
        XCTAssertEqual(g.drop, 5, accuracy: 1e-6)
        XCTAssertEqual(g.offDrop, 3, accuracy: 1e-6)
    }

    /// The ride's cost line's new tail; the iPhone has no charge counter, so the cases with mAh are Android's.
    func test_rideTail() {
        var checked = 0
        for c in list("rideTail") where c["mAh"] == nil {
            var r = RideCost(start: epoch(c["start"])!)
            r.end = epoch(c["end"])
            r.app = str(c["app"])
            r.activityUpdates = int(c["total"]) ?? 0
            r.updates = ints(c["causes"])
            r.os = nums(c["os"])
            XCTAssertEqual(PowerReport.rideTail(r), str(c["tail"]), str(c["name"]) ?? "")
            checked += 1
        }
        XCTAssertGreaterThan(checked, 0)
        // what the iPhone writes: the updates by cause, the version
        var r = RideCost(start: Date(timeIntervalSince1970: 0))
        r.end = Date(timeIntervalSince1970: 1200)
        r.activityUpdates = 10
        r.updates = ["say": 2, "meaningful": 6, "stale": 2]
        r.app = "0.56.0 (238)"
        XCTAssertEqual(PowerReport.rideTail(r), " · updates 0.5/min (status 2, times and stops 6, kept fresh 2) · version 0.56.0 (238)")
    }

    func test_rideCarriesItsVersion() {
        let l = log(app: "0.56.0 (238)")
        l.rideStart(at: base, battery: 0.8)
        l.request(.trip, body: 1000, at: base + 60)
        let r = l.rideEnd(at: base + 1200, battery: 0.78)!
        XCTAssertEqual(r.app, "0.56.0 (238)")
        XCTAssertTrue(BatteryReport.fieldLine(r, timeZone: cal.timeZone).hasSuffix(" · version 0.56.0 (238)"))
        XCTAssertEqual(l.snapshot(at: base + 1300).days.last?.apps, ["0.56.0 (238)"])
        // an older ride (no version): "?"
        XCTAssertTrue(BatteryReport.fieldLine(RideCost(start: base), timeZone: cal.timeZone).hasSuffix(" · version ?"))
    }

    func test_sharedLinesSurviveTheScrub() {
        let lines = ((v["scrub"] as? [String]) ?? []) + list("watches").compactMap { str($0["line"]) }
            + list("watchLog").compactMap { str($0["line"]) } + list("day").compactMap { str($0["line"]) }
            + list("askedDay").compactMap { str($0["part"]) }.filter { !$0.isEmpty }
        XCTAssertGreaterThanOrEqual(lines.count, 10)
        for l in lines { XCTAssertEqual(LogScrub.line(l, known: LogScrubKnown()), l) }
        // and the log's own lines are scrubbed as any: a place the phone knows goes
        let line = PowerReport.dayLine(day(obj(list("day").first?["day"])), ago: 1, longRides: true)
        XCTAssertEqual(LogScrub.line(line, known: LogScrubKnown(homes: ["Kerkstraat 12"])), line)
        for w in ["lat ", "lon ", "lat:", "lon:", "[coord]", "[id]", "[link]"] { XCTAssertFalse(line.contains(w), w) }
        // the iPhone's own: a ride's cost line with its tail, a watch from the log
        var r = RideCost(start: base)
        r.end = base + 1500
        r.gps = ["best": 400, "hundredMetres": 1100]
        r.activityUpdates = 12
        r.updates = ["say": 2, "meaningful": 7, "look": 1, "stale": 2]
        r.app = "0.56.0 (238)"
        let cost = BatteryReport.fieldLine(r, timeZone: cal.timeZone)
        XCTAssertEqual(LogScrub.line(cost, known: LogScrubKnown()), cost)
        XCTAssertTrue(cost.contains(" · updates 0.5/min (status 2, times and stops 7, distance only 1, kept fresh 2) · version 0.56.0 (238)"), cost)
    }

    // MARK: the iPhone's own

    /// The cause of an update that goes: the very decision the trip makes (`ActivityCadence`, then `LiveStale`), named.
    func test_causeOfAnUpdate() {
        XCTAssertEqual(ActivityCause.of(.say, near: false, sinceLast: 1, refreshDue: false), .say)
        XCTAssertEqual(ActivityCause.of(.meaningful, near: true, sinceLast: 1000, refreshDue: false), .meaningful)
        XCTAssertEqual(ActivityCause.of(.look, near: true, sinceLast: 1000, refreshDue: true), .look)
        XCTAssertNil(ActivityCause.of(.none, near: true, sinceLast: 1000, refreshDue: false))
        XCTAssertEqual(ActivityCause.of(.none, near: true, sinceLast: 1000, refreshDue: true), .stale)
        XCTAssertNil(ActivityCause.of(.meaningful, near: false, sinceLast: 1, refreshDue: false))           // too soon: nothing goes
        XCTAssertEqual(ActivityCause.of(.meaningful, near: false, sinceLast: 1, refreshDue: true), .stale)
        for c in [ActivityCadence.Change.none, .look, .meaningful, .say] {
            for near in [false, true] {
                for since in [0.0, 5, 20, 60, 200, 1000] {
                    for refresh in [false, true] {
                        let goes = refresh || ActivityCadence.send(c, near: near, sinceLast: since)
                        XCTAssertEqual(ActivityCause.of(c, near: near, sinceLast: since, refreshDue: refresh) != nil, goes)
                    }
                }
            }
        }
    }

    func test_watchKindOfReason() {
        XCTAssertEqual(WatchKind.of(.fastest), .beforeTrip)
        XCTAssertEqual(WatchKind.of(.lineWatch), .lineWatch)
        XCTAssertEqual(WatchKind.of(.regionLook), .autoLook)
        for r in [GPSReason.ride, .change, .home, .walk] { XCTAssertNil(WatchKind.of(r)) }
        XCTAssertNil(WatchKind.of(nil))
    }

    /// M5: behind the screen counts only while the app really runs (the trip's GPS, a ride, a background task); the
    /// rest of the time behind it sleeps, kept apart.
    func test_behindRunningOrAsleep() {
        XCTAssertNil(BehindRule.bucket(foreground: nil, running: true))
        XCTAssertEqual(BehindRule.bucket(foreground: true, running: false), BehindRule.front)
        XCTAssertEqual(BehindRule.bucket(foreground: false, running: true), BehindRule.running)
        XCTAssertEqual(BehindRule.bucket(foreground: false, running: false), BehindRule.asleep)
        let l = log()
        l.scene(foreground: true, at: base)                                   // 600 s on screen
        l.scene(foreground: false, at: base + 600)                            // 300 s asleep
        l.gps("trip", mode: .best, reason: .fastest, at: base + 900)          // 300 s running (the trip's GPS)
        l.gps("trip", mode: nil, reason: nil, at: base + 1200)                // 300 s asleep
        l.keep("task", true, at: base + 1500)                                 // 30 s running (a background refresh)
        l.keep("task", false, at: base + 1530)                                // 270 s asleep
        l.rideStart(at: base + 1800)                                          // 600 s running (a ride)
        l.rideEnd(at: base + 2400)                                            // 100 s asleep
        let d = l.snapshot(at: base + 2500).days.last!
        XCTAssertEqual(d.foreground, 600, accuracy: 1e-9)
        XCTAssertEqual(d.background, 930, accuracy: 1e-9)
        XCTAssertEqual(d.suspended, 970, accuracy: 1e-9)
        let bg = BatteryReport.bars(d).first { $0.title == "Background" }!
        XCTAssertEqual(bg.value, "16 min")
        XCTAssertEqual(bg.detail, "on screen 10 min · asleep 16 min")
    }

    /// MetricKit's payloads are what's new in their stretch already: added to the day they came, never to a ride.
    func test_phoneMetersToTheDayTheyCame() {
        let l = log()
        l.os(added: ["gps": 600, "cpu": 40, "cellular": 1_048_576], at: base)
        l.rideStart(at: base + 10)
        l.os(added: ["gps": 300, "cpu": .nan, "audio": -5], at: base + 600)
        let r = l.rideEnd(at: base + 700)!
        let d = l.snapshot(at: base + 800).days.last!
        XCTAssertEqual(d.os, ["gps": 900, "cpu": 40, "cellular": 1_048_576])
        XCTAssertNil(r.os)
        XCTAssertEqual(PowerReport.osLine(d.os), "phone: GPS 15 min, CPU 40 s, mobile data 1.0 MB")
        l.os(added: [:], at: base + 900)
        XCTAssertEqual(l.snapshot(at: base + 900).days.count, 1)
    }

    /// A background refresh runs 30 s at most (`BatteryLog.keepMost`): one whose end never came (iOS stopped it and put the
    /// app to sleep) is asleep from then on, and its late end adds nothing. One that ended in time counts as it ran; the
    /// trip's GPS keeps the app running past the limit.
    func test_backgroundTaskRunsThirtySecondsAtMost() {
        let l = log()
        l.scene(foreground: false, at: base)                                  // 100 s asleep
        l.keep("task", true, at: base + 100)                                  // 30 s running, then asleep
        var d = l.snapshot(at: base + 3700).days.last!
        XCTAssertEqual(d.background, 30, accuracy: 1e-9)
        XCTAssertEqual(d.suspended, 3670, accuracy: 1e-9)
        l.keep("task", false, at: base + 3700)                                // late: nothing more
        l.scene(foreground: true, at: base + 3800)
        d = l.snapshot(at: base + 3900).days.last!
        XCTAssertEqual(d.background, 30, accuracy: 1e-9)
        XCTAssertEqual(d.suspended, 3770, accuracy: 1e-9)
        XCTAssertEqual(d.foreground, 100, accuracy: 1e-9)
        l.scene(foreground: false, at: base + 4000)
        l.keep("task", true, at: base + 4000)                                 // 10 s running
        l.keep("task", false, at: base + 4010)                                // 90 s asleep
        l.keep("task", true, at: base + 4100)                                 // 100 s running: past its 30 s, the GPS on
        l.gps("trip", mode: .best, reason: .lineWatch, at: base + 4110)
        l.gps("trip", mode: nil, reason: nil, at: base + 4200)                // 100 s asleep
        d = l.snapshot(at: base + 4300).days.last!
        XCTAssertEqual(d.foreground, 200, accuracy: 1e-9)
        XCTAssertEqual(d.background, 140, accuracy: 1e-9)
        XCTAssertEqual(d.suspended, 3960, accuracy: 1e-9)
    }

    /// A wake counts only when it woke the app: not while a ride or a watch has kept it running behind the screen for a
    /// while (a region crossed on the way, the ride's backstop); a start behind the screen only when no other reason came
    /// in that run (it was that one's start).
    func test_wakeOnlyWhenItWoke() {
        let l = log()
        l.scene(foreground: false, at: base)                                  // asleep behind the screen
        l.wake(.regionExit, front: false, at: base + 100)                     // it woke the app: counted
        l.gps("trip", mode: .best, reason: .regionLook, at: base + 100)       // the look after leaving a place
        l.wake(.regionEnter, front: false, at: base + 400)                    // running all along: not counted
        l.rideStart(at: base + 500)
        l.wake(.backstop, front: false, at: base + 1000)                      // the ride runs: not counted
        l.rideEnd(at: base + 1500)
        l.gps("trip", mode: nil, reason: nil, at: base + 1500)                // asleep again
        l.wake(.refresh, front: false, at: base + 2000)                       // counted
        l.keep("task", true, at: base + 2000)
        l.wake(.launch, front: false, at: base + 2003)                        // the refresh's start: not one of its own
        XCTAssertEqual(l.snapshot(at: base + 2100).days.last?.wakes, ["regionExit": 1, "refresh": 1])
        // a fresh run with a line watch on from its start: the region event that started it counts, the start not again
        let fresh = log()
        fresh.gps("trip", mode: .hundredMetres, reason: .lineWatch, at: base)
        fresh.scene(foreground: false, at: base)
        fresh.wake(.regionExit, front: false, at: base + 2)
        fresh.wake(.launch, front: false, at: base + 3)
        XCTAssertEqual(fresh.snapshot(at: base + 10).days.last?.wakes, ["regionExit": 1])
        // a start behind the screen no other reason explains
        let bare = log()
        bare.scene(foreground: false, at: base)
        bare.wake(.launch, front: false, at: base + 3)
        XCTAssertEqual(bare.snapshot(at: base + 10).days.last?.wakes, ["launch": 1])
        // the reasons the iPhone counts are its own in the shared list
        for r in WakeReason.iPhone {
            let e = list("wakeReasons").first { str($0["key"]) == r.rawValue }
            XCTAssertTrue(((e?["platforms"] as? [String]) ?? []).contains("ios"), r.rawValue)
        }
        // (0.56.1, power P2) and the other way: each reason the shared list gives the iPhone is one it counts (widget
        // reloads are Android's only: the iPhone's widgets refresh in their own extension)
        let ios: [String] = list("wakeReasons").filter { (($0["platforms"] as? [String]) ?? []).contains("ios") }.compactMap { str($0["key"]) }
        XCTAssertEqual(Set(ios), Set(WakeReason.iPhone.map(\.rawValue)))
        XCTAssertFalse(ios.contains("widget"))
    }

    /// Battery & data cleared during a watch: the watch goes on from then (its kind kept), and so does the GPS; nothing
    /// from before the clear is counted again.
    func test_clearKeepsTheWatchOn() {
        let l = log(app: "0.56.0 (238)")
        l.watchStart(.lineWatch, at: base)
        l.gps("trip", mode: .best, reason: .lineWatch, at: base)
        l.request(.ovapi, body: 1000, at: base + 10)
        l.clear(at: base + 600)
        let s = l.snapshot(at: base + 600)
        XCTAssertEqual(s.watch?.kind, "lineWatch")
        XCTAssertEqual(s.watch?.start, base + 600)
        XCTAssertEqual(s.watch?.app, "0.56.0 (238)")
        XCTAssertEqual(s.days.map(\.gpsTotal).reduce(0, +), 0, accuracy: 1e-9)
        l.request(.ovapi, body: 2000, at: base + 700)
        let w = l.watchEnd(at: base + 900)!
        XCTAssertEqual(w.seconds, 300, accuracy: 1e-9)
        XCTAssertEqual(w.fullGPS, 300, accuracy: 1e-9)
        XCTAssertEqual(w.requests, 1)
        XCTAssertEqual(l.snapshot(at: base + 900).days.last?.gpsTotal ?? 0, 300, accuracy: 1e-9)
    }

    /// MetricKit's payloads go to the day they cover while that day's line hasn't gone (nor been handed out), with the
    /// version they were for; else to the day they came. Several at once stay apart.
    func test_phoneMetersToTheDayTheyCover() {
        let l = log(app: "0.56.1 (239)")
        let day: TimeInterval = 86_400
        l.request(.plan, body: 10, at: base - 3 * day)
        XCTAssertEqual(l.dayLinesDue(at: base - 2 * day, longRides: true).count, 1)     // that day's line went
        l.os(added: ["gps": 60], at: base + 600, from: base - 2 * day, to: base - day, version: "0.56.0 (238)")
        l.os(added: ["gps": 120], at: base + 600, from: base - day, to: base)
        l.os(added: ["gps": 30], at: base + 600, from: base - 3 * day, to: base - 2 * day, version: "0.55.9 (237)")
        l.os(added: ["cpu": 5], at: base + 600, from: base, to: base + 300)              // today's: today
        let s = l.snapshot(at: base + 700)
        let keys = s.days.map(\.day)
        XCTAssertEqual(keys, ["2001-03-01", "2001-03-02", "2001-03-03", "2001-03-04"])
        XCTAssertEqual(s.days[0].os, [:])
        XCTAssertEqual(s.days[1].os, ["gps": 60])
        XCTAssertEqual(s.days[1].apps, ["0.56.0 (238)"])
        XCTAssertEqual(s.days[2].os, ["gps": 120])
        XCTAssertEqual(s.days[2].apps, ["0.56.1 (239)"])
        XCTAssertEqual(s.days[3].os, ["gps": 30, "cpu": 5])
        XCTAssertEqual(s.days[3].apps, ["0.55.9 (237)", "0.56.1 (239)"])
        let due = l.dayLinesPending(at: base + 700, longRides: true)
        XCTAssertEqual(due.through, "2001-03-03")
        XCTAssertEqual(due.lines.count, 2)
        XCTAssertTrue(due.lines[0].contains(" · phone: GPS 1 min · "), due.lines[0])
        XCTAssertTrue(due.lines[0].hasSuffix(" · version 0.56.0 (238)"), due.lines[0])
        // handed out, not kept yet: a late one for that day goes to today
        l.os(added: ["gps": 6], at: base + 800, from: base - day, to: base)
        XCTAssertEqual(l.snapshot(at: base + 800).days.last?.os["gps"], 36)
        // the field mapping: the GPS chip is navigation, best and 10 m; only what the phone gave
        XCTAssertEqual(PowerReport.phoneGPS(navigation: 10, best: 20, tenMetres: 30, hundredMetres: 400, kilometre: 500, threeKilometres: 600), 60)
        XCTAssertEqual(PowerReport.phoneFigures(gps: 60, cpu: nil, background: 5, audio: nil, cellular: 100),
                       ["gps": 60, "background": 5, "cellular": 100])
        XCTAssertEqual(PowerReport.phoneFigures(gps: nil, cpu: nil, background: nil, audio: nil, cellular: nil), [:])
    }

    /// Every request and its real bytes count to the watch on; its radio wakes only when the radio woke.
    func test_watchCountsRequests() {
        let l = log(app: "0.56.0 (238)")
        l.request(.plan, body: 500, at: base)                                 // before the watch: not its
        XCTAssertNil(l.watchEnd(at: base + 1))
        l.watchStart(.lineWatch, at: base + 100, battery: 0.6)
        l.gps("trip", mode: .hundredMetres, reason: .lineWatch, at: base + 100)
        l.request(.ovapi, body: 200_000, at: base + 200)
        l.request(.ovapi, body: 200_000, at: base + 205)                      // the radio still up
        l.wire(.ovapi, bytes: 150_000, mobile: true, at: base + 205)
        l.battery(level: 0.6, unplugged: false, at: base + 300)               // plugged in meanwhile
        XCTAssertNil(l.watchEnd(at: base + 400, kind: .beforeTrip))           // not that one
        let w = l.watchEnd(at: base + 700, battery: 0.61)!
        XCTAssertEqual(w.kind, "lineWatch")
        XCTAssertEqual(w.requests, 2)
        XCTAssertEqual(w.bursts, 1)
        XCTAssertEqual(w.mobile, 150_000)
        XCTAssertEqual(w.cheap, 600, accuracy: 1e-9)
        XCTAssertFalse(w.unplugged)
        XCTAssertEqual(PowerReport.watchDetail(w), "mobile 146 KB · CPU 0 min · charging")
        XCTAssertEqual(w.app, "0.56.0 (238)")
        // a new watch ends the one on
        l.watchStart(.beforeTrip, at: base + 800)
        let ended = l.watchStart(.autoLook, at: base + 900)
        XCTAssertEqual(ended?.kind, "beforeTrip")
        XCTAssertEqual(l.snapshot(at: base + 950).watch?.kind, "autoLook")
    }

    /// A log saved by an older version (none of the new counts) reads as it was; the new ones come back after a write.
    func test_oldFilesStillRead() throws {
        let box = Box()
        box.data = Data(#"{"days":[{"day":"2001-01-01","gps":{},"net":{},"bursts":2,"burstSeconds":0,"cpu":0,"foreground":0,"background":0,"activityUpdates":0,"checks":0,"drop":3,"unplugged":3600}],"rides":[{"start":1,"end":61,"legs":1,"unplugged":true,"gps":{},"body":0,"wire":0,"mobile":0,"measured":0,"checks":2,"activityUpdates":0,"cpu":0}]}"#.utf8)
        let l = log(box, app: "0.56.0 (238)")
        let s = l.snapshot(at: base)
        XCTAssertEqual(s.days.first?.bursts, 2)
        XCTAssertEqual(s.days.first?.skipped, 0)
        XCTAssertEqual(s.days.first?.apps, [])
        XCTAssertEqual(s.rides.first?.checks, 2)
        XCTAssertNil(s.rides.first?.app)
        XCTAssertNil(s.rides.first?.updates)
        XCTAssertTrue(s.watches.isEmpty)
        l.watchStart(.beforeTrip, at: base)
        l.watchEnd(at: base + 60)
        l.wake(.widget, front: false, at: base + 61)
        l.flush(at: base + 62)
        let again = log(box).snapshot(at: base + 63)
        XCTAssertEqual(again.watches.count, 1)
        XCTAssertEqual(again.days.last?.wakes, ["widget": 1])
        XCTAssertEqual(again.days.last?.apps, ["0.56.0 (238)"])
        XCTAssertNil(again.watch)
    }
}
