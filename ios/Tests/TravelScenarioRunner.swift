import XCTest

/// The scenario runner (VECTORS-PLAN 4.1-4.3, 7.1), the same rules as Android's TravelScenarioTest: the events of a
/// scenario through `TC.step` from a fresh state, every invariant after every event (inside `step`), the expectations
/// on the canonical frame, the effects and the log lines, in `normal` and `sparse` mode. Returns the failures as lines.
enum TravelScenarioRunner {
    /// One event of a scenario file: its time, its place in the file, its kind (`watch`, `clock`, …) and its payload.
    struct Event {
        let t: Double
        let index: Int
        let kind: String
        let payload: Any
    }

    /// What one step gave, as JSON values (and the frame itself, for the `project.*` paths).
    struct Result {
        let t: Double
        let core: TC.Frame
        let frame: [String: Any]
        let effects: [[String: Any]]
        let logs: [String]
        let violations: [String]
    }

    /// The event kinds this core takes (S1a, S1b; S2a `look`, `startResult` and the `user` pick; S2b the `user` hand;
    /// S3a `change` and `changePatch`; S5 `dock`, `restore` and the `user` handoffs; S7 `edit`; S8a `plan`). A scenario
    /// of a shipped step with another kind fails.
    static let kinds: Set<String> = ["watch", "clock", "ride", "ridePatch", "look", "startResult", "user", "change",
                                     "changePatch", "dock", "restore", "edit", "plan"]
    /// The kinds sparse mode thins out (VECTORS-PLAN 4.3).
    static let thinned: Set<String> = ["watch", "look", "dock", "change"]

    // MARK: events and modes

    /// The events of a scenario sorted by `t`, ties in file order (4.2 rule 1).
    static func events(_ scenario: [String: Any], _ name: String) -> (list: [Event], failures: [String]) {
        let raw = scenario["events"] as? [[String: Any]] ?? []
        var out: [Event] = []
        var bad: [String] = []
        for (i, e) in raw.enumerated() {
            guard let t = TravelJSON.num(e["t"]) else {
                bad.append("\(name): event \(i) has no t")
                continue
            }
            let keys: [String] = e.keys.filter { $0 != "t" && $0 != "note" && $0 != "why" }.sorted()
            guard keys.count == 1, let kind = keys.first else {
                bad.append("\(name): event \(i) has kinds \(keys)")
                continue
            }
            out.append(Event(t: t, index: i, kind: kind, payload: e[kind] ?? NSNull()))
        }
        out.sort { ($0.t, $0.index) < ($1.t, $1.index) }
        return (out, bad)
    }

    /// Sparse mode (4.3): no `clock`; a watch/look/dock/change event less than 60 s after the last kept one of its kind
    /// goes unless its payload (other than `t`) differs from that one's; the first and last events and every other
    /// kind stay.
    static func sparse(_ list: [Event]) -> [Event] {
        var out: [Event] = []
        var last: [String: (t: Double, payload: NSDictionary?)] = [:]
        for (i, e) in list.enumerated() {
            let edge: Bool = i == 0 || i == list.count - 1
            let p: NSDictionary? = withoutT(e.payload)
            var keep = true
            if !edge {
                if e.kind == "clock" {
                    keep = false
                } else if thinned.contains(e.kind), let l = last[e.kind] {
                    let before: NSDictionary = l.payload ?? NSDictionary()
                    let same: Bool = before.isEqual(p ?? NSDictionary())
                    keep = !same || e.t - l.t >= 60
                }
            }
            if keep {
                out.append(e)
                last[e.kind] = (e.t, p)
            }
        }
        return out
    }

    private static func withoutT(_ o: Any) -> NSDictionary? {
        guard var d = o as? [String: Any] else { return nil }
        d["t"] = nil
        return d as NSDictionary
    }

    // MARK: running

    /// Every event through the core from a fresh state.
    static func run(_ list: [Event], _ name: String) -> (results: [Result], failures: [String]) {
        var s = TC.State()
        return run(list, name, state: &s)
    }

    /// (S5) Relaunch mode (VECTORS-PLAN 4.3): the events up to `after`; then a fresh state, `restore` at `after` with
    /// the last Memo the core emitted (none: an empty one), and the rest. The host keeps its own last snapshot over a
    /// relaunch, so a patch after it applies to the last whole input as before. `restored`: the restore's result.
    static func relaunch(_ list: [Event], _ name: String, after: Double)
        -> (results: [Result], restored: Int?, failures: [String]) {
        var s = TC.State()
        var out: [Result] = []
        var bad: [String] = []
        var tz = 3600
        var lastRide: [String: Any]?
        var lastChange: [String: Any]?
        var memo: TC.Memo?
        var restored: Int?
        func record(_ t: Double, _ r: TC.Step) {
            var effects: [[String: Any]] = []
            var logs: [String] = []
            for x in r.effects {
                effects.append(TravelJSON.effect(x))
                if case .log(_, let line) = x { logs.append(line) }
                if case .memo(let m) = x { memo = m }
            }
            out.append(Result(t: t, core: r.frame, frame: TravelJSON.frame(r.frame), effects: effects, logs: logs,
                              violations: r.violations.map(\.inv)))
        }
        for e in list {
            if restored == nil, e.t > after {
                s = TC.State()
                record(after, TC.step(&s, .restore(TC.RestoreIn(t: after, memo: memo ?? TC.Memo()))))
                restored = out.count - 1
            }
            guard let event = coreEvent(e, name, tz: &tz, lastRide: &lastRide, lastChange: &lastChange, &bad) else {
                continue
            }
            record(e.t, TC.step(&s, event))
        }
        return (out, restored, bad)
    }

    /// The fields of `ride.arrival` that come from the Trust's history (VECTORS-PLAN 4.3): the first frame after a
    /// relaunch may differ in these only.
    static let trustFields: [String] = ["source", "label", "live", "stale", "ageS", "asOf", "feed", "delayMin", "at"]

    /// (S6a) `dock.atStop` left out while the distance is inside the 120-200 m band: after a relaunch the bit starts
    /// again from the distance (the relaunch rule's second exception, tc-scenarios-s6a.json about).
    static func noBand(_ f: [String: Any]) -> [String: Any] {
        guard var d = f["dock"] as? [String: Any], let m = TravelJSON.num(d["metres"]), m > 120, m <= 200 else { return f }
        var out: [String: Any] = f
        d["atStop"] = nil
        out["dock"] = d
        return out
    }

    /// (S5) What relaunch mode must keep (4.3): after the restore, the same frames as the normal run (the Trust's
    /// fields of the first one aside), and no notice, start or stop twice over the run.
    static func relaunchProblems(_ rs: [Result], restored ri: Int, normal: [Result], _ name: String) -> [String] {
        var bad: [String] = []
        let after: [Result] = Array(rs[(ri + 1)...])
        let base: [Result] = ri < normal.count ? Array(normal[ri...]) : []
        if after.count != base.count {
            bad.append("\(name): \(after.count) results after the restore, normal \(base.count)")
        }
        for (i, (a, b)) in zip(after, base).enumerated() {
            var fa: [String: Any] = noBand(a.frame), fb: [String: Any] = noBand(b.frame)
            if i == 0 {
                for k in [0, 1] {
                    var f: [String: Any] = k == 0 ? fa : fb
                    if var ride = f["ride"] as? [String: Any], var arr = ride["arrival"] as? [String: Any] {
                        for x in trustFields { arr[x] = nil }
                        ride["arrival"] = arr
                        f["ride"] = ride
                    }
                    if k == 0 { fa = f } else { fb = f }
                }
            }
            let ca: String = TravelJSON.canonical(fa), cb: String = TravelJSON.canonical(fb)
            if ca != cb {
                bad.append("\(name): frame at t \(TC.Num.whole(a.t)) differs from normal: " + String(ca.prefix(600)) + " vs "
                           + String(cb.prefix(600)))
                break
            }
        }
        var seen: Set<String> = []
        for r in rs {
            for e in r.effects {
                let kind: String = e["kind"] as? String ?? ""
                guard ["notice", "startRide", "stopWatching"].contains(kind) else { continue }
                let k: String = kind + "|" + (kind == "notice" ? e["id"] as? String ?? "" : "")
                if seen.contains(k) { bad.append("\(name): \(k) twice") }
                seen.insert(k)
            }
        }
        return bad
    }

    /// Every event through the core from `s`, which is left as the last step left it (S4: the Trust's samples).
    static func run(_ list: [Event], _ name: String, state s: inout TC.State) -> (results: [Result], failures: [String]) {
        var out: [Result] = []
        var bad: [String] = []
        var tz = 3600                           // a clock event's offset: the last look's (the files' `about`)
        var lastRide: [String: Any]?            // the last RideIn as JSON, for `ridePatch`
        var lastChange: [String: Any]?          // (S3a) the last ChangeIn as JSON, for `changePatch`
        for e in list {
            guard let event = coreEvent(e, name, tz: &tz, lastRide: &lastRide, lastChange: &lastChange, &bad) else {
                continue
            }
            let r: TC.Step = TC.step(&s, event)
            var effects: [[String: Any]] = []
            var logs: [String] = []
            for x in r.effects {
                effects.append(TravelJSON.effect(x))
                if case .log(_, let line) = x { logs.append(line) }
            }
            out.append(Result(t: e.t, core: r.frame, frame: TravelJSON.frame(r.frame), effects: effects, logs: logs,
                              violations: r.violations.map(\.inv)))
        }
        return (out, bad)
    }

    private static func coreEvent(_ e: Event, _ name: String, tz: inout Int, lastRide: inout [String: Any]?,
                                  lastChange: inout [String: Any]?, _ bad: inout [String]) -> TC.Event? {
        switch e.kind {
        case "change", "changePatch":
            // (S3a) a whole ChangeIn, or a JSON merge patch (RFC 7386) on the last one; the event's `t` is the snapshot's
            var o: [String: Any]
            if e.kind == "change" {
                guard let whole = e.payload as? [String: Any] else {
                    bad.append("\(name): change event at \(e.t) is not an object")
                    return nil
                }
                o = whole
            } else {
                guard let base = lastChange, let patched = mergePatch(base, e.payload) as? [String: Any] else {
                    bad.append("\(name): changePatch at \(e.t) without a change before it")
                    return nil
                }
                o = patched
            }
            lastChange = o
            guard let c = try? TravelJSON.changeIn(o, name, t: e.t) else {
                bad.append("\(name): change event at \(e.t) does not read")
                return nil
            }
            return .change(c)
        case "ride", "ridePatch":
            // a whole RideIn, or a JSON merge patch (RFC 7386) on the last one; the event's `t` is the snapshot's
            var o: [String: Any]
            if e.kind == "ride" {
                guard let whole = e.payload as? [String: Any] else {
                    bad.append("\(name): ride event at \(e.t) is not an object")
                    return nil
                }
                o = whole
            } else {
                guard let base = lastRide, let patched = mergePatch(base, e.payload) as? [String: Any] else {
                    bad.append("\(name): ridePatch at \(e.t) without a ride before it")
                    return nil
                }
                o = patched
            }
            o["t"] = e.t
            lastRide = o
            guard let r = try? TravelJSON.rideIn(o, name, t: e.t, tz: tz) else {
                bad.append("\(name): ride event at \(e.t) does not read")
                return nil
            }
            tz = r.tz
            return .ride(r)
        case "watch":
            guard let o = e.payload as? [String: Any], let w = try? TravelJSON.watchIn(o, name, t: e.t, tz: tz) else {
                bad.append("\(name): watch event at \(e.t) does not read")
                return nil
            }
            tz = w.tz
            return .watch(w)
        case "clock":
            let zone: Int = TravelJSON.int((e.payload as? [String: Any])?["tz"]) ?? tz
            return .clock(t: e.t, tz: zone)
        case "look":
            guard let o = e.payload as? [String: Any], let l = try? TravelJSON.lookIn(o, name, t: e.t, tz: tz) else {
                bad.append("\(name): look event at \(e.t) does not read")
                return nil
            }
            tz = l.tz
            return .look(l)
        case "startResult":
            guard let o = e.payload as? [String: Any], let k = o["key"] as? String else {
                bad.append("\(name): startResult at \(e.t) has no key")
                return nil
            }
            return .startResult(TC.StartResultIn(t: e.t, key: k, refused: o["refused"] as? String))
        case "user":
            // (S2a) the gate's pick; (S2b) a start by hand; (S5) a handoff
            guard let o = e.payload as? [String: Any], let u = try? TravelJSON.userIn(o, name, t: e.t),
                  u.pick != nil || u.hand != nil || TC.Dock.isS5(u) else {
                bad.append("\(name): user event at \(e.t) has no pick, hand or handoff")
                return nil
            }
            return .user(u)
        case "dock":
            // (S5) one answer for the docked trip's way
            guard let o = e.payload as? [String: Any], let d = try? TravelJSON.dockEventIn(o, name, t: e.t) else {
                bad.append("\(name): dock event at \(e.t) does not read")
                return nil
            }
            return .dock(d)
        case "restore":
            // (S5) the Memo kept over a relaunch
            guard let o = e.payload as? [String: Any], let r = try? TravelJSON.restoreEventIn(o, name, t: e.t) else {
                bad.append("\(name): restore event at \(e.t) does not read")
                return nil
            }
            return .restore(r)
        case "edit":
            // (S7) a rebuild the host is about to make
            guard let o = e.payload as? [String: Any], let ed = try? TravelJSON.editIn(o, name, t: e.t) else {
                bad.append("\(name): edit event at \(e.t) does not read")
                return nil
            }
            return .edit(ed)
        case "plan":
            // (S8a) Plan's question and answer, a failed ask, a re-read or Plan closed
            guard let o = e.payload as? [String: Any], let p = try? TravelJSON.planIn(o, name, t: e.t) else {
                bad.append("\(name): plan event at \(e.t) does not read")
                return nil
            }
            return .plan(p)
        default:
            bad.append("\(name): an event kind this core doesn't take yet: \(e.kind)")
            return nil
        }
    }

    // MARK: expectations

    /// One expectation (4.1) against the results of a mode; nil when it holds, else why not.
    static func check(_ x: [String: Any], _ results: [Result], sparse: Bool, _ name: String) -> String? {
        let path: String = x["path"] as? String ?? ""
        let shown: String = name + ": " + TravelJSON.canonical(x)
        let negative: Bool = x["notContains"] != nil || x["notContainsKind"] != nil
        let targets: [Result]
        var window = false
        if let w = x["within"] as? [Any], w.count == 2, let a = TravelJSON.num(w[0]), let b0 = TravelJSON.num(w[1]) {
            // sparse: a positive expectation (and a count) may come up to 60 s later; a negative one keeps its window
            let b: Double = sparse && !negative ? b0 + 60 : b0
            targets = results.filter { $0.t >= a && $0.t <= b }
            window = true
            if targets.isEmpty { return shown + " · no event in the window" }
        } else if let t = TravelJSON.num(x["t"]) {
            var r: Result?
            if sparse {
                r = results.first(where: { $0.t >= t }) ?? results.last
            } else {
                r = results.last(where: { $0.t <= t })
            }
            guard let one = r else { return shown + " · no event at or before t" }
            targets = [one]
        } else {
            targets = results
            window = true
        }
        if let n = TravelJSON.int(x["count"]) {
            let got: Int = targets.reduce(0) { $0 + matches(x, path, $1) }
            return got == n ? nil : shown + " · count \(got)"
        }
        if x["once"] as? Bool == true {
            let all: Int = results.reduce(0) { $0 + matches(x, path, $1) }
            if all != 1 { return shown + " · \(all) times over the scenario" }
        }
        let held: [Bool] = targets.map { holds(x, path, $0) }
        let every: Bool = negative || !window
        let ok: Bool = every ? !held.contains(false) : held.contains(true)
        if ok { return nil }
        let at: [String] = targets.prefix(3).map { r in "t \(TC.Num.whole(r.t)): " + TravelJSON.canonical(value(path, r) ?? NSNull()) }
        return shown + " · got " + at.joined(separator: "; ")
    }

    /// The value at `path` in one result: `effects`, `log`, `violations`, a projection of the frame at `now = t`
    /// (`project.dockRide.title`), or a frame path (`watch.anchor`).
    static func value(_ path: String, _ r: Result) -> Any? {
        switch path {
        case "effects": return r.effects
        case "log": return r.logs
        case "violations": return r.violations
        case "frame", "": return r.frame
        default:
            var parts: [String] = path.split(separator: ".").map(String.init)
            var cur: Any? = r.frame
            if parts.first == "project", parts.count >= 2 {
                cur = projection(parts[1], r.core, now: r.t)
                parts = Array(parts.dropFirst(2))
            }
            for part in parts {
                // (S4) a list element by its index (`ride.stops.0.state`)
                if let list = cur as? [Any], let i = Int(part) {
                    cur = i >= 0 && i < list.count ? list[i] : nil
                } else {
                    cur = (cur as? [String: Any])?[part]
                }
            }
            return cur
        }
    }

    /// A projection (SPEC 4.5) as JSON, with the shared vectors' keys; nil: no ride in the frame, or not one of S1b's.
    static func projection(_ fn: String, _ f: TC.Frame, now: Double) -> [String: Any]? {
        func put(_ o: inout [String: Any], _ k: String, _ v: Any?) { if let x = v { o[k] = x } }
        switch fn {
        case "dockRide":
            guard let d = TC.Project.dockRide(f, now: now) else { return nil }
            var o: [String: Any] = ["title": d.title, "detail": d.detail]
            if let c = d.countdown { o["countdown"] = ["value": c.value, "unit": c.unit] }
            put(&o, "next", d.next)
            put(&o, "arrival", d.arrival)
            return o
        case "activity":
            guard let a = TC.Project.activity(f, now: now, legacyChange: nil) else { return nil }
            var o: [String: Any] = ["legTitle": a.legTitle, "progress": a.progress, "isTrain": a.isTrain]
            put(&o, "stopName", a.stopName)
            put(&o, "legTo", a.arrival)
            put(&o, "distanceText", a.distanceText)
            put(&o, "nextStop", a.next)
            put(&o, "delay", a.delay)
            put(&o, "changeText", a.changeText)
            return o
        case "notification":
            guard let n = TC.Project.notification(f, now: now) else { return nil }
            var o: [String: Any] = ["title": n.title, "parts": n.parts, "text": n.text, "progress": n.progress]
            put(&o, "chronometer", n.chronometer)
            return o
        case "rideHero":
            guard let h = TC.Project.rideHero(f, now: now) else { return nil }
            var o: [String: Any] = ["calling": h.calling]
            put(&o, "arrival", h.arrival)
            put(&o, "label", h.label)
            put(&o, "delay", h.delay)
            put(&o, "delayWords", h.delayWords)
            put(&o, "kicker", h.kicker)
            if let c = h.countdown { o["countdown"] = ["value": c.value, "unit": c.unit] }
            put(&o, "words", h.words)
            put(&o, "how", h.how)
            return o
        case "tab":
            guard let x = TC.Project.tab(f) else { return nil }
            var o: [String: Any] = ["calling": x.calling, "stale": x.stale]
            put(&o, "arrival", x.arrival)
            put(&o, "scheduled", x.scheduled)
            put(&o, "label", x.label)
            put(&o, "kicker", x.kicker)
            put(&o, "delay", x.delay)
            put(&o, "to", x.to)
            return o
        case "bus":
            // the live-bus sheet of the ride's own vehicle (tc-scenarios-s1c.json about: sheet {key: vehicle.key})
            guard let r = f.ride else { return nil }
            let b = TC.Project.bus(f, now: now, sheet: TC.Project.Sheet(key: r.vehicle.key, at: nil, live: false, delayMin: nil))
            var o: [String: Any] = ["own": b.own]
            put(&o, "arrival", b.arrival)
            put(&o, "label", b.label)
            put(&o, "kicker", b.kicker)
            put(&o, "delay", b.delay)
            put(&o, "words", b.words)
            return o
        case "next", "activityS3a", "notificationS3a", "legsS3a":
            // (S3a) projections of the full frame, null while there is no ride frame, with no legacy change text
            guard f.ride != nil else { return nil }
            return projectionS3a(fn, f, now: now)
        case "activityS4":
            // (S4) the Live Activity's stop marks (tc-project-vectors.json aboutS4)
            return ["stops": TC.Project.activityS4(f).stops]
        case "widget", "planWait", "resume":
            // (S6b) projections of the whole frame, with or without a ride frame (tc-dock-vectors.json aboutS6b)
            return projectionS6b(fn, f)
        case "friends", "liveLink":
            guard let x = fn == "friends" ? TC.Project.friends(f) : TC.Project.liveLink(f) else { return nil }
            var o: [String: Any] = [:]
            put(&o, "to", x.to)
            put(&o, "eta", x.eta)
            put(&o, "late", x.late)
            put(&o, "pageLate", x.pageLate)
            return o
        default:
            return nil
        }
    }

    /// (S6b) `project.widget` {tripKey, leaveAt, leaveWords, departure}, `planWait` {leaveIn}, `resume` {offer}; nil as
    /// the core's projection is.
    static func projectionS6b(_ fn: String, _ f: TC.Frame) -> [String: Any]? {
        switch fn {
        case "widget":
            guard let w = TC.Project.widget(f) else { return nil }
            var o: [String: Any] = ["tripKey": w.tripKey, "leaveAt": w.leaveAt, "leaveWords": w.leaveWords]
            if let d = w.departure { o["departure"] = TravelJSON.timeView(d) }
            return o
        case "planWait":
            return TC.Project.planWait(f).map { ["leaveIn": $0] }
        case "resume":
            return TC.Project.resume(f).map { ["offer": $0] }
        default:
            return nil
        }
    }

    /// (S3a) `project.next`, `activityS3a`, `notificationS3a`, `legsS3a` as JSON (tc-project-vectors.json aboutS3a), nils
    /// left out; `next` nil when there is none.
    static func projectionS3a(_ fn: String, _ f: TC.Frame, now: Double, legacy: String? = nil) -> [String: Any]? {
        func put(_ o: inout [String: Any], _ k: String, _ v: Any?) { if let x = v { o[k] = x } }
        switch fn {
        case "next":
            guard let n = TC.Project.next(f) else { return nil }
            var o: [String: Any] = ["key": n.key, "line": n.line, "kind": n.kind.rawValue, "name": n.name, "call": n.call]
            put(&o, "from", n.from)
            put(&o, "dep", n.dep)
            put(&o, "label", n.label)
            put(&o, "arr", n.arr)
            put(&o, "words", n.words)
            return o
        case "activityS3a":
            let a = TC.Project.activityS3a(f, now: now, legacyChangeText: legacy)
            var o: [String: Any] = [:]
            put(&o, "nextText", a.nextText)
            put(&o, "changeText", a.changeText)
            put(&o, "changeLeaves", a.changeLeaves)
            put(&o, "arrival", a.arrival)
            return o
        case "notificationS3a":
            let n = TC.Project.notificationS3a(f, now: now, legacyChangeLine: legacy)
            var o: [String: Any] = [:]
            put(&o, "change", n.change)
            put(&o, "end", n.end)
            return o
        case "legsS3a":
            let l = TC.Project.legsS3a(f)
            func end(_ e: TC.Project.End) -> [String: Any] {
                var o: [String: Any] = [:]
                put(&o, "dep", e.dep)
                put(&o, "end", e.end)
                return o
            }
            return ["friends": end(l.friends), "liveLink": end(l.liveLink), "tabs": end(l.tabs)]
        default:
            return nil
        }
    }

    /// JSON merge patch (RFC 7386): `null` removes a key, an object merges, anything else replaces.
    static func mergePatch(_ target: Any?, _ patch: Any) -> Any {
        guard let p = patch as? [String: Any] else { return patch }
        var out: [String: Any] = target as? [String: Any] ?? [:]
        for (k, v) in p {
            if v is NSNull { out[k] = nil } else { out[k] = mergePatch(out[k], v) }
        }
        return out
    }

    /// How many effects (containsKind, with its extra fields) or log lines (contains / prefix) of one result match.
    private static func matches(_ x: [String: Any], _ path: String, _ r: Result) -> Int {
        if let kind = (x["containsKind"] ?? x["notContainsKind"]) as? String {
            return r.effects.filter { effectMatches($0, kind, x) }.count
        }
        let lines: [String] = value(path, r) as? [String] ?? []
        if let p = x["prefix"] as? String { return lines.filter { $0.hasPrefix(p) }.count }
        if let c = (x["contains"] ?? x["eq"]) as? String { return lines.filter { $0.contains(c) }.count }
        return lines.count
    }

    /// An effect of `kind` with every extra field the expectation names (S1u: an `adoptWayOn` or `notice` effect's `id`
    /// and a notice's `title`, as Android's `TravelRunner.matches`; S3b: an `outcome` effect's outcome, toLeg and keys);
    /// `once` counts these over the whole run.
    private static func effectMatches(_ e: [String: Any], _ kind: String, _ x: [String: Any]) -> Bool {
        guard e["kind"] as? String == kind else { return false }
        for k in ["id", "why", "line", "loud", "vehicleKey", "stopKey", "callIndex", "noticeKind", "title", "body",
                  "allowLongWayRefusal", "rows", "outcome", "toLeg", "plannedKey", "boardedKey", "what", "rideKey"] {
            guard let want = x[k] else { continue }
            guard let got = e[k], same(got, want, tolerance: nil) else { return false }
        }
        return true
    }

    private static func holds(_ x: [String: Any], _ path: String, _ r: Result) -> Bool {
        let v: Any? = value(path, r)
        if let kind = x["containsKind"] as? String { return r.effects.contains { effectMatches($0, kind, x) } }
        if let kind = x["notContainsKind"] as? String { return !r.effects.contains { effectMatches($0, kind, x) } }
        if let isNull = x["isNull"] as? Bool { return (v == nil || v is NSNull) == isNull }
        if x.keys.contains("eq") {
            let want: Any = x["eq"] ?? NSNull()
            if want is NSNull { return v == nil || v is NSNull }
            guard let got = v else { return false }
            return same(got, want, tolerance: TravelJSON.num(x["±"]))
        }
        if let c = x["contains"] { return contains(v, c) }
        if let c = x["notContains"] { return !contains(v, c) }
        return false
    }

    private static func contains(_ v: Any?, _ want: Any) -> Bool {
        if let list = v as? [String], let s = want as? String { return list.contains { $0.contains(s) } }
        if let list = v as? [Any] { return list.contains { same($0, want, tolerance: nil) } }
        if let s = v as? String, let w = want as? String { return s.contains(w) }
        if let d = v as? [String: Any] { return d.values.contains { contains($0, want) } }
        return false
    }

    /// Equal JSON values: numbers within `tolerance` (whole seconds and metres otherwise), booleans, strings, and
    /// lists and objects element by element.
    static func same(_ a: Any, _ b: Any, tolerance: Double?) -> Bool {
        if TravelJSON.isBool(b) || TravelJSON.isBool(a) {
            return TravelJSON.isBool(a) && TravelJSON.isBool(b) && (a as? Bool) == (b as? Bool)
        }
        if let x = number(a), let y = number(b) { return abs(x - y) <= (tolerance ?? 0) }
        if let x = a as? String, let y = b as? String { return x == y }
        if let x = a as? [Any], let y = b as? [Any] {
            return x.count == y.count && zip(x, y).allSatisfy { same($0, $1, tolerance: tolerance) }
        }
        if let x = a as? [String: Any], let y = b as? [String: Any] {
            return Set(x.keys) == Set(y.keys) && x.keys.allSatisfy { k in same(x[k] ?? NSNull(), y[k] ?? NSNull(), tolerance: tolerance) }
        }
        return a is NSNull && b is NSNull
    }

    private static func number(_ o: Any) -> Double? {
        if TravelJSON.isBool(o) { return nil }
        if let i = o as? Int { return Double(i) }
        return (o as? NSNumber)?.doubleValue
    }

    // MARK: output (4.2 rule 5)

    /// One canonical frame per event into `<root>/ios/build/travel-out/<id>.<mode>.jsonl` (for tools/travel/compare.mjs);
    /// a failure to write is not a test failure.
    static func write(_ id: String, _ mode: String, _ results: [Result]) {
        let dir = TravelFiles.root().appendingPathComponent("ios/build/travel-out")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let text: String = results.map { TravelJSON.canonical($0.frame) }.joined(separator: "\n") + "\n"
        try? text.write(to: dir.appendingPathComponent(id + "." + mode + ".jsonl"), atomically: true, encoding: .utf8)
    }
}
