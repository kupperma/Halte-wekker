import XCTest

/// The shared JSON of docs/travel to and from the travel core's types, for the unit vectors and the scenario runner
/// (VECTORS-PLAN 2-4): numbers as epoch seconds and metres, `null` as nil, and the canonical frame (keys sorted, nulls
/// left out, whole numbers for times and metres) that tools/travel/compare.mjs diffs against Android's.
enum TravelJSON {
    static func num(_ o: Any?) -> Double? {
        if isBool(o) { return nil }
        return (o as? NSNumber)?.doubleValue
    }

    /// A JSON `true`/`false` (an NSNumber of 0 or 1 also casts to Bool, so the type is what tells).
    static func isBool(_ o: Any?) -> Bool {
        guard let n = o as? NSNumber else { return false }
        return CFGetTypeID(n) == CFBooleanGetTypeID()
    }

    static func int(_ o: Any?) -> Int? {
        num(o).map { TC.Num.whole($0) }
    }

    /// A JSON `true`/`false` that must be there.
    static func bool(_ o: Any?, _ what: String) throws -> Bool {
        guard isBool(o), let b = o as? Bool else { throw Missing(what: what) }
        return b
    }

    struct Missing: Error, CustomStringConvertible {
        let what: String
        var description: String { "missing or not a boolean: " + what }
    }

    /// A `WatchIn` (VECTORS-PLAN 3.3). `t` and `tz` may come from the event around it (`t`, `tz`).
    static func watchIn(_ o: [String: Any], _ name: String, t: Double? = nil, tz: Int? = nil) throws -> TC.WatchIn {
        let at: Double = try XCTUnwrap(num(o["t"]) ?? t, name + ": watch t")
        let zone: Int = int(o["tz"]) ?? tz ?? 3600
        let verdictName: String = o["verdict"] as? String ?? "toCome"
        let verdict: DueLeft.Verdict = try XCTUnwrap(DueLeft.Verdict(rawValue: verdictName), name + ": verdict " + verdictName)
        let holdName: String = o["hold"] as? String ?? "none"
        let hold: DockHold.Why = try XCTUnwrap(DockHold.Why(rawValue: holdName), name + ": hold " + holdName)
        return TC.WatchIn(t: at, tz: zone, watching: o["watching"] as? Bool ?? true, idle: o["idle"] as? Bool ?? true,
                          dockedKey: o["dockedKey"] as? String, line: o["line"] as? String ?? "", anchor: num(o["anchor"]),
                          verdict: verdict, hold: hold, movedMax: num(o["movedMax"]) ?? 0, deadline: num(o["deadline"]))
    }

    /// (S2a) A `LookIn` (SPEC 4.6). `t` and `tz` may come from the event around it.
    static func lookIn(_ o: [String: Any], _ name: String, t: Double? = nil, tz: Int? = nil) throws -> TC.LookIn {
        let at: Double = try XCTUnwrap(num(o["t"]) ?? t, name + ": look t")
        var w: TC.LookIn.Watched?
        if let x = o["watched"] as? [String: Any] {
            w = TC.LookIn.Watched(rideKey: x["rideKey"] as? String ?? "", line: x["line"] as? String ?? "",
                                  verdict: x["verdict"] as? String ?? "toCome")
        }
        var cs: [TC.LookIn.Candidate] = []
        for (i, c) in (o["candidates"] as? [[String: Any]] ?? []).enumerated() {
            cs.append(try candidate(c, name + ": candidate \(i)"))
        }
        return TC.LookIn(t: at, tz: int(o["tz"]) ?? tz ?? 3600, place: o["place"] as? String ?? "board",
                         movingMps: num(o["movingMps"]) ?? 0, movingS: num(o["movingS"]) ?? 0, roughAcc: num(o["roughAcc"]),
                         ready: o["ready"] as? Bool ?? false, watched: w, justEnded: o["justEnded"] as? [String] ?? [],
                         timetableAllowed: o["timetableAllowed"] as? Bool ?? false, target: o["target"] as? String,
                         candidates: cs, pick: o["pick"] as? String)
    }

    /// (S2a) One candidate of a look (SPEC 4.6); missing flags are false, a missing `callsAtTarget` unknown.
    static func candidate(_ c: [String: Any], _ name: String) throws -> TC.LookIn.Candidate {
        let kindName: String = c["kind"] as? String ?? "bus"
        let kind: TC.Kind = try XCTUnwrap(TC.Kind(rawValue: kindName), name + ": kind " + kindName)
        let evName: String = c["evidence"] as? String ?? "speed"
        let ev: TC.LookIn.Evidence = try XCTUnwrap(TC.LookIn.Evidence(rawValue: evName), name + ": evidence " + evName)
        let callsName: String = c["callsAtTarget"] as? String ?? "unknown"
        let calls: TC.RideFrame.Calls = try XCTUnwrap(TC.RideFrame.Calls(rawValue: callsName), name + ": callsAtTarget " + callsName)
        return TC.LookIn.Candidate(key: try XCTUnwrap(c["key"] as? String, name + ": key"), line: c["line"] as? String ?? "",
                                   kind: kind, evidence: ev, costS: num(c["costS"]), fail: c["fail"] as? String,
                                   gpsAgeS: num(c["gpsAgeS"]), movesWithYou: c["movesWithYou"] as? Bool ?? false,
                                   onYourRoad: c["onYourRoad"] as? Bool ?? false, planned: c["planned"] as? Bool ?? false,
                                   docked: c["docked"] as? Bool ?? false, nearStop: c["nearStop"] as? Bool ?? false,
                                   callsAtTarget: calls, source: c["source"] as? String ?? "")
    }

    // MARK: the canonical frame

    /// The frame as a JSON object: keys as in SPEC 3.3, nils left out.
    static func frame(_ f: TC.Frame) -> [String: Any] {
        var out: [String: Any] = ["t": f.t]
        if let w = f.watch { out["watch"] = watch(w) }
        if let r = f.ride { out["ride"] = ride(r) }
        if let st = f.start { out["start"] = start(st) }
        if let c = f.change { out["change"] = change(c) }
        if let tr = f.trip { out["trip"] = trip(tr) }
        if let d = f.dock { out["dock"] = dock(d) }
        if let it = f.itinerary { out["itinerary"] = itinerary(it) }
        if let p = f.plan { out["plan"] = plan(p) }
        if let x = f.fed { out["fed"] = fed(x) }
        return out
    }

    // MARK: S8b

    /// (S8b) `frame.fed` (INV-34, tc-feed-vectors.json fedEnd): {destAt, source, lateS}.
    static func fed(_ f: TC.Feed.FedFrame) -> [String: Any] {
        ["destAt": f.destAt, "source": f.source, "lateS": f.lateS]
    }

    /// (S8b) A `frame.fed` from JSON (nil for null or absent).
    static func fedIn(_ o: Any?, _ name: String) throws -> TC.Feed.FedFrame? {
        guard let d = o as? [String: Any] else { return nil }
        return TC.Feed.FedFrame(destAt: try XCTUnwrap(int(d["destAt"]), name + ": destAt"),
                                source: try XCTUnwrap(d["source"] as? String, name + ": source"),
                                lateS: try XCTUnwrap(int(d["lateS"]), name + ": lateS"))
    }

    // MARK: S8a

    /// (S8a) `frame.plan` (tc-plan-vectors.json about): {mode, at?, rows [{id, state, takeable}], keep, window, words?,
    /// failed? (true only), askDue, lastAsk?}.
    static func plan(_ p: TC.PlanFrame) -> [String: Any] {
        var out: [String: Any] = ["mode": p.mode, "keep": p.keep, "window": p.window, "askDue": p.askDue]
        if let a = p.at { out["at"] = a }
        out["rows"] = p.rows.map { r -> [String: Any] in ["id": r.id, "state": r.state, "takeable": r.takeable] }
        if let w = p.words { out["words"] = w }
        if p.failed { out["failed"] = true }
        if let l = p.lastAsk { out["lastAsk"] = l }
        return out
    }

    /// (S8a) A plan row: {id, start, dep?, live?, cancelled?, arrive, metres?}.
    static func planRowIn(_ o: [String: Any], _ name: String) throws -> TC.PlanIn.Row {
        TC.PlanIn.Row(id: try XCTUnwrap(o["id"] as? String, name + ": row id"),
                      start: try XCTUnwrap(num(o["start"]), name + ": row start"),
                      arrive: try XCTUnwrap(num(o["arrive"]), name + ": row arrive"), dep: num(o["dep"]),
                      live: o["live"] as? Bool ?? false, cancelled: o["cancelled"] as? Bool ?? false,
                      metres: num(o["metres"]))
    }

    /// (S8a) The rows of a plan event or memory; nil when the key is absent.
    static func planRows(_ o: [String: Any], _ name: String) throws -> [TC.PlanIn.Row]? {
        guard o["rows"] != nil else { return nil }
        var rows: [TC.PlanIn.Row] = []
        for r in o["rows"] as? [[String: Any]] ?? [] { rows.append(try planRowIn(r, name)) }
        return rows
    }

    static func planWalk(_ o: Any?) -> TC.WalkIn? {
        guard let w = o as? [String: Any] else { return nil }
        return TC.WalkIn(speedMps: num(w["speedMps"]), walks: int(w["walks"]) ?? 0,
                         plannerSpeedMps: num(w["plannerSpeedMps"]) ?? 0)
    }

    /// (S8a) A `plan` event: {tz?, mode, at?, ok?, rows?, moved?, walk?, closed?}.
    static func planIn(_ o: [String: Any], _ name: String, t: Double) throws -> TC.PlanIn {
        TC.PlanIn(t: num(o["t"]) ?? t, mode: o["mode"] as? String ?? "now", at: num(o["at"]), ok: o["ok"] as? Bool ?? true,
                  rows: try planRows(o, name), moved: num(o["moved"]), walk: planWalk(o["walk"]), tz: int(o["tz"]),
                  closed: o["closed"] as? Bool ?? false, page: o["page"] as? Bool ?? false)
    }

    /// (S8a) The plan memory of an INV-33 case: {mode, at?, tz, rows? (absent: no answer yet), failed?, lastAsk?,
    /// moved?, walk?}.
    static func planMemory(_ o: [String: Any], _ name: String) throws -> TC.PlanMemory {
        var m = TC.PlanMemory()
        m.held = true
        m.mode = o["mode"] as? String ?? "now"
        m.at = num(o["at"])
        m.tz = int(o["tz"]) ?? 3600
        m.rows = try planRows(o, name)
        m.failed = o["failed"] as? Bool ?? false
        m.walk = planWalk(o["walk"])
        m.moved = num(o["moved"]) ?? 0
        m.lastAsk = num(o["lastAsk"])
        return m
    }

    // MARK: S5

    /// (S5) A trip of the user and dock events: {rides: [{trip, line, kind?, from, dep, at?, arr?}], start?, end?}.
    static func doorTripIn(_ o: Any?, _ name: String) throws -> TC.DoorTripIn {
        let d = try XCTUnwrap(o as? [String: Any], name + ": trip")
        var rides: [TC.DoorTripIn.Ride] = []
        for r in d["rides"] as? [[String: Any]] ?? [] {
            rides.append(TC.DoorTripIn.Ride(trip: try XCTUnwrap(r["trip"] as? String, name + ": ride trip"),
                                            line: r["line"] as? String ?? "", kind: r["kind"] as? String,
                                            from: try XCTUnwrap(r["from"] as? String, name + ": ride from"),
                                            dep: try XCTUnwrap(num(r["dep"]), name + ": ride dep"), at: num(r["at"]),
                                            arr: num(r["arr"])))
        }
        return TC.DoorTripIn(rides: rides, start: num(d["start"]), end: num(d["end"]))
    }

    /// (S5) A `dock` event: {tz?, trips, best?, source?}. (S6a) No `trips`: no answer; `look`: the dock's look.
    static func dockEventIn(_ o: [String: Any], _ name: String, t: Double) throws -> TC.DockIn {
        var trips: [TC.DoorTripIn] = []
        for x in o["trips"] as? [Any] ?? [] { trips.append(try doorTripIn(x, name)) }
        let answer: Bool = o["trips"] != nil && !(o["trips"] is NSNull)
        return TC.DockIn(t: num(o["t"]) ?? t, tz: int(o["tz"]), trips: trips, best: int(o["best"]),
                         source: o["source"] as? String ?? "dock", answer: answer,
                         look: try (o["look"] as? [String: Any]).map { try dockLookIn($0, name) })
    }

    /// (S6a) The dock event's look (tc-scenarios-s6a.json about): fixes, how you move, the vehicles near, the first
    /// ride's times, cancelled, its own GPS, your walk, the permission (default inUse), watching (default true), the
    /// leave time, canWalk and Take next's trip.
    static func dockLookIn(_ o: [String: Any], _ name: String) throws -> TC.DockLookIn {
        var fixes: [TC.DockLookIn.Fix] = []
        for f in o["fixes"] as? [[String: Any]] ?? [] {
            fixes.append(TC.DockLookIn.Fix(metres: try XCTUnwrap(num(f["metres"]), name + ": fix metres"),
                                           acc: try XCTUnwrap(num(f["acc"]), name + ": fix acc"),
                                           age: try XCTUnwrap(num(f["age"]), name + ": fix age")))
        }
        var near: [TC.DockLookIn.Near] = []
        for v in o["near"] as? [[String: Any]] ?? [] {
            near.append(TC.DockLookIn.Near(trip: try XCTUnwrap(v["trip"] as? String, name + ": near trip"),
                                           line: v["line"] as? String ?? "", train: v["train"] as? Bool ?? false,
                                           headsign: v["headsign"] as? String ?? "", metres: num(v["metres"])))
        }
        var times: [TC.TimeIn] = []
        for r in o["times"] as? [[String: Any]] ?? [] { times.append(try timeIn(r, name)) }
        var seen: TC.Reach.Seen?
        if let x = o["seen"] as? String { seen = try XCTUnwrap(TC.Reach.Seen(rawValue: x), name + ": seen " + x) }
        var walk: TC.WalkIn?
        if let w = o["walk"] as? [String: Any] {
            walk = TC.WalkIn(speedMps: num(w["speedMps"]), walks: int(w["walks"]) ?? 0,
                             plannerSpeedMps: num(w["plannerSpeedMps"]) ?? 0)
        }
        return TC.DockLookIn(fixes: fixes, movingToward: o["movingToward"] as? Bool ?? false, fast: o["fast"] as? Bool ?? false,
                             standing: o["standing"] as? Bool ?? false, moving: o["moving"] as? Bool ?? false, near: near,
                             times: times, cancelled: o["cancelled"] as? Bool ?? false, seen: seen, walk: walk,
                             permission: o["permission"] as? String ?? "inUse", watching: o["watching"] as? Bool ?? true,
                             leaveAt: num(o["leaveAt"]), canWalk: o["canWalk"] as? Bool ?? false,
                             next: try (o["next"] as? [String: Any]).map { try doorTripIn($0, name) },
                             walkBefore: int(o["walkBefore"]), stop: o["stop"] as? String, what: o["what"] as? String)
    }

    /// (S5) A `restore` event: {memo, tz?} (an empty memo: nothing kept).
    static func restoreEventIn(_ o: [String: Any], _ name: String, t: Double) throws -> TC.RestoreIn {
        TC.RestoreIn(t: num(o["t"]) ?? t, memo: try memoIn(o["memo"] as? [String: Any] ?? [:], name), tz: int(o["tz"]))
    }

    /// (S5) The docked trip's snapshot as the Memo holds it.
    static func snap(_ s: TC.TripSnap) -> [String: Any] {
        var out: [String: Any] = ["key": s.key, "start": s.start, "rides": s.rides.map { r -> [String: Any] in
            var o: [String: Any] = ["trip": r.trip, "line": r.line, "from": r.from, "dep": r.dep, "at": r.at]
            if let k = r.kind { o["kind"] = k }
            if let a = r.arr { o["arr"] = a }
            return o
        }]
        if let e = s.end { out["end"] = e }
        return out
    }

    static func snapIn(_ o: [String: Any], _ name: String) throws -> TC.TripSnap {
        var rides: [TC.TripSnap.Ride] = []
        for r in o["rides"] as? [[String: Any]] ?? [] {
            rides.append(TC.TripSnap.Ride(trip: r["trip"] as? String ?? "", line: r["line"] as? String ?? "",
                                          from: r["from"] as? String ?? "",
                                          dep: try XCTUnwrap(int(r["dep"]), name + ": snap dep"),
                                          at: try XCTUnwrap(int(r["at"]), name + ": snap at"), kind: r["kind"] as? String,
                                          arr: int(r["arr"])))
        }
        return TC.TripSnap(key: o["key"] as? String ?? "", rides: rides,
                           start: try XCTUnwrap(int(o["start"]), name + ": snap start"), end: int(o["end"]))
    }

    /// (S5, SPEC 3.8) The Memo: {tripKey?, snap?, planned, remind?, version, plannedBy, told, once}.
    static func memo(_ m: TC.Memo) -> [String: Any] {
        var out: [String: Any] = ["planned": m.planned, "version": m.version, "plannedBy": m.plannedBy, "told": m.told,
                                  "once": m.once]
        if let k = m.tripKey { out["tripKey"] = k }
        if let s = m.snap { out["snap"] = snap(s) }
        if let r = m.remind { out["remind"] = r }
        // (S7) once the itinerary holds legs
        if !m.legs.isEmpty {
            out["legs"] = m.legs.map(itinLeg)
            out["userLegs"] = m.userLegs.map(itinLeg)
            out["userVersion"] = m.userVersion
            if let d = m.dest { out["dest"] = d }
            if let o = m.offer { out["offer"] = offer(o) }
        }
        return out
    }

    static func memoIn(_ o: [String: Any], _ name: String) throws -> TC.Memo {
        TC.Memo(tripKey: o["tripKey"] as? String, snap: try (o["snap"] as? [String: Any]).map { try snapIn($0, name) },
                planned: o["planned"] as? Bool ?? false, remind: o["remind"] as? String, version: int(o["version"]) ?? 0,
                plannedBy: o["plannedBy"] as? [String] ?? [], told: o["told"] as? [String] ?? [],
                once: o["once"] as? [String] ?? [], legs: (o["legs"] as? [[String: Any]] ?? []).map(itinLegIn),
                userLegs: (o["userLegs"] as? [[String: Any]] ?? []).map(itinLegIn), userVersion: int(o["userVersion"]) ?? 0,
                dest: o["dest"] as? String, offer: (o["offer"] as? [String: Any]).map(offerIn))
    }

    /// (S5) `frame.dock`, nils left out.
    static func dock(_ d: TC.DockFrame) -> [String: Any] {
        var out: [String: Any] = ["state": d.state]
        if let x = d.tripKey { out["tripKey"] = x }
        if let rows = d.rides { out["rides"] = rows.map { ["key": $0.key, "line": $0.line, "at": $0.at] as [String: Any] } }
        if let x = d.dep { out["dep"] = x }
        if let x = d.start { out["start"] = x }
        if let x = d.end { out["end"] = x }
        if let x = d.inAnswer { out["inAnswer"] = x }
        if let x = d.remindKey { out["remindKey"] = x }
        if let x = d.watchKey { out["watchKey"] = x }
        if let x = d.selected { out["selected"] = x }
        if let x = d.tapped { out["tapped"] = x }
        if let x = d.best { out["best"] = x }
        if let x = d.told { out["told"] = x }
        // (S6a) TCDock's part
        if let x = d.departure { out["departure"] = timeView(x) }
        if let x = d.verdict { out["verdict"] = x }
        if let x = d.atStop { out["atStop"] = x }
        if let x = d.permission { out["permission"] = x }
        if let x = d.ask { out["ask"] = x }
        if let x = d.primary { out["primary"] = x }
        if let x = d.ring { out["ring"] = ["target": x.target, "minutes": x.minutes] as [String: Any] }
        if let x = d.metres { out["metres"] = x }
        if let x = d.fixAge { out["fixAge"] = x }
        if let x = d.rough { out["rough"] = x }
        if let x = d.toward { out["toward"] = x }
        if let b = d.boardingVehicle {
            out["boardingVehicle"] = ["key": b.key, "line": b.line, "kind": b.kind.rawValue, "level": b.level] as [String: Any]
        }
        if let x = d.next { out["next"] = x }
        // (S6b) the one leave clock
        if let x = d.leaveAt { out["leaveAt"] = x }
        if let x = d.leaveWords { out["leaveWords"] = x }
        return out
    }

    static func dockFrameIn(_ o: [String: Any], _ name: String) throws -> TC.DockFrame {
        let rows: [TC.DockFrame.Row]? = try (o["rides"] as? [[String: Any]])?.map { r in
            TC.DockFrame.Row(key: r["key"] as? String ?? "", line: r["line"] as? String ?? "",
                             at: try XCTUnwrap(int(r["at"]), name + ": dock row at"))
        }
        var d = TC.DockFrame(state: o["state"] as? String ?? "none", tripKey: o["tripKey"] as? String, rides: rows,
                             dep: int(o["dep"]), start: int(o["start"]), end: int(o["end"]), inAnswer: o["inAnswer"] as? Bool,
                             remindKey: o["remindKey"] as? String, watchKey: o["watchKey"] as? String,
                             selected: o["selected"] as? String, tapped: o["tapped"] as? String, best: o["best"] as? String,
                             told: o["told"] as? [String])
        // (S6a) TCDock's part
        d.departure = try (o["departure"] as? [String: Any]).map { try timeViewIn($0, name) }
        d.verdict = o["verdict"] as? String
        d.atStop = o["atStop"] as? Bool
        d.permission = o["permission"] as? String
        d.ask = o["ask"] as? String
        d.primary = o["primary"] as? String
        if let r = o["ring"] as? [String: Any] {
            d.ring = TC.DockRing(target: try XCTUnwrap(int(r["target"]), name + ": ring target"),
                                 minutes: try XCTUnwrap(int(r["minutes"]), name + ": ring minutes"))
        }
        d.metres = int(o["metres"])
        d.fixAge = int(o["fixAge"])
        d.rough = o["rough"] as? Bool
        d.toward = o["toward"] as? Bool
        if let b = o["boardingVehicle"] as? [String: Any] {
            d.boardingVehicle = TC.Boarding(key: b["key"] as? String ?? "", line: b["line"] as? String ?? "",
                                            kind: try kind(b["kind"], name), level: int(b["level"]) ?? 0)
        }
        d.next = o["next"] as? String
        d.leaveAt = int(o["leaveAt"])
        d.leaveWords = o["leaveWords"] as? String
        return d
    }

    /// (S5) `frame.itinerary`; (S7) once it holds legs `userVersion`, `dest`, `legs`, `meant` and `offer`.
    static func itinerary(_ i: TC.ItinFrame) -> [String: Any] {
        var out: [String: Any] = ["version": i.version, "plannedBy": i.plannedBy]
        if let u = i.userVersion { out["userVersion"] = u }
        if let d = i.dest { out["dest"] = d }
        if let l = i.legs { out["legs"] = l.map(itinLeg) }
        if let m = i.meant { out["meant"] = m }
        if let o = i.offer { out["offer"] = offer(o) }
        return out
    }

    // MARK: S7

    /// (S7) One leg of the itinerary: {no, ride, line, to, by}.
    static func itinLeg(_ l: TC.ItinLeg) -> [String: Any] {
        ["no": l.no, "ride": l.ride, "line": l.line, "to": l.to, "by": l.by]
    }

    static func itinLegIn(_ o: [String: Any]) -> TC.ItinLeg {
        TC.ItinLeg(no: int(o["no"]) ?? 0, ride: o["ride"] as? String ?? "", line: o["line"] as? String ?? "",
                   to: o["to"] as? String ?? "", by: o["by"] as? String ?? "")
    }

    /// (S7) The engine's offer: {kind, version, to}.
    static func offer(_ o: TC.ItinOffer) -> [String: Any] {
        ["kind": o.kind, "version": o.version, "to": o.to]
    }

    static func offerIn(_ o: [String: Any]) -> TC.ItinOffer {
        TC.ItinOffer(kind: o["kind"] as? String ?? "", version: int(o["version"]) ?? 0, to: o["to"] as? String ?? "")
    }

    static func itineraryIn(_ it: [String: Any]) -> TC.ItinFrame {
        var f = TC.ItinFrame(version: int(it["version"]) ?? 0, plannedBy: it["plannedBy"] as? [String] ?? [])
        f.userVersion = int(it["userVersion"])
        f.dest = it["dest"] as? String
        f.legs = (it["legs"] as? [[String: Any]]).map { $0.map(itinLegIn) }
        f.meant = it["meant"] as? [String]
        f.offer = (it["offer"] as? [String: Any]).map(offerIn)
        return f
    }

    /// (S7) The RebuildGate input: {how?, confirmedS?, legAgeS, toStopM?, toStopS?, newEnd, liveEnd?}.
    static func gateIn(_ g: [String: Any]) -> TC.GateIn {
        TC.GateIn(how: g["how"] as? String, confirmedS: num(g["confirmedS"]), legAgeS: num(g["legAgeS"]) ?? 0,
                  toStopM: num(g["toStopM"]), toStopS: num(g["toStopS"]), newEnd: num(g["newEnd"]) ?? 0,
                  liveEnd: num(g["liveEnd"]))
    }

    /// (S7) An `edit` event: {kind, by, at, legs [{ride, line, to}], dest?, offer?, gate?}.
    static func editIn(_ o: [String: Any], _ name: String, t: Double) throws -> TC.EditIn {
        var legs: [TC.EditLeg] = []
        for l in o["legs"] as? [[String: Any]] ?? [] {
            legs.append(TC.EditLeg(ride: l["ride"] as? String ?? "", line: l["line"] as? String ?? "",
                                   to: l["to"] as? String ?? ""))
        }
        return TC.EditIn(t: t, kind: try XCTUnwrap(o["kind"] as? String, name + ": edit kind"),
                         by: o["by"] as? String ?? "", at: int(o["at"]) ?? 1, legs: legs, dest: o["dest"] as? String,
                         offer: o["offer"] as? Bool ?? false, gate: (o["gate"] as? [String: Any]).map(gateIn))
    }

    // MARK: S3a

    /// (S3a) `frame.change` (tc-change-vectors.json), nils left out.
    static func change(_ c: TC.ChangeFrame) -> [String: Any] {
        let r: TC.ChangeFrame.Ride = c.ride
        var ride: [String: Any] = ["key": r.key, "line": r.line, "kind": r.kind.rawValue, "name": r.name,
                                   "switched": r.switched]
        if let f = r.from { ride["from"] = f }
        if let d = r.dep { ride["dep"] = timeView(d) }
        if let a = r.arr { ride["arr"] = timeView(a) }
        let rows: [[String: Any]] = c.instead.map { i in
            var o: [String: Any] = ["key": i.key, "line": i.line, "kind": i.kind.rawValue, "name": i.name,
                                    "dep": timeView(i.dep)]
            if let f = i.from { o["from"] = f }
            if let a = i.arr { o["arr"] = timeView(a) }
            return o
        }
        var out: [String: Any] = ["tz": c.tz, "fromLeg": c.fromLeg, "toLeg": c.toLeg, "anchor": c.anchor, "ride": ride,
                                  "inWindow": c.inWindow, "call": c.call, "showChange": c.showChange, "instead": rows]
        if let x = c.reason { out["reason"] = x }
        if let w = c.walkS { out["walkS"] = w }
        // (S3b) the call's fields (an S3a frame has none)
        if let x = c.fresh { out["fresh"] = x }
        if let x = c.reach { out["reach"] = x }
        if let x = c.seen { out["seen"] = x }
        if let x = c.near { out["near"] = x }
        if let x = c.aboard { out["aboard"] = x }
        if let x = c.boarded { out["boarded"] = x }
        if let x = c.canSwitch { out["canSwitch"] = x }
        if let cs = c.choices { out["choices"] = cs.map(choice) }
        return out
    }

    /// (S3b) One of `frame.change.choices`, nils left out.
    static func choice(_ x: TC.ChangeFrame.Choice) -> [String: Any] {
        var o: [String: Any] = ["key": x.key, "line": x.line, "kind": x.kind.rawValue, "name": x.name, "reach": x.reach,
                                "yours": x.yours, "run": x.run]
        if let f = x.from { o["from"] = f }
        if let d = x.dep { o["dep"] = timeView(d) }
        if let a = x.arr { o["arr"] = timeView(a) }
        return o
    }

    /// (S3a) `frame.trip` (tc-trip-vectors.json), nils left out.
    static func trip(_ t: TC.TripFrame) -> [String: Any] {
        var out: [String: Any] = ["walkAfterS": t.walkAfterS, "legsLeft": t.legsLeft]
        if let e = t.end { out["end"] = timeView(e) }
        if let d = t.doorEnd { out["doorEnd"] = d }
        return out
    }

    /// (S3a) A ChangeIn (tc-change-vectors.json about); `t` from the event around it.
    static func changeIn(_ o: [String: Any], _ name: String, t: Double) throws -> TC.ChangeIn {
        var arrive: TC.ChangeIn.Arrive?
        if let a = o["arrive"] as? [String: Any], let at = num(a["at"]) {
            arrive = TC.ChangeIn.Arrive(at: at, off: a["off"] as? Bool ?? false, gpsAgeS: num(a["gpsAgeS"]))
        }
        let planned: TC.ChangeIn.Ride? = try (o["planned"] as? [String: Any]).map { try changeRide($0, name) }
        var options: [TC.ChangeIn.Ride] = []
        for x in o["options"] as? [[String: Any]] ?? [] { options.append(try changeRide(x, name)) }
        // (S3b) you, your walk and leg k+1's boarded ride
        var you: TC.ChangeIn.You?
        if let y = o["you"] as? [String: Any] {
            you = TC.ChangeIn.You(metresToStop: num(y["metresToStop"]), movingToward: y["movingToward"] as? Bool ?? false,
                                  movingWithKey: y["movingWithKey"] as? String)
        }
        var walk: TC.WalkIn?
        if let w = o["walk"] as? [String: Any] {
            walk = TC.WalkIn(speedMps: num(w["speedMps"]), walks: int(w["walks"]) ?? 0,
                             plannerSpeedMps: num(w["plannerSpeedMps"]) ?? 0)
        }
        return TC.ChangeIn(t: t, tz: int(o["tz"]) ?? 3600, nextLeg: int(o["nextLeg"]) ?? 0,
                           legCount: int(o["legCount"]) ?? 1, isLastLeg: o["isLastLeg"] as? Bool ?? false,
                           arrive: arrive, planned: planned, switchedTo: o["switchedTo"] as? String, options: options,
                           walkS: num(o["walkS"]), you: you, walk: walk, boardedNextKey: o["boardedNextKey"] as? String,
                           version: int(o["version"]))
    }

    static func changeRide(_ o: [String: Any], _ name: String) throws -> TC.ChangeIn.Ride {
        var from: TC.ChangeIn.Stop?
        if let f = o["from"] as? [String: Any] {
            from = TC.ChangeIn.Stop(name: f["name"] as? String ?? "", short: f["short"] as? String, key: f["key"] as? String ?? "")
        }
        var dep: [TC.TimeIn] = []
        for x in o["depTimes"] as? [[String: Any]] ?? [] { dep.append(try timeIn(x, name)) }
        var arr: [TC.TimeIn] = []
        for x in o["arrTimes"] as? [[String: Any]] ?? [] { arr.append(try timeIn(x, name)) }
        return TC.ChangeIn.Ride(key: try XCTUnwrap(o["key"] as? String, name + ": ride key"), line: o["line"] as? String ?? "",
                                kind: try kind(o["kind"], name), from: from, depSched: num(o["depSched"]), depTimes: dep,
                                arrSched: num(o["arrSched"]), arrTimes: arr, cancelled: o["cancelled"] as? Bool ?? false,
                                callsAtLegEnd: o["callsAtLegEnd"] as? Bool ?? false, ownGpsLeft: o["ownGpsLeft"] as? Bool,
                                ownGpsAgeS: num(o["ownGpsAgeS"]), metresToStop: num(o["metresToStop"]),
                                trip: o["trip"] as? String)
    }

    /// (S3a) `frame.change` from its canonical JSON.
    static func changeFrameIn(_ o: [String: Any], _ name: String) throws -> TC.ChangeFrame {
        let r = try XCTUnwrap(o["ride"] as? [String: Any], name + ": change ride")
        let ride = TC.ChangeFrame.Ride(key: try XCTUnwrap(r["key"] as? String, name + ": change ride key"),
                                       line: r["line"] as? String ?? "", kind: try kind(r["kind"], name),
                                       name: r["name"] as? String ?? "", from: r["from"] as? String,
                                       dep: try (r["dep"] as? [String: Any]).map { try timeViewIn($0, name) },
                                       arr: try (r["arr"] as? [String: Any]).map { try timeViewIn($0, name) },
                                       switched: r["switched"] as? Bool ?? false)
        var rows: [TC.ChangeFrame.Row] = []
        for i in o["instead"] as? [[String: Any]] ?? [] {
            let dep: TC.TimeView = try timeViewIn(try XCTUnwrap(i["dep"] as? [String: Any], name + ": instead dep"), name)
            rows.append(TC.ChangeFrame.Row(key: i["key"] as? String ?? "", line: i["line"] as? String ?? "",
                                           kind: try kind(i["kind"], name), name: i["name"] as? String ?? "",
                                           from: i["from"] as? String, dep: dep,
                                           arr: try (i["arr"] as? [String: Any]).map { try timeViewIn($0, name) }))
        }
        var choices: [TC.ChangeFrame.Choice]?
        if let cs = o["choices"] as? [[String: Any]] {
            choices = try cs.map { x in
                TC.ChangeFrame.Choice(key: x["key"] as? String ?? "", line: x["line"] as? String ?? "",
                                      kind: try kind(x["kind"], name), name: x["name"] as? String ?? "",
                                      from: x["from"] as? String,
                                      dep: try (x["dep"] as? [String: Any]).map { try timeViewIn($0, name) },
                                      arr: try (x["arr"] as? [String: Any]).map { try timeViewIn($0, name) },
                                      reach: x["reach"] as? String ?? "", yours: x["yours"] as? Bool ?? false,
                                      run: x["run"] as? Bool ?? false)
            }
        }
        return TC.ChangeFrame(tz: int(o["tz"]) ?? 3600, fromLeg: try XCTUnwrap(int(o["fromLeg"]), name + ": fromLeg"),
                              toLeg: try XCTUnwrap(int(o["toLeg"]), name + ": toLeg"),
                              anchor: try XCTUnwrap(int(o["anchor"]), name + ": anchor"), ride: ride,
                              inWindow: try bool(o["inWindow"], name + ": inWindow"),
                              call: try XCTUnwrap(o["call"] as? String, name + ": call"), reason: o["reason"] as? String,
                              showChange: try bool(o["showChange"], name + ": showChange"), instead: rows,
                              walkS: int(o["walkS"]), fresh: o["fresh"] as? Bool, reach: o["reach"] as? String,
                              seen: o["seen"] as? String, near: o["near"] as? Bool, aboard: o["aboard"] as? Bool,
                              boarded: o["boarded"] as? Bool, choices: choices, canSwitch: o["canSwitch"] as? Bool)
    }

    /// (S3a) `frame.trip` from its canonical JSON.
    static func tripFrameIn(_ o: [String: Any], _ name: String) throws -> TC.TripFrame {
        TC.TripFrame(end: try (o["end"] as? [String: Any]).map { try timeViewIn($0, name) }, doorEnd: int(o["doorEnd"]),
                     walkAfterS: int(o["walkAfterS"]) ?? 0, legsLeft: int(o["legsLeft"]) ?? 0)
    }

    /// (S2a) The start gate's part (SPEC 4.6), nils left out.
    static func start(_ st: TC.StartFrame) -> [String: Any] {
        var out: [String: Any] = ["place": st.place, "tie": st.tie, "looks": st.looks, "decision": st.decision.rawValue,
                                  "why": st.why, "longWay": st.longWay]
        if let b = st.best { out["best"] = b }
        if let l = st.level { out["level"] = l }
        if let k = st.key { out["key"] = k }
        if let a = st.ask { out["ask"] = ["rows": a.rows, "loud": a.loud, "why": a.why] }
        if let b = st.boardingVehicle {
            out["boardingVehicle"] = ["key": b.key, "line": b.line, "kind": b.kind.rawValue, "level": b.level] as [String: Any]
        }
        return out
    }

    /// (S2b, rule 7) The dock's board projection: {state, title}, the title left out for none.
    static func board(_ b: TC.Board) -> [String: Any] {
        var out: [String: Any] = ["state": b.state.rawValue]
        if let t = b.title { out["title"] = t }
        return out
    }

    /// (S2b) A board projection from its JSON (`shown`, `want.board`).
    static func boardIn(_ o: [String: Any], _ name: String) throws -> TC.Board {
        let st: String = o["state"] as? String ?? ""
        let mode = try XCTUnwrap(TC.Board.Mode(rawValue: st), name + ": board state " + st)
        return TC.Board(state: mode, title: o["title"] as? String)
    }

    /// (S2b) A `user` event: the gate's pick (`pick`), or a start by hand (`hand`).
    static func userIn(_ o: [String: Any], _ name: String, t: Double) throws -> TC.UserIn {
        var hand: TC.UserIn.Hand?
        if let h = o["hand"] as? [String: Any] { hand = try handIn(h, name) }
        let pick: String? = o["pick"] as? String
        var u = TC.UserIn(t: num(o["t"]) ?? t, pick: pick, hand: hand)
        // (S5) the handoffs: take-like records, remind, a chip, a Plan row tap, an ask, a clear
        func trip(_ k: String) throws -> TC.DoorTripIn? { try o[k].map { try doorTripIn($0, name + ": " + k) } }
        u.take = try trip("take")
        u.byTrain = try trip("byTrain")
        u.choose = try trip("choose")
        u.takeNext = try trip("takeNext")
        u.watchAgain = try trip("watchAgain")
        if let sw = o["switch"] as? [String: Any] {
            u.switchTo = TC.UserIn.Switch(to: try doorTripIn(sw["to"], name + ": switch to"), why: sw["why"] as? String ?? "")
        }
        u.remind = try trip("remind")
        u.chip = o["chip"] as? String
        u.select = o["select"] as? String
        if let a = o["ask"] as? [String: Any] { u.ask = TC.UserIn.Ask(mode: a["mode"] as? String ?? "now", at: num(a["at"])) }
        if let c = o["clear"] as? [String: Any] { u.clear = c["why"] as? String ?? "cleared" }
        u.tz = int(o["tz"])
        let s5: Bool = TC.Dock.isS5(u)
        if hand == nil, pick == nil, !s5 { XCTFail(name + ": user event with no pick, hand or S5 member") }
        return u
    }

    /// (S2b, rule 8) A start by hand: {key, line, kind, metresToStop?, near, sure}.
    static func handIn(_ h: [String: Any], _ name: String) throws -> TC.UserIn.Hand {
        let key: String = try XCTUnwrap(h["key"] as? String, name + ": hand key")
        return TC.UserIn.Hand(key: key, line: h["line"] as? String ?? "", kind: try kind(h["kind"], name),
                              near: h["near"] as? Bool ?? false, metresToStop: num(h["metresToStop"]),
                              sure: h["sure"] as? Bool ?? false)
    }

    /// The ride part (SPEC 3.3, S1b): the keys SPEC 3.3 names and phase, tz, known, planned and boardIndex (as the
    /// shared vectors carry them), nils left out.
    static func ride(_ r: TC.RideFrame) -> [String: Any] {
        var v: [String: Any] = ["key": r.vehicle.key, "line": r.vehicle.line, "kind": r.vehicle.kind.rawValue,
                                "headsign": r.vehicle.headsign, "title": r.vehicle.title, "how": r.vehicle.how]
        if let s = r.vehicle.source { v["source"] = s.rawValue }
        var to: [String: Any] = ["name": r.to.name, "short": r.to.short, "spoken": r.to.spoken, "key": r.to.key,
                                 "calls": r.to.calls.rawValue, "planned": r.to.planned, "offPlan": r.to.offPlan]
        if let i = r.to.index { to["index"] = i }
        if let c = r.to.cutAt { to["cutAt"] = c }
        var out: [String: Any] = ["key": r.key, "legNo": r.legNo, "legCount": r.legCount, "vehicle": v, "to": to,
                                  "lockTitle": r.lockTitle, "dockTitle": r.dockTitle, "showChange": r.showChange,
                                  "phase": r.phase.rawValue, "tz": r.tz, "known": r.known, "planned": r.planned]
        if let b = r.boardIndex { out["boardIndex"] = b }
        if let a = r.arrival { out["arrival"] = timeView(a) }
        if let m = r.metres { out["metres"] = m }
        if let d = r.distanceText { out["distanceText"] = d }
        if let p = r.progress { out["progress"] = p }
        if let n = r.nextStop {
            var next: [String: Any] = ["name": n.name]
            if let at = n.at { next["at"] = at }
            out["nextStop"] = next
        }
        if let k = r.kicker { out["kicker"] = k }
        if let w = r.words { out["words"] = w }
        // (S4) the rows, the vehicle's place they were made from, and where the metres come from
        if let rows = r.stops { out["stops"] = rows.map { stop($0) } }
        if let a = r.along {
            var o: [String: Any] = ["key": a.key, "by": a.by.rawValue]
            if let m = a.m { o["m"] = m }
            if let p = a.passed { o["passed"] = p }
            if let mv = a.moved { o["moved"] = mv }
            out["along"] = o
        }
        if let b = r.metresBy { out["metresBy"] = b.rawValue }
        if let fb = r.fromBoardM { out["fromBoardM"] = fb }
        return out
    }

    /// (S4) One row of the leg's stops: {index, name, key, lat?, lon?, state, at?, m?}.
    static func stop(_ x: TC.RideFrame.Stop) -> [String: Any] {
        var o: [String: Any] = ["index": x.index, "name": x.name, "key": x.key, "state": x.state.rawValue]
        if let a = x.lat { o["lat"] = a }
        if let a = x.lon { o["lon"] = a }
        if let a = x.at { o["at"] = a }
        if let m = x.m { o["m"] = m }
        return o
    }

    /// (S4) A row from JSON, as `stop` writes it.
    static func stopIn(_ o: [String: Any], _ name: String) throws -> TC.RideFrame.Stop {
        let st: String = o["state"] as? String ?? ""
        return TC.RideFrame.Stop(index: try XCTUnwrap(int(o["index"]), name + ": row index"), name: o["name"] as? String ?? "",
                                 key: o["key"] as? String ?? "", lat: num(o["lat"]), lon: num(o["lon"]),
                                 state: try XCTUnwrap(TC.RideFrame.Stop.State(rawValue: st), name + ": row state " + st),
                                 at: int(o["at"]), m: int(o["m"]))
    }

    /// (S4) The rows' vehicle place from JSON, as `ride` writes it.
    static func alongIn(_ o: [String: Any], _ name: String) throws -> TC.RideFrame.Along {
        let by: String = o["by"] as? String ?? ""
        return TC.RideFrame.Along(key: o["key"] as? String ?? "",
                                  by: try XCTUnwrap(TC.RideFrame.Along.By(rawValue: by), name + ": along by " + by),
                                  m: int(o["m"]), passed: int(o["passed"]), moved: int(o["moved"]))
    }

    /// A `TimeView` (SPEC 3.3), nils left out.
    static func timeView(_ a: TC.TimeView) -> [String: Any] {
        var out: [String: Any] = ["at": a.at, "source": a.source.rawValue, "live": a.live, "stale": a.stale,
                                  "label": a.label]
        if let s = a.scheduled { out["scheduled"] = s }
        if let f = a.feed { out["feed"] = f.rawValue }
        if let x = a.asOf { out["asOf"] = x }
        if let x = a.ageS { out["ageS"] = x }
        if let d = a.delayMin { out["delayMin"] = d }
        return out
    }

    // MARK: S1b inputs

    /// A `TimeIn` (VECTORS-PLAN 3.1): `kind` defaults to `arr`, `origin` to `fetched`.
    static func timeIn(_ r: [String: Any], _ name: String) throws -> TC.TimeIn {
        let kindName: String = r["kind"] as? String ?? "arr"
        let kind = try XCTUnwrap(TC.TimeIn.Kind(rawValue: kindName), name + ": kind " + kindName)
        let feedName: String = r["source"] as? String ?? ""
        let src = try XCTUnwrap(TC.TimeIn.Feed(rawValue: feedName), name + ": source " + feedName)
        let originName: String = r["origin"] as? String ?? "fetched"
        let org = try XCTUnwrap(TC.TimeIn.Origin(rawValue: originName), name + ": origin " + originName)
        return TC.TimeIn(owner: r["owner"] as? String ?? "", callIndex: int(r["callIndex"]), stopKey: r["stopKey"] as? String,
                         at: num(r["at"]), scheduled: num(r["scheduled"]), kind: kind, source: src, asOf: num(r["asOf"]),
                         origin: org, fetchedAt: num(r["fetchedAt"]))
    }

    /// A `StopRef` (SPEC 4.3): `short` and `spoken` default to the name, `key` to "".
    static func stopRef(_ o: [String: Any]) -> TC.StopRef {
        TC.StopRef(name: o["name"] as? String ?? "", short: o["short"] as? String, spoken: o["spoken"] as? String,
                   key: o["key"] as? String ?? "", lat: num(o["lat"]), lon: num(o["lon"]))
    }

    static func kind(_ o: Any?, _ name: String) throws -> TC.Kind {
        let k: String = o as? String ?? "bus"
        return try XCTUnwrap(TC.Kind(rawValue: k), name + ": kind " + k)
    }

    /// A vehicle's calls (`[{name, key, lat, lon, arr?, sched?, alongM?}]`; S4 `alongM`).
    static func callList(_ o: Any?) -> [TC.RideIn.Call] {
        let list = o as? [[String: Any]] ?? []
        return list.map { c in
            TC.RideIn.Call(name: c["name"] as? String ?? "", key: c["key"] as? String ?? "", lat: num(c["lat"]),
                           lon: num(c["lon"]), arr: num(c["arr"]), sched: num(c["sched"]), alongM: num(c["alongM"]))
        }
    }

    static func calls(_ o: Any?, _ name: String) throws -> TC.RideIn.Calls? {
        guard let c = o as? [String: Any] else { return nil }
        let originName: String = c["origin"] as? String ?? "fetched"
        let org = try XCTUnwrap(TC.TimeIn.Origin(rawValue: originName), name + ": calls origin " + originName)
        return TC.RideIn.Calls(owner: c["owner"] as? String ?? "", asOf: num(c["asOf"]), origin: org,
                               list: callList(c["list"]), live: c["live"] as? Bool ?? false)
    }

    static func offPlan(_ o: Any?) -> TC.RideIn.OffPlan? {
        guard let p = o as? [String: Any], let i = int(p["callIndex"]) else { return nil }
        let n: String = p["name"] as? String ?? ""
        return TC.RideIn.OffPlan(name: n, short: p["short"] as? String ?? n, key: p["key"] as? String ?? "", callIndex: i)
    }

    /// A `RideIn` (SPEC 4.3). `t` and `tz` may come from the event around it.
    static func rideIn(_ o: [String: Any], _ name: String, t: Double? = nil, tz: Int? = nil) throws -> TC.RideIn {
        let at: Double = try XCTUnwrap(num(o["t"]) ?? t, name + ": ride t")
        let zone: Int = int(o["tz"]) ?? tz ?? 3600
        let phaseName: String = o["phase"] as? String ?? "riding"
        let phase = try XCTUnwrap(TC.RideIn.Phase(rawValue: phaseName), name + ": phase " + phaseName)
        let l = try XCTUnwrap(o["leg"] as? [String: Any], name + ": leg")
        let leg = TC.RideIn.Leg(from: stopRef(l["from"] as? [String: Any] ?? [:]), to: stopRef(l["to"] as? [String: Any] ?? [:]),
                                kind: try kind(l["kind"], name), line: l["line"] as? String ?? "",
                                plannedTripId: l["plannedTripId"] as? String ?? "", plannedDep: num(l["plannedDep"]),
                                plannedArr: num(l["plannedArr"]), headsign: l["headsign"] as? String ?? "")
        var r = TC.RideIn(t: at, tz: zone, phase: phase, legNo: int(o["legNo"]) ?? 0, legCount: int(o["legCount"]) ?? 1,
                          leg: leg)
        if let v = o["vehicle"] as? [String: Any] { r.vehicle = try vehicleIn(v, name) }
        r.calls = try calls(o["calls"], name)
        r.boardIndex = int(o["boardIndex"])
        var times: [TC.TimeIn] = []
        for x in o["times"] as? [[String: Any]] ?? [] { times.append(try timeIn(x, name)) }
        r.times = times
        r.alongM = num(o["alongM"])
        r.roadOwner = o["roadOwner"] as? String
        r.roadM = num(o["roadM"])
        r.straightM = num(o["straightM"])
        r.startStraightM = num(o["startStraightM"])
        r.fixAcc = num(o["fixAcc"])
        r.fixAge = num(o["fixAge"])
        r.speed = num(o["speed"])
        r.stopsLeft = int(o["stopsLeft"])
        if let e = o["etaStops"] as? [String: Any] {
            let list = (e["list"] as? [[String: Any]] ?? []).map { s in
                RideEta.Stop(remaining: num(s["remainingM"]) ?? num(s["remaining"]) ?? 0, scheduled: num(s["scheduled"]) ?? 0)
            }
            r.etaStops = TC.RideIn.EtaStops(owner: e["owner"] as? String ?? "", list: list)
        }
        r.offPlan = offPlan(o["offPlan"])
        if let n = o["nextStop"] as? [String: Any] {
            r.nextStop = TC.RideIn.NextStop(owner: n["owner"] as? String ?? "", name: n["name"] as? String ?? "",
                                            at: num(n["at"]))
        }
        r.legacyArrival = num(o["legacyArrival"])
        r.routeVersion = int(o["routeVersion"]) ?? 0
        r.choosing = int(o["choosing"]) ?? 1
        r.stayOnTo = o["stayOnTo"] as? String
        r.wayOn = wayOn(o["wayOn"])
        r.cutAt = cutAt(o["cutAt"])
        if let tr = o["trip"] as? [String: Any] { r.trip = TC.TripIn(lastArr: num(tr["lastArr"]), walkAfterS: num(tr["walkAfterS"])) }
        // (S4) the vehicle's own GPS fix along its road
        if let a = o["anchor"] as? [String: Any], let m = num(a["alongM"]), let asOf = num(a["asOf"]) {
            r.anchor = TC.RideIn.Anchor(owner: a["owner"] as? String ?? "", alongM: m, asOf: asOf)
        }
        r.fromBoardM = num(o["fromBoardM"])                // (S6b, logs-13)
        return r
    }

    /// (S1c) NS's "ends early" for one trip (rule 2): `{owner, stopKey?, name}`.
    static func cutAt(_ o: Any?) -> TC.RideIn.CutAt? {
        guard let c = o as? [String: Any], let owner = c["owner"] as? String, let name = c["name"] as? String else { return nil }
        return TC.RideIn.CutAt(owner: owner, stopKey: c["stopKey"] as? String ?? "", name: name)
    }

    /// (S1u) The host's way on (rule 13): `{owner, name, short?, key, lat?, lon?}`.
    static func wayOn(_ o: Any?) -> TC.RideIn.WayOn? {
        guard let w = o as? [String: Any], let owner = w["owner"] as? String, let name = w["name"] as? String,
              let key = w["key"] as? String else { return nil }
        return TC.RideIn.WayOn(owner: owner, name: name, short: w["short"] as? String, key: key, lat: num(w["lat"]),
                               lon: num(w["lon"]))
    }

    static func watch(_ w: TC.WatchFrame) -> [String: Any] {
        var out: [String: Any] = ["watching": w.watching, "idle": w.idle, "verdict": w.verdict.rawValue,
                                  "hold": w.hold.rawValue, "moved": w.moved, "mayStop": w.mayStop]
        if let k = w.dockedKey { out["dockedKey"] = k }
        if let a = w.anchor { out["anchor"] = a }
        if let d = w.deadline { out["deadline"] = d }
        return out
    }

    /// A frame from JSON (tc-inv-vectors.json), as `frame` writes it.
    static func frameIn(_ o: [String: Any], _ name: String) throws -> TC.Frame {
        var f = TC.Frame()
        f.t = try XCTUnwrap(int(o["t"]), name + ": frame t")
        if let w = o["watch"] as? [String: Any] {
            let verdictName: String = w["verdict"] as? String ?? "toCome"
            let holdName: String = w["hold"] as? String ?? "none"
            let verdict = try XCTUnwrap(DueLeft.Verdict(rawValue: verdictName), name + ": verdict " + verdictName)
            let hold = try XCTUnwrap(DockHold.Why(rawValue: holdName), name + ": hold " + holdName)
            f.watch = TC.WatchFrame(watching: try bool(w["watching"], name + ": watching"),
                                    idle: try bool(w["idle"], name + ": idle"),
                                    dockedKey: w["dockedKey"] as? String, anchor: int(w["anchor"]), verdict: verdict,
                                    hold: hold, moved: try bool(w["moved"], name + ": moved"), deadline: int(w["deadline"]),
                                    mayStop: try bool(w["mayStop"], name + ": mayStop"))
        }
        if let r = o["ride"] as? [String: Any] { f.ride = try rideFrameIn(r, name) }
        if let st = o["start"] as? [String: Any] { f.start = try startIn(st, name) }
        if let c = o["change"] as? [String: Any] { f.change = try changeFrameIn(c, name) }
        if let tr = o["trip"] as? [String: Any] { f.trip = try tripFrameIn(tr, name) }
        if let d = o["dock"] as? [String: Any] { f.dock = try dockFrameIn(d, name) }
        if let it = o["itinerary"] as? [String: Any] { f.itinerary = itineraryIn(it) }
        if let p = o["plan"] as? [String: Any] { f.plan = try planFrameIn(p, name) }
        return f
    }

    /// (S8a) `frame.plan` from its canonical JSON, as `plan` writes it.
    static func planFrameIn(_ o: [String: Any], _ name: String) throws -> TC.PlanFrame {
        var rows: [TC.PlanFrame.Row] = []
        for r in o["rows"] as? [[String: Any]] ?? [] {
            rows.append(TC.PlanFrame.Row(id: try XCTUnwrap(r["id"] as? String, name + ": plan row id"),
                                         state: try XCTUnwrap(r["state"] as? String, name + ": plan row state"),
                                         takeable: r["takeable"] as? Bool ?? false))
        }
        return TC.PlanFrame(mode: o["mode"] as? String ?? "now", at: int(o["at"]), rows: rows,
                            keep: o["keep"] as? [String] ?? [], window: int(o["window"]) ?? 0, words: o["words"] as? String,
                            failed: o["failed"] as? Bool ?? false, askDue: o["askDue"] as? Bool ?? false,
                            lastAsk: int(o["lastAsk"]))
    }

    /// (S2a) The start gate's part of a frame from its canonical JSON (tc-inv-vectors.json), as `start` writes it.
    static func startIn(_ o: [String: Any], _ name: String) throws -> TC.StartFrame {
        let d: String = o["decision"] as? String ?? "wait"
        let decision = try XCTUnwrap(TC.StartFrame.Decision(rawValue: d), name + ": start decision " + d)
        var ask: TC.AskIn?
        if let a = o["ask"] as? [String: Any] {
            ask = TC.AskIn(rows: a["rows"] as? [String] ?? [], loud: a["loud"] as? Bool ?? false, why: a["why"] as? String ?? "")
        }
        var st = TC.StartFrame(place: o["place"] as? String ?? "", best: o["best"] as? String, level: int(o["level"]),
                               tie: o["tie"] as? [String] ?? [], looks: int(o["looks"]) ?? 0, decision: decision,
                               key: o["key"] as? String, why: o["why"] as? String ?? "", ask: ask,
                               longWay: o["longWay"] as? Bool ?? false)
        if let b = o["boardingVehicle"] as? [String: Any] {
            st.boardingVehicle = TC.Boarding(key: b["key"] as? String ?? "", line: b["line"] as? String ?? "",
                                             kind: try kind(b["kind"], name), level: int(b["level"]) ?? 0)
        }
        return st
    }

    /// The snapshot's vehicle input (a ride input's `vehicle`, an INV-07 case's `vehicle`).
    static func vehicleIn(_ v: [String: Any], _ name: String) throws -> TC.RideIn.Vehicle {
        var feed: TC.TimeIn.Feed?
        if let f = v["source"] as? String { feed = try XCTUnwrap(TC.TimeIn.Feed(rawValue: f), name + ": vehicle source") }
        return TC.RideIn.Vehicle(tripId: v["tripId"] as? String ?? "", line: v["line"] as? String ?? "",
                                 kind: try kind(v["kind"], name), headsign: v["headsign"] as? String ?? "",
                                 title: v["title"] as? String ?? "", how: v["how"] as? String ?? "gps", source: feed)
    }

    /// The ride part of a frame from its canonical JSON (tc-project-vectors.json, tc-inv-vectors.json), as `ride`
    /// writes it.
    static func rideFrameIn(_ o: [String: Any], _ name: String) throws -> TC.RideFrame {
        let v = try XCTUnwrap(o["vehicle"] as? [String: Any], name + ": ride vehicle")
        var feed: TC.TimeIn.Feed?
        if let f = v["source"] as? String { feed = try XCTUnwrap(TC.TimeIn.Feed(rawValue: f), name + ": vehicle source") }
        let vehicle = TC.RideFrame.Vehicle(key: v["key"] as? String ?? "", line: v["line"] as? String ?? "",
                                           kind: try kind(v["kind"], name), headsign: v["headsign"] as? String ?? "",
                                           title: v["title"] as? String ?? "", how: v["how"] as? String ?? "", source: feed)
        let t = try XCTUnwrap(o["to"] as? [String: Any], name + ": ride to")
        let callsName: String = t["calls"] as? String ?? "unknown"
        let to = TC.RideFrame.To(name: t["name"] as? String ?? "", short: t["short"] as? String ?? "",
                                 spoken: t["spoken"] as? String ?? "", key: t["key"] as? String ?? "",
                                 calls: try XCTUnwrap(TC.RideFrame.Calls(rawValue: callsName), name + ": calls " + callsName),
                                 index: int(t["index"]), planned: t["planned"] as? String ?? "",
                                 offPlan: t["offPlan"] as? Bool ?? false, cutAt: t["cutAt"] as? String)
        var next: TC.RideFrame.Next?
        if let n = o["nextStop"] as? [String: Any] { next = TC.RideFrame.Next(name: n["name"] as? String ?? "", at: int(n["at"])) }
        let phaseName: String = o["phase"] as? String ?? "riding"
        return TC.RideFrame(key: o["key"] as? String ?? "", legNo: int(o["legNo"]) ?? 1, legCount: int(o["legCount"]) ?? 1,
                            phase: try XCTUnwrap(TC.RideIn.Phase(rawValue: phaseName), name + ": phase " + phaseName),
                            vehicle: vehicle, known: o["known"] as? Bool ?? true, planned: o["planned"] as? Bool ?? false,
                            to: to, boardIndex: int(o["boardIndex"]),
                            arrival: try (o["arrival"] as? [String: Any]).map { try timeViewIn($0, name) },
                            metres: int(o["metres"]), distanceText: o["distanceText"] as? String, progress: num(o["progress"]),
                            nextStop: next, lockTitle: o["lockTitle"] as? String ?? "", dockTitle: o["dockTitle"] as? String ?? "",
                            kicker: o["kicker"] as? String, words: o["words"] as? String,
                            showChange: o["showChange"] as? Bool ?? false, tz: int(o["tz"]) ?? 3600,
                            stops: try (o["stops"] as? [[String: Any]])?.map { try stopIn($0, name) },
                            along: try (o["along"] as? [String: Any]).map { try alongIn($0, name) },
                            metresBy: try (o["metresBy"] as? String).map { b in
                                try XCTUnwrap(TC.RideFrame.MetresBy(rawValue: b), name + ": metresBy " + b) },
                            fromBoardM: int(o["fromBoardM"]))
    }

    /// A `TimeView` from JSON, as `timeView` writes it.
    static func timeViewIn(_ a: [String: Any], _ name: String) throws -> TC.TimeView {
        let sourceName: String = a["source"] as? String ?? ""
        let source = try XCTUnwrap(TC.TimeView.Source(rawValue: sourceName), name + ": arrival source " + sourceName)
        var feed: TC.TimeIn.Feed?
        if let f = a["feed"] as? String { feed = try XCTUnwrap(TC.TimeIn.Feed(rawValue: f), name + ": arrival feed " + f) }
        return TC.TimeView(at: try XCTUnwrap(int(a["at"]), name + ": arrival at"), scheduled: int(a["scheduled"]),
                           source: source, feed: feed, asOf: int(a["asOf"]), ageS: int(a["ageS"]),
                           live: a["live"] as? Bool ?? false, stale: a["stale"] as? Bool ?? false,
                           delayMin: int(a["delayMin"]), label: a["label"] as? String ?? "")
    }

    /// Effects from JSON (tc-inv-vectors.json): `{"kind": "stopWatching", "why": …}`,
    /// `{"kind": "log", "logKind": "ride", "line": …}`.
    static func effectsIn(_ list: [[String: Any]], _ name: String) throws -> [TC.Effect] {
        var out: [TC.Effect] = []
        for e in list {
            let kind: String = e["kind"] as? String ?? ""
            switch kind {
            case "stopWatching":
                out.append(.stopWatching(why: try XCTUnwrap(e["why"] as? String, name + ": stopWatching why")))
            case "log":
                let logKind: String = e["logKind"] as? String ?? "ride"
                let k: TC.LogKind = try XCTUnwrap(TC.LogKind(rawValue: logKind), name + ": logKind " + logKind)
                out.append(.log(kind: k, line: try XCTUnwrap(e["line"] as? String, name + ": log line")))
            case "adoptWayOn":
                out.append(.adoptWayOn(id: e["id"] as? String ?? "", legNo: int(e["legNo"]) ?? 0,
                                       vehicleKey: e["vehicleKey"] as? String ?? "", stopKey: e["stopKey"] as? String ?? "",
                                       name: e["name"] as? String ?? "",
                                       callIndex: try XCTUnwrap(int(e["callIndex"]), name + ": adoptWayOn callIndex")))
            case "notice":
                out.append(.notice(id: e["id"] as? String ?? "", kind: e["noticeKind"] as? String ?? "",
                                   title: e["title"] as? String ?? "", body: e["body"] as? String ?? ""))
            case "startRide":
                out.append(.startRide(vehicleKey: try XCTUnwrap(e["vehicleKey"] as? String, name + ": startRide vehicleKey"),
                                      why: e["why"] as? String ?? "",
                                      allowLongWayRefusal: e["allowLongWayRefusal"] as? Bool ?? false))
            case "ask":
                out.append(.ask(TC.AskIn(rows: e["rows"] as? [String] ?? [], loud: e["loud"] as? Bool ?? false,
                                         why: e["why"] as? String ?? "")))
            case "outcome":
                out.append(.outcome(toLeg: int(e["toLeg"]) ?? 0, outcome: e["outcome"] as? String ?? "",
                                    plannedKey: e["plannedKey"] as? String ?? "", boardedKey: e["boardedKey"] as? String))
            case "want":
                out.append(.want(TC.WantIn(what: e["what"] as? String ?? "", rideKey: e["rideKey"] as? String ?? "")))
            case "memo":
                out.append(.memo(try memoIn(try XCTUnwrap(e["memo"] as? [String: Any], name + ": memo"), name)))
            case "edit":
                out.append(.edit(what: e["what"] as? String ?? "", version: int(e["version"]) ?? 0, by: e["by"] as? String ?? ""))
            case "offer":
                out.append(.offer(what: e["what"] as? String ?? "", version: int(e["version"]) ?? 0))
            default:
                XCTFail(name + ": an effect kind this runner doesn't know: " + kind)
            }
        }
        return out
    }

    /// An effect as a JSON object: `kind` and its fields (as tc-inv-vectors.json writes them).
    static func effect(_ e: TC.Effect) -> [String: Any] {
        switch e {
        case .log(let kind, let line): return ["kind": "log", "logKind": kind.rawValue, "line": line]
        case .stopWatching(let why): return ["kind": "stopWatching", "why": why]
        case .adoptWayOn(let id, let legNo, let vehicleKey, let stopKey, let stop, let callIndex):
            return ["kind": "adoptWayOn", "id": id, "legNo": legNo, "vehicleKey": vehicleKey, "stopKey": stopKey,
                    "name": stop, "callIndex": callIndex]
        case .notice(let id, let kind, let title, let body):
            return ["kind": "notice", "id": id, "noticeKind": kind, "title": title, "body": body]
        case .startRide(let key, let why, let flag):
            return ["kind": "startRide", "vehicleKey": key, "why": why, "allowLongWayRefusal": flag]
        case .ask(let a):
            return ["kind": "ask", "rows": a.rows, "loud": a.loud, "why": a.why]
        case .outcome(let toLeg, let o, let planned, let boarded):
            var out: [String: Any] = ["kind": "outcome", "toLeg": toLeg, "outcome": o, "plannedKey": planned]
            if let b = boarded { out["boardedKey"] = b }
            return out
        case .want(let w):
            return ["kind": "want", "what": w.what, "rideKey": w.rideKey]
        case .memo(let m):
            return ["kind": "memo", "memo": memo(m)]
        case .edit(let w, let v, let b):
            return ["kind": "edit", "what": w, "version": v, "by": b]
        case .offer(let w, let v):
            return ["kind": "offer", "what": w, "version": v]
        }
    }

    /// One line of canonical JSON: keys sorted bytewise, nulls left out, whole numbers without a fraction.
    static func canonical(_ o: Any) -> String {
        if let d = o as? [String: Any] {
            let keys: [String] = d.keys.filter { !(d[$0] is NSNull) }.sorted(by: TC.Num.bytesLess)
            let parts: [String] = keys.map { quote($0) + ":" + canonical(d[$0] ?? NSNull()) }
            return "{" + parts.joined(separator: ",") + "}"
        }
        if let a = o as? [Any] { return "[" + a.map(canonical).joined(separator: ",") + "]" }
        if let s = o as? String { return quote(s) }
        // (a parsed JSON number of 0 or 1 also casts to Bool: the type tells)
        if isBool(o), let b = o as? Bool { return b ? "true" : "false" }
        if let n = o as? NSNumber {
            let x: Double = n.doubleValue
            if x == x.rounded(), abs(x) < 9e15 { return String(Int(x)) }
            return String(x)
        }
        if let i = o as? Int { return String(i) }
        if let x = o as? Double { return x == x.rounded() && abs(x) < 9e15 ? String(Int(x)) : String(x) }
        return "null"
    }

    private static func quote(_ s: String) -> String {
        var out = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if u.value < 0x20 {
                    out += String(format: "\\u%04x", u.value)
                } else {
                    out.unicodeScalars.append(u)
                }
            }
        }
        return out + "\""
    }
}
