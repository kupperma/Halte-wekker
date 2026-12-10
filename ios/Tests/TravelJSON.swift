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

    // MARK: the canonical frame

    /// The frame as a JSON object: keys as in SPEC 3.3, nils left out.
    static func frame(_ f: TC.Frame) -> [String: Any] {
        var out: [String: Any] = ["t": f.t]
        if let w = f.watch { out["watch"] = watch(w) }
        return out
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
        return f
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
        if let b = o as? Bool { return b ? "true" : "false" }
        if let i = o as? Int { return String(i) }
        if let n = o as? NSNumber {
            let x: Double = n.doubleValue
            if x == x.rounded(), abs(x) < 9e15 { return String(Int(x)) }
            return String(x)
        }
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
