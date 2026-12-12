import XCTest

/// The travel core's unit vectors (SPEC 4.1-4.2, 4.4, 5; VECTORS-PLAN 3.1, 3.3, 3.5): docs/travel/tc-time-vectors.json
/// and (S1a) tc-watch-vectors.json and tc-inv-vectors.json, shared with Android's TravelCoreTest. One test per section; a
/// section without a test, or a test without a section, fails.
final class TravelCoreTests: XCTestCase {
    private static let timeSections: Set<String> = ["isLive", "view", "delay", "label", "hhmm", "minutesRound"]
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        v = try TravelFiles.object("tc-time-vectors.json")
    }

    func test_sections() {
        let present = Set(v.filter { $0.value is [Any] }.keys)
        XCTAssertEqual(present, Self.timeSections, "tc-time-vectors.json sections and this test's list differ")
    }

    func test_isLive() throws {
        let list = try cases("isLive")
        XCTAssertGreaterThanOrEqual(list.count, 14)
        for c in list {
            let name = c["name"] as? String ?? ""
            let i = c["in"] as? [String: Any] ?? [:]
            let t = try XCTUnwrap(num(i["t"]), name)
            let at: Double? = i.keys.contains("at") ? num(i["at"]) : t + 600
            let src: TC.TimeIn.Feed = try feed(i["source"], name)
            let org: TC.TimeIn.Origin = try origin(i["origin"], name)
            let x = TC.TimeIn(owner: "T", at: at, scheduled: nil, source: src, asOf: num(i["asOf"]), origin: org)
            let want = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(TC.Time.isLive(x, t: t), want["live"] as? Bool, name)
        }
    }

    func test_view() throws {
        let list = try cases("view")
        XCTAssertGreaterThanOrEqual(list.count, 14)
        for c in list {
            let name = c["name"] as? String ?? ""
            let i = c["in"] as? [String: Any] ?? [:]
            let t = try XCTUnwrap(num(i["t"]), name)
            let isTrain = i["isTrain"] as? Bool ?? false
            let raw = i["inputs"] as? [[String: Any]] ?? []
            var inputs: [TC.TimeIn] = []
            for r in raw {
                let x: TC.TimeIn = try timeIn(r, name)
                inputs.append(x)
            }
            let got: TC.TimeView? = TC.Time.view(inputs, t: t, isTrain: isTrain)
            guard let want = c["want"] as? [String: Any] else {
                XCTAssertNil(got, name)
                continue
            }
            guard let g = got else {
                XCTFail("\(name): no view")
                continue
            }
            check(g, want, name)
        }
    }

    func test_delay() throws {
        let list = try cases("delay")
        XCTAssertGreaterThanOrEqual(list.count, 7)
        for c in list {
            let name = c["name"] as? String ?? ""
            let i = c["in"] as? [String: Any] ?? [:]
            let at = try XCTUnwrap(num(i["at"]), name)
            let s = try XCTUnwrap(num(i["scheduled"]), name)
            let want = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(TC.Time.delayMin(at: at, scheduled: s), int(want["delayMin"]), name)
        }
    }

    func test_label() throws {
        let list = try cases("label")
        XCTAssertGreaterThanOrEqual(list.count, 13)
        for c in list {
            let name = c["name"] as? String ?? ""
            let i = c["in"] as? [String: Any] ?? [:]
            let src = try XCTUnwrap(TC.TimeView.Source(rawValue: i["source"] as? String ?? ""), name)
            let want = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(TC.Time.label(src, int(i["delayMin"])), want["label"] as? String, name)
        }
    }

    func test_hhmm() throws {
        let list = try cases("hhmm")
        XCTAssertGreaterThanOrEqual(list.count, 5)
        for c in list {
            let name = c["name"] as? String ?? ""
            let i = c["in"] as? [String: Any] ?? [:]
            let t = try XCTUnwrap(num(i["t"]), name)
            let tz = try XCTUnwrap(int(i["tz"]), name)
            let want = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(TC.Num.hhmm(t, tz), want["s"] as? String, name)
        }
    }

    /// S1b (SPEC 4.1): whole minutes from now, `floor(x + 0.5)`, never below 0; the minute value both countdowns show.
    func test_minutesRound() throws {
        let list = try cases("minutesRound")
        XCTAssertGreaterThanOrEqual(list.count, 8)
        for c in list {
            let name = c["name"] as? String ?? ""
            let i = c["in"] as? [String: Any] ?? [:]
            let at = try XCTUnwrap(num(i["at"]), name)
            let now = try XCTUnwrap(num(i["now"]), name)
            let want = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(TC.Num.minutesRound(at: at, now: now), int(want["minutes"]), name)
        }
    }

    /// TCNum's rounding (SPEC 4.1): floor(x + 0.5), not away from zero; the countdown minutes never below 0.
    func test_num() {
        XCTAssertEqual(TC.Num.round(0.5), 1)
        XCTAssertEqual(TC.Num.round(-0.5), 0)
        XCTAssertEqual(TC.Num.round(-1.5), -1)
        XCTAssertEqual(TC.Num.round(2.49), 2)
        XCTAssertEqual(TC.Num.whole(-30.0 / 60), 0)
        XCTAssertEqual(TC.Num.whole(-31.0 / 60), -1)
        XCTAssertEqual(TC.Num.minutesRound(at: 1_797_000_090, now: 1_797_000_000), 2)
        XCTAssertEqual(TC.Num.minutesRound(at: 1_796_999_000, now: 1_797_000_000), 0)
        XCTAssertEqual(TC.Num.clamp(5, 0, 3), 3)
        XCTAssertEqual(TC.Num.clamp(-1.0, 0, 3), 0)
        XCTAssertTrue(TC.Num.bytesLess("stop:a", "stop:b"))
        XCTAssertTrue(TC.Num.bytesLess("Z", "a"), "bytewise: upper case before lower case")
        XCTAssertFalse(TC.Num.bytesLess("b", "b"))
        XCTAssertEqual(TC.Num.hhmm(1_797_031_200, 3600), "00:20", "a GTFS 24:20 on the base day")
    }

    /// A bad number never traps. From S1b the host feeds values made by division (metres at a speed of 0, an arrival of
    /// now + left / speed); `Int(Double.infinity)` would crash the app mid-ride. TCNum turns NaN into 0 and a value
    /// past either end of Int into Int.max / Int.min, as Kotlin's `toLong()` does in Num.kt, so both platforms agree.
    func test_nonFinite() {
        XCTAssertEqual(TC.Num.whole(.nan), 0)
        XCTAssertEqual(TC.Num.whole(.infinity), Int.max)
        XCTAssertEqual(TC.Num.whole(-.infinity), Int.min)
        XCTAssertEqual(TC.Num.whole(1e300), Int.max)
        XCTAssertEqual(TC.Num.whole(-1e300), Int.min)
        XCTAssertEqual(TC.Num.int(-2.0), -2)
        XCTAssertEqual(TC.Num.int(9.007_199_254_740_992e15), 9_007_199_254_740_992)
        XCTAssertEqual(TC.Num.hhmm(.nan, 3600), "00:00")
        XCTAssertEqual(TC.Num.hhmm(.infinity, 3600), "15:30", "Long.MAX_VALUE.mod(86400) on Android")
        XCTAssertEqual(TC.Num.hhmm(-.infinity, 3600), "08:29", "Long.MIN_VALUE.mod(86400) on Android")
        XCTAssertEqual(TC.Num.minutesRound(at: .infinity, now: 1_797_000_000), Int.max)
        XCTAssertEqual(TC.Num.minutesRound(at: .nan, now: 1_797_000_000), 0)
        XCTAssertEqual(TC.Time.delayMin(at: .nan, scheduled: 1_797_000_000), 0)
        let bad = TC.TimeIn(owner: "T", at: .infinity, scheduled: 1_797_000_600, source: .ovapi, asOf: 1_797_000_000)
        let v = TC.Time.view([bad], t: 1_797_000_060, isTrain: false)
        // S1b (DECISIONS): a non-finite time is dropped before the view, so the trip's own timetable shows.
        XCTAssertEqual(v?.at, 1_797_000_600)
        XCTAssertEqual(v?.source, .timetable)
        XCTAssertNil(v?.ageS)
        let noAge = TC.TimeIn(owner: "T", at: 1_797_000_660, scheduled: 1_797_000_600, source: .ovapi, asOf: .nan)
        XCTAssertNotNil(TC.Time.view([noAge], t: 1_797_000_060, isTrain: false))
    }

    /// S1b (DECISIONS): every non-finite `at`, `scheduled`, `asOf` and `fetchedAt` is dropped before `Time.view`, so a
    /// value made by a division never reaches a delay or a clock text; finite values pass unchanged.
    func test_finiteBeforeView() {
        let x = TC.TimeIn(owner: "T", at: .nan, scheduled: .infinity, source: .ns, asOf: -.infinity, fetchedAt: .nan)
        let y: TC.TimeIn = TC.Time.finite([x])[0]
        XCTAssertNil(y.at)
        XCTAssertNil(y.scheduled)
        XCTAssertNil(y.asOf)
        XCTAssertNil(y.fetchedAt)
        XCTAssertNil(TC.Time.view([x], t: 1_797_000_000, isTrain: true))
        let ok = TC.TimeIn(owner: "T", at: 1_797_000_600, scheduled: 1_797_000_540, source: .ns, asOf: 1_797_000_000,
                           fetchedAt: 1_797_000_000)
        XCTAssertEqual(TC.Time.finite([ok]), [ok])
        // a live value whose `at` is infinite: not live, not lent; its schedule is the timetable
        let inf = TC.TimeIn(owner: "T", at: .infinity, scheduled: 1_797_000_540, source: .ns, asOf: 1_797_000_000)
        let v = TC.Time.view([inf, ok], t: 1_797_000_060, isTrain: true)
        XCTAssertEqual(v?.at, 1_797_000_600)
        XCTAssertEqual(v?.source, .live)
        XCTAssertEqual(v?.delayMin, 1)
        // a time made by dividing by a speed of 0
        let speed0 = TC.TimeIn(owner: "T", at: Double.infinity, scheduled: 1_797_000_540, source: .ovapi,
                               asOf: 1_797_000_000)
        XCTAssertEqual(TC.Time.view([speed0], t: 1_797_000_060, isTrain: false)?.source, .timetable)
    }

    // MARK: - watch life (SPEC 4.4, VECTORS-PLAN 3.3): docs/travel/tc-watch-vectors.json

    private static let watchSections: Set<String> = ["mayStop", "anchor", "sequence"]

    private func watchCases(_ section: String) throws -> [[String: Any]] {
        let w = try TravelFiles.object("tc-watch-vectors.json")
        return try XCTUnwrap(w[section] as? [[String: Any]], "tc-watch-vectors.json section " + section)
    }

    func test_watchSections() throws {
        let w = try TravelFiles.object("tc-watch-vectors.json")
        let present = Set(w.filter { $0.value is [Any] }.keys)
        XCTAssertEqual(present, Self.watchSections, "tc-watch-vectors.json sections and this test's list differ")
    }

    func test_mayStop() throws {
        let list = try watchCases("mayStop")
        XCTAssertGreaterThanOrEqual(list.count, 14)
        for c in list {
            let name = c["name"] as? String ?? ""
            let w: TC.WatchIn = try TravelJSON.watchIn(c["in"] as? [String: Any] ?? [:], name)
            let want = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(TC.Watch.mayStop(w), want["mayStop"] as? Bool, name)
            var s = TC.State()
            XCTAssertEqual(TC.step(&s, .watch(w)).frame.watch?.mayStop, TC.Watch.mayStop(w), name + ": the frame says the same")
        }
    }

    func test_anchor() throws {
        let list = try watchCases("anchor")
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let name = c["name"] as? String ?? ""
            let i = c["in"] as? [String: Any] ?? [:]
            let s = try XCTUnwrap(num(i["scheduled"]), name)
            let want = c["want"] as? [String: Any] ?? [:]
            XCTAssertEqual(TC.Watch.anchor(scheduled: s, live: num(i["live"])), num(want["anchor"]), name)
        }
    }

    /// Looks through `TC.step` from a fresh state: the effects (at most one `stopWatching` per docked key) and the log
    /// lines, each with its look's time, exactly; and no violation on the way.
    func test_sequence() throws {
        let list = try watchCases("sequence")
        XCTAssertGreaterThanOrEqual(list.count, 5)
        for c in list {
            let name = c["name"] as? String ?? ""
            let looks = (c["in"] as? [String: Any])?["looks"] as? [[String: Any]] ?? []
            XCTAssertFalse(looks.isEmpty, name)
            var s = TC.State()
            var effects: [[String: String]] = []
            var logs: [[String: String]] = []
            for raw in looks {
                let w: TC.WatchIn = try TravelJSON.watchIn(raw, name)
                let r: TC.Step = TC.step(&s, .watch(w))
                XCTAssertEqual(r.violations, [], "\(name) at \(w.t)")
                let at = String(TC.Num.whole(w.t))
                for e in r.effects {
                    switch e {
                    case .log(_, let line): logs.append(["t": at, "line": line])
                    case .stopWatching(let why): effects.append(["t": at, "kind": "stopWatching", "why": why])
                    default: XCTFail(name + ": a watch look gave another effect: \(e)")
                    }
                }
            }
            let want = c["want"] as? [String: Any] ?? [:]
            let wantEffects: [[String: String]] = (want["effects"] as? [[String: Any]] ?? []).map(Self.strings)
            let wantLogs: [[String: String]] = (want["logs"] as? [[String: Any]] ?? []).map(Self.strings)
            XCTAssertEqual(effects, wantEffects, name + ": effects")
            XCTAssertEqual(logs, wantLogs, name + ": logs")
        }
    }

    // MARK: - invariants (SPEC 5, VECTORS-PLAN 3.5): docs/travel/tc-inv-vectors.json

    /// One section per invariant the core checks (`TC.Inv.all`).
    func test_invSections() throws {
        let w = try TravelFiles.object("tc-inv-vectors.json")
        let present = Set(w.filter { $0.value is [Any] }.keys)
        // (S3b) an amending section (INV-14b) checks an invariant of `all` again
        let amending = Set(TC.Inv.amended.keys)
        XCTAssertTrue(amending.isSubset(of: present), "tc-inv-vectors.json has every amending section")
        XCTAssertTrue(Set(TC.Inv.amended.values).isSubset(of: Set(TC.Inv.all)), "an amended invariant is one of TC.Inv.all")
        XCTAssertEqual(present.subtracting(amending), Set(TC.Inv.all), "tc-inv-vectors.json sections and TC.Inv.all differ")
    }

    /// INV-05 (watch life): a frame and the step's effects in; the violations and the effects after the release repair
    /// (a removal only, SPEC 2.5).
    func test_inv05() throws {
        let w = try TravelFiles.object("tc-inv-vectors.json")
        let list = try XCTUnwrap(w["INV-05"] as? [[String: Any]], "tc-inv-vectors.json section INV-05")
        XCTAssertGreaterThanOrEqual(list.count, 2, "a violating and a clean case at least")
        var fired = false
        var clean = false
        for c in list {
            let name = c["name"] as? String ?? ""
            let frame: TC.Frame = try TravelJSON.frameIn(try XCTUnwrap(c["frame"] as? [String: Any], name), name)
            let effects: [TC.Effect] = try TravelJSON.effectsIn(c["effects"] as? [[String: Any]] ?? [], name)
            let want = try XCTUnwrap(c["want"] as? [String: Any], name)
            let got: [TC.Violation] = TC.Inv.check(frame: frame, effects: effects)
            XCTAssertEqual(got.map(\.inv), TravelFiles.strings(want["violations"]), name + ": violations")
            let repaired = try XCTUnwrap(want["repaired"] as? [String: Any], name + ": repaired")
            let wantEffects: [TC.Effect] = try TravelJSON.effectsIn(repaired["effects"] as? [[String: Any]] ?? [], name)
            XCTAssertEqual(TC.Inv.repair(effects: effects, violations: got), wantEffects, name + ": repaired effects")
            if got.isEmpty { clean = true } else { fired = true }
        }
        XCTAssertTrue(fired, "INV-05 has a violating case")
        XCTAssertTrue(clean, "INV-05 has a clean case")
    }

    /// S1b: INV-01, 02, 03, 04, 06, 08 on the ride; S1c: INV-07. A case may carry `used` (the inputs the arrival rests
    /// on; INV-02 is checked only with them), `shown` (the leg arrival of the surfaces it names; without it the frame's
    /// own projections) and `vehicle` (the snapshot's vehicle input; INV-07 is checked only with it). The violations,
    /// the whole repaired ride (a removal or downgrade only) and the named surfaces after the repair.
    func test_invRide() throws {
        let w = try TravelFiles.object("tc-inv-vectors.json")
        for inv in ["INV-01", "INV-02", "INV-03", "INV-04", "INV-06", "INV-07", "INV-08"] {
            let list = try XCTUnwrap(w[inv] as? [[String: Any]], "tc-inv-vectors.json section " + inv)
            var fired = false
            var clean = false
            for c in list {
                let name = inv + "/" + (c["name"] as? String ?? "")
                let frame: TC.Frame = try TravelJSON.frameIn(try XCTUnwrap(c["frame"] as? [String: Any], name), name)
                var used: [TC.TimeIn]?
                if let u = c["used"] as? [[String: Any]] { used = try u.map { try TravelJSON.timeIn($0, name) } }
                let shown: TC.Project.Shown? = try (c["shown"] as? [String: Any]).map { try Self.shown($0, name) }
                let vehicle: TC.RideIn.Vehicle? = try (c["vehicle"] as? [String: Any]).map { try TravelJSON.vehicleIn($0, name) }
                let want = try XCTUnwrap(c["want"] as? [String: Any], name)
                let got: [TC.Violation] = TC.Inv.check(frame: frame, effects: [], used: used, shown: shown, vehicle: vehicle)
                XCTAssertEqual(got.map(\.inv), TravelFiles.strings(want["violations"]), name + ": violations")
                let fixed: TC.Frame = TC.Inv.repair(frame: frame, violations: got, vehicle: vehicle)
                let repaired = try XCTUnwrap(want["repaired"] as? [String: Any], name + ": repaired")
                let wantRide: String? = (repaired["ride"] as? [String: Any]).map { TravelJSON.canonical($0) }
                XCTAssertEqual(fixed.ride.map { TravelJSON.canonical(TravelJSON.ride($0)) }, wantRide, name + ": repaired ride")
                if let x = repaired["shown"] as? [String: Any] {
                    let wantShown: TC.Project.Shown = try Self.shown(x, name)
                    let s: TC.Project.Shown = TC.Project.shown(fixed, now: Double(fixed.t)).only(wantShown.named)
                    XCTAssertEqual(s, wantShown, name + ": repaired shown")
                }
                if got.isEmpty { clean = true } else { fired = true }
            }
            XCTAssertTrue(fired, inv + " has a violating case")
            XCTAssertTrue(clean, inv + " has a clean case")
        }
    }

    /// A vector's `shown`: the surfaces it names (a JSON null: that surface showed none) and their arrivals.
    static func shown(_ x: [String: Any], _ name: String) throws -> TC.Project.Shown {
        var named: Set<TC.Project.Shown.Surface> = []
        for k in x.keys { named.insert(try XCTUnwrap(TC.Project.Shown.Surface(rawValue: k), name + ": surface " + k)) }
        return TC.Project.Shown(dockRide: TravelJSON.int(x["dockRide"]), activity: TravelJSON.int(x["activity"]),
                                notification: TravelJSON.int(x["notification"]), rideHero: TravelJSON.int(x["rideHero"]),
                                tab: TravelJSON.int(x["tab"]), friends: TravelJSON.int(x["friends"]),
                                liveLink: TravelJSON.int(x["liveLink"]), named: named)
    }

    /// A repaired stop: the effect goes, the watching goes on, and the `ride guard ·` line names the ride's short form,
    /// never its trip id.
    func test_guardOnce() {
        let a: Double = 1_797_000_000
        let w = TC.WatchIn(t: a + 1500, tz: 3600, watching: true, idle: true, dockedKey: "T305b|1797000000",
                           line: "305·0001", anchor: a + 1400, verdict: .toCome, hold: .none, movedMax: 0, deadline: nil)
        var s = TC.State()
        let r: TC.Step = TC.step(&s, .watch(w))
        XCTAssertEqual(r.violations, [])
        let stop: [TC.Effect] = [.stopWatching(why: TC.Watch.goneWhy)]
        let v: [TC.Violation] = TC.Inv.check(frame: r.frame, effects: stop)
        XCTAssertEqual(v, [TC.Violation(inv: "INV-05", key: "T305b|1797000000", detail: "verdict toCome")])
        XCTAssertEqual(TC.Inv.repair(effects: stop, violations: v), [])
        XCTAssertEqual(TC.Log.guardLine(v[0], label: w.line), "ride guard · INV-05 305·0001 · verdict toCome · keeps watching")
    }

    /// The watch's constants are Fastest trip's own (`GoPace`), and its words those of the old notice.
    func test_watchConstants() {
        XCTAssertEqual(GoPace.missedAfter, 20 * 60)
        XCTAssertEqual(GoPace.movedEnough, 300)
        XCTAssertEqual(TC.Watch.goneWhy, "the trip you waited for has gone")
    }

    /// A JSON object's values as strings (numbers as whole numbers), to compare with what the core gave.
    private static func strings(_ o: [String: Any]) -> [String: String] {
        var out: [String: String] = [:]
        for (k, v) in o {
            if let n = v as? NSNumber, !TravelJSON.isBool(v) {
                out[k] = String(TC.Num.whole(n.doubleValue))
            } else {
                out[k] = "\(v)"
            }
        }
        return out
    }

    // MARK: - reading the vectors

    private func cases(_ section: String) throws -> [[String: Any]] {
        try XCTUnwrap(v[section] as? [[String: Any]], "section " + section)
    }

    private func num(_ o: Any?) -> Double? {
        if o is NSNull { return nil }
        return (o as? NSNumber)?.doubleValue
    }

    private func int(_ o: Any?) -> Int? {
        num(o).map { Int($0) }
    }

    private func feed(_ o: Any?, _ name: String) throws -> TC.TimeIn.Feed {
        try XCTUnwrap(TC.TimeIn.Feed(rawValue: o as? String ?? ""), name + ": source")
    }

    private func origin(_ o: Any?, _ name: String) throws -> TC.TimeIn.Origin {
        try XCTUnwrap(TC.TimeIn.Origin(rawValue: o as? String ?? "fetched"), name + ": origin")
    }

    private func timeIn(_ r: [String: Any], _ name: String) throws -> TC.TimeIn {
        let kind = try XCTUnwrap(TC.TimeIn.Kind(rawValue: r["kind"] as? String ?? "arr"), name + ": kind")
        let src: TC.TimeIn.Feed = try feed(r["source"], name)
        let org: TC.TimeIn.Origin = try origin(r["origin"], name)
        return TC.TimeIn(owner: r["owner"] as? String ?? "", callIndex: int(r["callIndex"]), stopKey: r["stopKey"] as? String,
                         at: num(r["at"]), scheduled: num(r["scheduled"]), kind: kind, source: src, asOf: num(r["asOf"]),
                         origin: org, fetchedAt: num(r["fetchedAt"]))
    }

    /// Every key of `want` against the view; `null` means nil. A key this test doesn't know fails.
    private func check(_ g: TC.TimeView, _ want: [String: Any], _ name: String) {
        for (k, w) in want {
            let n = name + ": " + k
            switch k {
            case "at": XCTAssertEqual(g.at, int(w), n)
            case "scheduled": XCTAssertEqual(g.scheduled, int(w), n)
            case "source": XCTAssertEqual(g.source.rawValue, w as? String, n)
            case "feed": XCTAssertEqual(g.feed?.rawValue, w as? String, n)
            case "asOf": XCTAssertEqual(g.asOf, int(w), n)
            case "ageS": XCTAssertEqual(g.ageS, int(w), n)
            case "live": XCTAssertEqual(g.live, w as? Bool, n)
            case "stale": XCTAssertEqual(g.stale, w as? Bool, n)
            case "delayMin": XCTAssertEqual(g.delayMin, int(w), n)
            case "label": XCTAssertEqual(g.label, w as? String, n)
            default: XCTFail(n + ": a field this test doesn't know")
            }
        }
    }
}
