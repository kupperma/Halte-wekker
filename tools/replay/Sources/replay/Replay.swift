import Foundation

// A leg's GPS points through the app's on-board matcher, look by look, and how it did.

/// What was shown at a moment: the vehicle's key ("305·7821"), nil while nothing is.
struct Shown: Equatable {
    var at: Date
    var key: String?
}

/// What a leg's replay can be judged against (navigation rebuild S0, VECTORS-PLAN 7.5). For a past day Transitous's
/// /v1/map/trips answers with the timetable only: no live times and no vehicle GPS of that moment (`Fetch.swift`). The
/// matcher judged against that scored 0 %, which measured the missing world data, not the matcher, so such a leg isn't
/// scored.
enum World: String, Codable, Equatable {
    /// A vehicle around the leg has live times or its own GPS.
    case live
    /// Vehicles around the leg by their timetable only.
    case timetableOnly
    /// No vehicle around the leg.
    case none

    /// The world of `leg`: the vehicles with a piece from 150 s before its first point to 90 s after its last (as the
    /// replay asks around each look).
    static func of(_ leg: ReplayLeg, tracks: [VehicleTrack]) -> World {
        let from = leg.start.addingTimeInterval(-150), to = leg.end.addingTimeInterval(90)
        let near = tracks.filter { v in v.pieces.contains { $0.arrival >= from && $0.departure <= to } }
        if near.isEmpty { return .none }
        return near.contains { $0.realTime || $0.gps != nil } ? .live : .timetableOnly
    }

    var scored: Bool { self == .live }

    /// Why a leg isn't scored.
    var words: String {
        switch self {
        case .live: return "live"
        case .timetableOnly: return "timetable-only (Transitous /v1/map/trips)"
        case .none: return "no vehicles around it"
        }
    }
}

/// How one timeline of what was shown did against the vehicle you were on.
struct Score: Equatable, Codable {
    /// Seconds from the leg's first point until it showed `truth` and kept it to the end; nil: it didn't end on it.
    var settle: Double?
    /// Times it changed from one vehicle to another.
    var flips: Int
    /// Share of the moments it showed `truth` (of all, nothing shown counts as not).
    var onTruth: Double
    /// Seconds until it first showed anything; nil: never.
    var firstShown: Double?
    /// The moments scored.
    var moments: Int
    /// The vehicle it ended on.
    var endedOn: String?
    /// What it was judged against; only a `live` world is scored (the app's own timeline always is).
    var world: World = .live

    var settled: Bool { settle != nil }

    /// "n/a: no world data" for a leg whose world isn't scored, else nil.
    var notScored: String? { world.scored ? nil : "n/a: no world data" }

    static func of(_ timeline: [Shown], truth: String?, start: Date, world: World = .live) -> Score {
        var flips = 0, last: String?
        for s in timeline {
            if let k = s.key { if let l = last, l != k { flips += 1 }; last = k }
        }
        var settle: Double?
        if let truth, let lastKey = timeline.last?.key, lastKey == truth {
            var i = timeline.count - 1
            while i > 0, timeline[i - 1].key == truth { i -= 1 }
            settle = max(0, timeline[i].at.timeIntervalSince(start))
        }
        let hits = timeline.filter { truth != nil && $0.key == truth }.count
        let first = timeline.first { $0.key != nil }.map { max(0, $0.at.timeIntervalSince(start)) }
        return Score(settle: settle, flips: flips, onTruth: timeline.isEmpty ? 0 : Double(hits) / Double(timeline.count),
                     firstShown: first, moments: timeline.count, endedOn: timeline.last?.key, world: world)
    }
}

/// One look of the replay, for `--looks`.
struct Look: Equatable {
    var at: Date
    var judged: Int
    var passed: [String]
    var outcome: String
}

enum Replayer {
    /// What the app showed: the vehicle tag of each GPS point (it's the ride's vehicle at that moment).
    static func logged(_ leg: ReplayLeg) -> [Shown] {
        leg.fixes.map { Shown(at: Date(timeIntervalSince1970: $0.t), key: vehicleKey($0.veh)) }
    }

    /// The vehicles with a piece around `t` (the app asks for 150 s back, 90 s ahead).
    static func around(_ tracks: [VehicleTrack], _ t: Date) -> [VehicleTrack] {
        let from = t.addingTimeInterval(-150), to = t.addingTimeInterval(90)
        return tracks.filter { v in v.pieces.contains { $0.arrival >= from && $0.departure <= to } }
    }

    /// The on-board matcher, look by look every `every` seconds over the leg's points: the points of the last two
    /// minutes up to the look judged against every vehicle around (`VehicleMatch.judgeAll`), ranked
    /// (`VehicleMatch.rank`, the best 10 and the shown one), and the shown one chosen with the app's hysteresis
    /// (`VehicleMatch.decide`). Not moving (2.5 m/s, as the app) or too few points: no look, what's shown stays.
    static func replay(_ leg: ReplayLeg, tracks: [VehicleTrack], every: TimeInterval = 10, planned: String? = nil,
                       looks: ((Look) -> Void)? = nil) -> [Shown] {
        let fixes = leg.fixes.map(\.fix)
        guard let first = fixes.first, let last = fixes.last else { return [] }
        var out: [Shown] = []
        var shown: String?
        var state = SwitchState()
        var t = first.t.addingTimeInterval(every)
        let lines = Dictionary(tracks.map { ($0.tripId, $0.line) }, uniquingKeysWith: { a, _ in a })
        func key(_ id: String?) -> String? { id.map { FieldFormat.label($0, lines) } }
        while t <= last.t.addingTimeInterval(0.5) {
            defer { t = t.addingTimeInterval(every) }
            let recent = fixes.filter { $0.t <= t && $0.t > t.addingTimeInterval(-120) && $0.accuracy < 150 }
            guard let newest = recent.last, recent.count >= 2 else { out.append(Shown(at: t, key: key(shown))); continue }
            let oldest = recent.first!
            let avg = Geo.metres(oldest.p, newest.p) / max(1, newest.t.timeIntervalSince(oldest.t))
            let speed = max(newest.speed, avg)
            guard speed > 2.5, VehicleMatch.enough(recent) else { out.append(Shown(at: t, key: key(shown))); continue }
            let near = around(tracks, t)
            let judged = VehicleMatch.judgeAll(recent, near)
            let ranked = VehicleMatch.top(VehicleMatch.rank(judged, planned: planned), keep: shown ?? planned)
            let unsure = Set(judged.compactMap { j -> String? in
                if case .failure(let r) = j.result, r.notSure { return j.id }
                return nil
            })
            let live = Set(near.filter(\.realTime).map(\.tripId))
            let d = VehicleMatch.decide(shown: shown, ranked: ranked, liveIds: live, unsure: unsure, state: &state, now: t)
            switch d {
            case .switchTo(let id): shown = id
            case .keep(let id): shown = id
            case .undecided, .none: break
            }
            out.append(Shown(at: t, key: key(shown)))
            looks?(Look(at: t, judged: judged.count, passed: ranked.compactMap { key($0.id) },
                        outcome: FieldFormat.outcome(d, lines: lines, choosing: false)))
        }
        return out
    }
}

/// One leg's result: what the app did (its points' vehicle tags) and what the matcher does now (the replay).
struct LegResult: Codable {
    var install: String
    var ride: String
    var leg: String
    var truth: String?
    var truthFrom: String
    var minutes: Double
    var points: Int
    var vehicles: Int
    var logged: Score
    var replayed: Score?
    /// When the wake rules would have rung (0.33).
    var wake: WakeTimes?
    /// 0.34: the stopping pattern (train legs, with vehicles), and dead reckoning over the gaps in the points.
    var trains: TrainLook?
    var reckon: ReckonLook?
    /// 0.38: the moment you left the stop you got on at, and which one left it then.
    var depart: DepartLook? = nil
}

/// All legs together. Legs whose world isn't scored are counted in `notScored` and left out of the rest.
struct Summary: Codable, Equatable {
    var legs: Int
    var withTruth: Int
    var settled: Int
    var medianSettle: Double?
    var flips: Int
    var onTruth: Double
    var notScored: Int = 0
    /// The world of the legs not scored, when they all share one.
    var notScoredWorld: World? = nil

    /// `truths`: the scored legs with a vehicle you were on.
    static func of(_ all: [Score], truths: Int) -> Summary {
        let scores = all.filter { $0.world.scored }
        let unscored = all.filter { !$0.world.scored }
        let settles = scores.compactMap(\.settle).sorted()
        let median: Double? = settles.isEmpty ? nil
            : settles.count % 2 == 1 ? settles[settles.count / 2] : (settles[settles.count / 2 - 1] + settles[settles.count / 2]) / 2
        let on = scores.isEmpty ? 0 : scores.map(\.onTruth).reduce(0, +) / Double(scores.count)
        let worlds = Set(unscored.map(\.world))
        return Summary(legs: scores.count, withTruth: truths, settled: settles.count, medianSettle: median,
                       flips: scores.map(\.flips).reduce(0, +), onTruth: on, notScored: unscored.count,
                       notScoredWorld: worlds.count == 1 ? worlds.first : nil)
    }

    /// The summary line: how it settled over the scored legs; with no leg scored, why ("world: timetable-only
    /// (Transitous /v1/map/trips), matching not scored") instead of 0 %.
    func line(_ name: String) -> String {
        if legs == 0 && notScored > 0 {
            let w = notScoredWorld?.words ?? "no live data"
            return "\(name): world: \(w), matching not scored (\(notScored) legs n/a: no world data)"
        }
        var s = "\(name): settled on the one you were on in \(settled) of \(withTruth) legs · median \(fmt(medianSettle)) to settle"
            + " · \(flips) flips · on it \(pct(onTruth)) of the time"
        if notScored > 0 { s += " · \(notScored) legs n/a: no world data" }
        return s
    }
}

func fmt(_ x: Double?) -> String { x.map { String(format: "%.0f s", $0) } ?? "-" }
func pct(_ x: Double) -> String { String(format: "%.0f%%", x * 100) }
