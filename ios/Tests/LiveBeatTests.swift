import XCTest

/// (0.42.23) Live links stay fresh while you stand still (`LiveBeat`): the tick without a fix and what goes out, against
/// docs/live-heartbeat-vectors.json (the vectors Android checks too), and what counts as a change at once.
final class LiveBeatTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "live-heartbeat-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/live-heartbeat-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func cases(_ k: String) throws -> [[String: Any]] { try XCTUnwrap(v[k] as? [[String: Any]], k) }
    private func date(_ c: [String: Any], _ k: String) -> Date? {
        guard let n = c[k] as? Double else { return nil }
        return Date(timeIntervalSince1970: n)
    }
    private func str(_ c: [String: Any], _ k: String) -> String { (c[k] as? String) ?? "" }

    func test_constants() {
        XCTAssertEqual(v["every"] as? Double, LiveBeat.every)
        XCTAssertEqual(v["minGap"] as? Double, LiveBeat.minGap)
        XCTAssertEqual(v["tickEvery"] as? Double, LiveBeat.tickEvery)
        XCTAssertEqual(LiveBeat.tickEvery, RideTick.every)
    }

    func test_tick() throws {
        for c in try cases("tick") {
            let now: Date = try XCTUnwrap(date(c, "now"))
            let got: Bool = LiveBeat.tick(running: (c["running"] as? Bool) ?? false, sharing: (c["sharing"] as? Bool) ?? false,
                                          lastTick: date(c, "lastTick"), now: now)
            XCTAssertEqual(got, c["want"] as? Bool, str(c, "name"))
        }
    }

    func test_decide() throws {
        for c in try cases("decide") {
            let now: Date = try XCTUnwrap(date(c, "now"))
            let got: LiveBeat.Send = LiveBeat.decide(sharing: (c["sharing"] as? Bool) ?? false, lastSent: date(c, "lastSent"),
                                                     lastKey: str(c, "lastKey"), key: str(c, "key"),
                                                     lastBody: str(c, "lastBody"), body: str(c, "body"), now: now)
            XCTAssertEqual(got.rawValue, str(c, "want"), str(c, "name"))
        }
    }

    private var waiting: LiveState {
        var s = LiveState(name: "Sam", state: "waiting", mode: "train", t: Date(timeIntervalSince1970: 1_800_000_000))
        s.line = "IC"
        s.from = "Station A"
        s.to = "Station B"
        s.dep = Date(timeIntervalSince1970: 1_800_000_600)
        s.late = 2
        s.leg = 0
        s.legs = [LiveLeg(mode: "train", line: "IC", from: "Station A", to: "Station B", depPlatform: "3")]
        return s
    }

    func test_keyChangesAtOnce() {
        let a: LiveState = waiting
        var plat: LiveState = a
        plat.legs?[0].depPlatform = "5"
        XCTAssertNotEqual(LiveBeat.key(a), LiveBeat.key(plat), "a new platform")
        var late: LiveState = a
        late.late = 6
        XCTAssertNotEqual(LiveBeat.key(a), LiveBeat.key(late), "a new delay")
        var dep: LiveState = a
        dep.dep = a.dep?.addingTimeInterval(240)
        XCTAssertNotEqual(LiveBeat.key(a), LiveBeat.key(dep), "a new departure time")
        var on: LiveState = a
        on.state = "riding"
        XCTAssertNotEqual(LiveBeat.key(a), LiveBeat.key(on), "boarded")
        var later: LiveState = a
        later.t = a.t.addingTimeInterval(45)
        XCTAssertEqual(LiveBeat.key(a), LiveBeat.key(later), "time alone isn't a change")
        // (2026-12-06) Listening now: a new song (or none) goes at once (LiveRules.key holds its title); seen again: no
        var song: LiveState = a
        song.music = LiveMusic(title: "Song A", artist: "Test", app: "Apple Music", url: nil, coverUrl: nil, at: "2026-12-06T21:30:00Z")
        XCTAssertNotEqual(LiveBeat.key(a), LiveBeat.key(song), "a song started")
        var next: LiveState = song
        next.music?.title = "Song B"
        XCTAssertNotEqual(LiveBeat.key(song), LiveBeat.key(next), "a new song")
        var seen: LiveState = song
        seen.music?.at = "2026-12-06T21:30:30Z"
        XCTAssertEqual(LiveBeat.key(song), LiveBeat.key(seen), "the same song seen again isn't a change")
    }

    func test_bodyLeavesOutWhenWritten() {
        let a: LiveState = waiting
        var later: LiveState = a
        later.t = a.t.addingTimeInterval(45)
        XCTAssertEqual(LiveBeat.body(a), LiveBeat.body(later))
        XCTAssertEqual(LiveBeat.body(a).count, 32)
        var moved: LiveState = a
        moved.pos = LiveState.Position(lat: 51.56, lon: 5.08, at: a.t)
        XCTAssertNotEqual(LiveBeat.body(a), LiveBeat.body(moved))
        var eta: LiveState = a
        eta.eta = a.t.addingTimeInterval(1800)
        XCTAssertNotEqual(LiveBeat.body(a), LiveBeat.body(eta))
    }
}
