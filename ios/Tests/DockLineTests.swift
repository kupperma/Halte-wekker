import XCTest

/// (0.54.0) The D6 trip dock's line, ring and button against docs/dock-line-vectors.json (Android checks the same).
final class DockLineTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "dock-line-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/dock-line-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private static func num(_ o: Any?) -> Double { (o as? NSNumber)?.doubleValue ?? 0 }
    private static func opt(_ o: Any?) -> Double? { (o as? NSNumber)?.doubleValue }
    private static func str(_ o: Any?) -> String { o as? String ?? "" }
    private static func bool(_ o: Any?) -> Bool { o as? Bool ?? false }
    private func cases(_ k: String) throws -> [[String: Any]] { try XCTUnwrap(v[k] as? [[String: Any]], k) }

    private static func rides(_ o: Any?) -> [DockLine.Ride] {
        (o as? [[String: Any]] ?? []).map { r in
            DockLine.Ride(departure: num(r["departure"]), arrival: num(r["arrival"]), label: str(r["label"]), isTrain: bool(r["isTrain"]))
        }
    }

    private static func part(_ o: [String: Any]) -> DockLine.Part {
        DockLine.Part(kind: DockLine.Kind(rawValue: str(o["kind"])) ?? .ride, x: num(o["x"]), w: num(o["w"]), start: num(o["start"]),
                      ride: (o["ride"] as? NSNumber)?.intValue)
    }

    private static func parts(_ o: Any?) -> [DockLine.Part] { (o as? [[String: Any]] ?? []).map(part) }

    private static func label(_ o: Any?) -> DockLine.Label? {
        guard let d = o as? [String: Any] else { return nil }
        return DockLine.Label(text: str(d["text"]), x: num(d["x"]), w: num(d["w"]))
    }

    private static func state(_ s: String) -> TripDock.State {
        switch s {
        case "leaveSoon": return .leaveSoon
        case "atStop": return .atStop
        default: return TripDock.State(rawValue: s) ?? .empty
        }
    }

    private static func ask(_ s: String) -> BoardAsk.Prompt { BoardAsk.Prompt(rawValue: s) ?? .nothing }

    func test_constants() throws {
        let c = try XCTUnwrap(v["constants"] as? [String: Any])
        XCTAssertEqual(DockLine.gap, Self.num(c["gap"]))
        XCTAssertEqual(DockLine.tick, Self.num(c["tick"]))
        XCTAssertEqual(DockLine.minWalk, Self.num(c["minWalk"]))
        XCTAssertEqual(DockLine.minChip, Self.num(c["minChip"]))
        XCTAssertEqual(DockLine.minWalkSeconds, Self.num(c["minWalkSeconds"]))
        XCTAssertEqual(DockLine.chipPad, Self.num(c["chipPad"]))
        XCTAssertEqual(DockLine.labelGap, Self.num(c["labelGap"]))
        XCTAssertEqual(DockLine.walker, Self.num(c["walker"]))
        XCTAssertEqual(DockLine.ringFull, (c["ringFull"] as? NSNumber)?.intValue)
        XCTAssertEqual(DockLine.walkShare, Self.num(c["walkShare"]))
        XCTAssertEqual(DockLine.walkEndShare, Self.num(c["walkEndShare"]))
        XCTAssertEqual(DockLine.freshFix, Self.num(c["freshFix"]))
        XCTAssertEqual(DockLine.minStartMetres, Self.num(c["minStartMetres"]))
        XCTAssertEqual(DockLine.earlyShare, Self.num(c["earlyShare"]))
        XCTAssertEqual(DockLine.earlyMetres, Self.num(c["earlyMetres"]))
        XCTAssertEqual(DockLine.atStopMetres, Self.num(c["atStopMetres"]))
        XCTAssertEqual(DockLine.awayMetres, Self.num(c["awayMetres"]))
    }

    func test_layouts() throws {
        for c in try cases("layouts") {
            let n = Self.str(c["name"])
            let got = DockLine.parts(width: Self.num(c["width"]), leave: Self.num(c["leave"]), rides: Self.rides(c["rides"]), end: Self.num(c["end"]))
            let want = Self.parts(c["parts"])
            XCTAssertEqual(got.count, want.count, n)
            for (g, w) in zip(got, want) {
                XCTAssertEqual(g.kind, w.kind, n)
                XCTAssertEqual(g.x, w.x, accuracy: 0.01, n)
                XCTAssertEqual(g.w, w.w, accuracy: 0.01, n)
                XCTAssertEqual(g.start, w.start, n)
                XCTAssertEqual(g.ride, w.ride, n)
            }
        }
    }

    func test_chipLabels() throws {
        for c in try cases("chipLabel") {
            XCTAssertEqual(DockLine.chipLabelShows(chipWidth: Self.num(c["chipWidth"]), labelWidth: Self.num(c["labelWidth"])),
                           Self.bool(c["shows"]), Self.str(c["name"]))
        }
        for c in try cases("chipLabelX") {
            let p = Self.part(try XCTUnwrap(c["part"] as? [String: Any]))
            XCTAssertEqual(DockLine.chipLabelX(p, labelWidth: Self.num(c["labelWidth"])), Self.num(c["x"]), accuracy: 0.01)
        }
    }

    func test_times() throws {
        for c in try cases("times") {
            let n = Self.str(c["name"])
            let got = DockLine.times(Self.parts(c["parts"]), width: Self.num(c["width"]), texts: c["texts"] as? [String] ?? [],
                                     widths: (c["widths"] as? [NSNumber] ?? []).map(\.doubleValue), arrive: Self.str(c["arrive"]),
                                     arriveWidth: Self.num(c["arriveWidth"]))
            let want = (c["labels"] as? [[String: Any]] ?? []).compactMap { Self.label($0) }
            XCTAssertEqual(got.fits, Self.bool(c["fits"]), n)
            XCTAssertEqual(got.labels.count, want.count, n)
            for (g, w) in zip(got.labels, want) {
                XCTAssertEqual(g.text, w.text, n)
                XCTAssertEqual(g.x, w.x, accuracy: 0.01, n)
                XCTAssertEqual(g.w, w.w, n)
            }
        }
    }

    func test_walker() throws {
        let w = try XCTUnwrap(v["walker"] as? [String: Any])
        let leave = Self.num(w["leave"]), dep = Self.num(w["departure"])
        let ps = DockLine.parts(width: Self.num(w["width"]), leave: leave, rides: Self.rides(w["rides"]), end: Self.num(w["end"]))
        for c in w["cases"] as? [[String: Any]] ?? [] {
            let n = Self.str(c["name"])
            if c["parts"] != nil {
                XCTAssertNil(DockLine.walkerX(Self.parts(c["parts"]), walked: 0), n)
                continue
            }
            XCTAssertEqual(DockLine.walked(now: Self.num(c["now"]), leave: leave, departure: dep), Self.num(c["walked"]), accuracy: 0.0001, n)
            let x = try XCTUnwrap(DockLine.walkerX(ps, walked: DockLine.walked(now: Self.num(c["now"]), leave: leave, departure: dep)), n)
            XCTAssertEqual(x, try XCTUnwrap(Self.opt(c["x"])), accuracy: 0.01, n)
            // never on a chip: inside the walk
            let walk = try XCTUnwrap(ps.first { $0.kind == .walk })
            XCTAssertLessThanOrEqual(x + DockLine.walker, walk.end + 0.001, n)
        }
    }

    /// (0.54.1) The first walk gets at least its share of the line, the walk at the end at most its share.
    func test_shares() throws {
        for c in try cases("layouts") {
            let n = Self.str(c["name"])
            let width = Self.num(c["width"])
            let got = DockLine.parts(width: width, leave: Self.num(c["leave"]), rides: Self.rides(c["rides"]), end: Self.num(c["end"]))
            if let w = got.first(where: { $0.kind == .walk }) { XCTAssertGreaterThanOrEqual(w.w, DockLine.walkShare * width - 0.01, n) }
            if let e = got.first(where: { $0.kind == .walkEnd }) {
                XCTAssertLessThanOrEqual(e.w, max(DockLine.minChip, DockLine.walkEndShare * width) + 0.01, n)
            }
            // the tick stays the end: the last part stops a gap before it
            if let last = got.last { XCTAssertEqual(last.end + DockLine.gap + DockLine.tick, width, accuracy: 0.01, n) }
        }
    }

    /// (0.54.1) The walker by the distance covered (a fresh position), else the clock; ready before the leave time.
    func test_walk() throws {
        for c in try cases("walk") {
            let n = Self.str(c["name"])
            let got = DockLine.walk(now: Self.num(c["now"]), leave: Self.num(c["leave"]), departure: Self.num(c["departure"]),
                                    start: Self.opt(c["start"]), metres: Self.opt(c["metres"]), fixAge: Self.opt(c["fixAge"]))
            XCTAssertEqual(got.walked, Self.num(c["walked"]), accuracy: 0.0001, n)
            XCTAssertEqual(got.ready, Self.bool(c["ready"]), n)
            XCTAssertEqual(got.byPlace, Self.bool(c["byPlace"]), n)
            XCTAssertEqual(got.waiting, Self.bool(c["waiting"]), n)
        }
        for c in try cases("walkStart") {
            let n = Self.str(c["name"])
            let got = DockLine.walkStart(previous: Self.opt(c["previous"]), metres: Self.opt(c["metres"]), timeWalked: Self.num(c["timeWalked"]))
            if let want = Self.opt(c["start"]) {
                XCTAssertEqual(try XCTUnwrap(got, n), want, accuracy: 0.01, n)
            } else {
                XCTAssertNil(got, n)
            }
        }
    }

    func test_you() throws {
        for c in try cases("you") {
            let n = Self.str(c["name"])
            let walk = Self.part(try XCTUnwrap(c["walk"] as? [String: Any]))
            let got = DockLine.you(walkerX: Self.num(c["walkerX"]), width: Self.num(c["width"]), walk: walk, first: Self.label(c["first"]))
            XCTAssertEqual(got.x, Self.num(c["x"]), accuracy: 0.01, n)
            XCTAssertEqual(got.shows, Self.bool(c["shows"]), n)
        }
    }

    func test_ring() throws {
        for c in try cases("ring") {
            let n = Self.str(c["name"])
            let m = DockLine.minutes(target: Self.num(c["target"]), now: Self.num(c["now"]))
            XCTAssertEqual(m, (c["minutes"] as? NSNumber)?.intValue, n)
            XCTAssertEqual(DockLine.progress(m), Self.num(c["progress"]), accuracy: 0.0001, n)
            XCTAssertEqual(DockLine.tone(m).rawValue, Self.str(c["tone"]), n)
            let t = DockLine.ringText(m)
            XCTAssertEqual(t.number, Self.str(c["number"]), n)
            XCTAssertEqual(t.unit, Self.str(c["unit"]), n)
        }
        for c in try cases("ringTargets") {
            let s = Self.str(c["state"])
            let got = DockLine.ringTarget(state: Self.state(s), leave: 1, departure: 2)
            XCTAssertEqual(got, Self.str(c["target"]) == "leave" ? 1 : 2, s)
        }
    }

    /// (0.54.18, field: "5:41" over "h" ran into the ring) the ring's words; far off, the time itself, empty.
    func test_ringFace() throws {
        for c in try cases("ringFace") {
            let n = Self.str(c["name"])
            let m: Int = (c["minutes"] as? NSNumber)?.intValue ?? 0
            let f = DockLine.face(m, atStop: Self.bool(c["atStop"]), time: Self.str(c["time"]))
            XCTAssertEqual(f, DockLine.Face(top: c["top"] as? String, number: Self.str(c["number"]), unit: Self.str(c["unit"]), far: Self.bool(c["far"])), n)
            XCTAssertEqual(DockLine.faceProgress(m), Self.num(c["progress"]), accuracy: 0.0001, n)
        }
        let k = try XCTUnwrap(v["constants"] as? [String: Any])
        XCTAssertEqual((k["ringFar"] as? NSNumber)?.intValue, DockLine.ringFar)
        XCTAssertEqual((k["ctaMax"] as? NSNumber)?.intValue, DockLine.ctaMax)
        for c in (v["words"] as? [String: Any])?["stopName"] as? [[String: Any]] ?? [] {
            XCTAssertLessThanOrEqual(Self.str(c["walk"]).count, DockLine.ctaMax, Self.str(c["walk"]))
        }
    }

    func test_primary() throws {
        for c in try cases("primary") {
            let got = DockLine.primary(state: Self.state(Self.str(c["state"])), ask: Self.ask(Self.str(c["ask"])), canWalk: Self.bool(c["canWalk"]),
                                       hasNext: Self.bool(c["hasNext"]), planned: Self.bool(c["planned"]), atStop: Self.bool(c["atStop"]))
            XCTAssertEqual(got.rawValue, Self.str(c["primary"]), "\(c)")
        }
    }

    /// (0.54.9) At the stop you board at: by a fresh position within 60 m, or a walk of 0 with nothing saying you're away.
    func test_atBoardingStop() throws {
        for c in try cases("atBoardingStop") {
            XCTAssertEqual(DockLine.atBoardingStop(walkSeconds: Self.num(c["walkSeconds"]), metres: Self.opt(c["metres"]), fixAge: Self.opt(c["fixAge"])),
                           Self.bool(c["atStop"]), Self.str(c["name"]))
        }
    }

    /// (0.54.9) Waiting at the stop on a walk of 0: the walk is still drawn, and the walker stands at its end, by the chip.
    func test_waitingWalker() throws {
        let w = try XCTUnwrap(v["waitingWalker"] as? [String: Any])
        let l = try XCTUnwrap(try cases("layouts").first { Self.str($0["name"]) == Self.str(w["layout"]) })
        let ps = DockLine.parts(width: Self.num(l["width"]), leave: Self.num(l["leave"]), rides: Self.rides(l["rides"]), end: Self.num(l["end"]))
        let x = try XCTUnwrap(DockLine.walkerX(ps, walked: Self.num(w["walked"])))
        XCTAssertEqual(x, Self.num(w["x"]), accuracy: 0.01)
        let chip = try XCTUnwrap(ps.first { $0.kind == .ride })
        XCTAssertEqual(chip.x, Self.num(w["chipX"]), accuracy: 0.01)
        XCTAssertEqual(x + DockLine.walker + DockLine.gap, chip.x, accuracy: 0.01)
    }

    func test_words() throws {
        let w = try XCTUnwrap(v["words"] as? [String: Any])
        for c in w["titles"] as? [[String: Any]] ?? [] {
            XCTAssertEqual(DockLine.title(line: Self.str(c["line"]), isTrain: Self.bool(c["isTrain"]), time: Self.str(c["time"])), Self.str(c["title"]))
        }
        for c in w["subs"] as? [[String: Any]] ?? [] {
            XCTAssertEqual(DockLine.sub(state: Self.state(Self.str(c["state"])), leave: Self.str(c["leave"]), stop: Self.str(c["stop"]),
                                        arrive: Self.str(c["arrive"]), time: Self.str(c["time"]), from: c["from"] as? String), Self.str(c["sub"]))
        }
        for c in w["arrive"] as? [[String: Any]] ?? [] {
            XCTAssertEqual(DockLine.arriveWord(home: Self.bool(c["home"]), place: Self.str(c["place"])), Self.str(c["word"]))
        }
        for c in w["ringSpoken"] as? [[String: Any]] ?? [] {
            XCTAssertEqual(DockLine.ringSpoken((c["minutes"] as? NSNumber)?.intValue ?? 0, atStop: Self.bool(c["atStop"]), time: c["time"] as? String),
                           Self.str(c["words"]))
        }
        for c in w["stopName"] as? [[String: Any]] ?? [] {
            let spot: String? = c["spot"] as? String
            XCTAssertEqual(DockLine.stopName(Self.str(c["stop"]), spot: spot), Self.str(c["name"]))
            XCTAssertEqual(DockLine.walkTitle(Self.str(c["stop"]), spot: spot), Self.str(c["walk"]))
        }
        for c in w["waitTitle"] as? [[String: Any]] ?? [] {
            XCTAssertEqual(DockLine.waitTitle(line: Self.str(c["line"]), isTrain: Self.bool(c["isTrain"])), Self.str(c["title"]))
        }
        for c in w["spoken"] as? [[String: Any]] ?? [] {
            let rs: [(line: String, isTrain: Bool)] = (c["rides"] as? [[String: Any]] ?? []).map { (line: Self.str($0["line"]), isTrain: Self.bool($0["isTrain"])) }
            XCTAssertEqual(DockLine.spoken(walk: (c["walk"] as? NSNumber)?.intValue ?? 0, stop: Self.str(c["stop"]), rides: rs,
                                           firstTime: Self.str(c["firstTime"]), arrive: Self.str(c["arrive"]), arriveTime: Self.str(c["arriveTime"])),
                           Self.str(c["words"]))
        }
    }
}
