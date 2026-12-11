import Foundation

/// The "I'm actually on…" sheet (0.20.5): during a ride, the buses and trains that could be the one you're on right
/// now, so you can correct the app when it picked the wrong one. Plain values, so the gathering and the order are tested.
enum RidePick {
    static let near = 600.0             // m: one of the map pieces around you this close (by its own GPS, else by its times)
    static let limit = 40               // rows at most (the one it shows and the matcher's candidates are always there;
                                        //    0.45.1: was 8, which left the bus you were on out of a busy station's list)
    static let slack: TimeInterval = 30 // s before its first piece and after its last its times still put it at that end

    struct Row: Equatable, Sendable, Identifiable {
        let tripId: String
        let line: String
        let isTrain: Bool
        var mode = ""
        var headsign = ""               // where it's going, as the screens write a place ("" not known yet)
        let metres: Double?             // how far from you (nil: not known)
        let byGPS: Bool                 // …by its own GPS fix (else by its times)
        let moves: Bool                 // it passed the matcher's tests on your fixes: it moves with you
        let current: Bool               // the one the app thinks you're on
        let candidate: Bool             // the matcher has it in the running
        var fit: Fit = .none            // (0.45.1) how sure "moves with you" is (`fit`)
        var stop = ""                   // (0.45.1) a departure from a stop near you: that stop ("" a map piece)
        var stopTime: Date? = nil       // …and its time there
        var id: String { tripId }
    }

    /// The rows to list, best first (`rank`):
    /// - the one it shows (`current`) and the matcher's candidates, always;
    /// - of the others (the vehicles of the live map pieces around you), the ones that move with you, and the ones within
    ///   `near` (600 m) of you, by their own GPS fix when they have a fresh one, else by their times;
    /// - at most `limit`, the one it shows and the candidates kept first.
    /// How far: by its GPS when it was judged by it (along its road and across it, at your newest fix), else straight
    /// to its fix; without one by its times the same way (judged: along and across its road; not: straight to where its
    /// times put it now). `judged`: the matcher's judgements on your fixes (one that passed moves with you).
    static func gather(here: GeoPoint, now: Date, tracks: [VehicleTrack], judged: [Judgement], candidates: [String],
                       current: String?, modes: [String: String] = [:], near: Double = RidePick.near,
                       limit: Int = RidePick.limit) -> [Row] {
        let byId = Dictionary(judged.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let wanted = Set(candidates)
        var seen = Set<String>()
        var rows: [Row] = []
        for v in tracks where seen.insert(v.tripId).inserted {
            let j = byId[v.tripId]
            let e = j?.evidence
            var metres: Double?
            var gps = false
            if let e, e.gps {
                metres = apart(e); gps = true
            } else if let g = v.gps {
                metres = Geo.metres(here, g.fix.point); gps = true
            } else if let e {
                metres = apart(e)
            } else if let p = timesPoint(v, at: now) {
                metres = Geo.metres(here, p)
            }
            if let m = metres, !m.isFinite { metres = nil }
            var moves = false
            if case .success? = j?.result { moves = true }
            let isCurrent = v.tripId == current, isCandidate = wanted.contains(v.tripId)
            guard isCurrent || isCandidate || moves || (metres.map { $0 <= near } ?? false) else { continue }
            let age: TimeInterval? = e?.gpsAge ?? v.gps.map { now.timeIntervalSince($0.fix.at) }
            var row = Row(tripId: v.tripId, line: v.line, isTrain: v.isTrain, mode: modes[v.tripId] ?? "", metres: metres,
                          byGPS: gps, moves: moves, current: isCurrent, candidate: isCandidate)
            row.fit = fit(passed: moves, byGPS: gps, gpsAge: gps ? age : nil, metres: metres)
            rows.append(row)
        }
        let ranked = rank(rows)
        guard ranked.count > limit else { return ranked }
        let kept = ranked.filter { $0.current || $0.candidate }
        let rest = ranked.filter { !($0.current || $0.candidate) }.prefix(max(0, limit - kept.count))
        return rank(kept + rest)
    }

    /// Best first: the ones that move with you by their own fresh GPS (`Fit.withYou`), then the others that passed the
    /// matcher's tests, then the nearest (one whose distance isn't known last), then the one it shows, then by trip id.
    static func rank(_ rows: [Row]) -> [Row] {
        rows.sorted { a, b in
            let ka = order(a), kb = order(b)
            if ka != kb { return ka < kb }
            let ma = a.metres ?? .infinity, mb = b.metres ?? .infinity
            if ma != mb { return ma < mb }
            if a.current != b.current { return a.current }
            return a.tripId < b.tripId
        }
    }

    private static func order(_ r: Row) -> Int { r.fit == .withYou ? 0 : r.moves ? 1 : 2 }

    // MARK: (0.45.1) every line around you, and "moves with you" told apart
    //
    // From the field report of 1 December (Breda, station to Vlaszak): on bus 5, the ride took the 374 by its GPS fix
    // 79 s old, and the sheet listed 375, 374, 2, 371, 9, 170, 2 and 8: the 5 wasn't among them (8 rows at most, and
    // four on the same road out of the station all said "Moves with you"). Now the sheet lists every line leaving the
    // stops around you in the last 20 minutes too (`addStops`), keeps far more rows, finds a line by its number
    // (`matching`), and says "Moves with you" only of one whose own GPS, fresh, has it right with you (`fit`); one
    // that only passed the matcher's tests (by its times, or by an older fix) "goes your way".

    /// How sure "it moves with you" is: `withYou` it passed the matcher's tests by its own GPS fix at most
    /// `withYouAge` old, within `withYouMetres` of you; `yourWay` it passed them otherwise (by its times, or an older
    /// fix: several buses on one road out of a station pass alike); `none` it didn't.
    enum Fit: String, Equatable, Sendable { case withYou, yourWay, none }

    static let withYouMetres = 150.0
    static let withYouAge: TimeInterval = 45

    static func fit(passed: Bool, byGPS: Bool, gpsAge: TimeInterval?, metres: Double?) -> Fit {
        guard passed else { return .none }
        guard byGPS, let a = gpsAge, a.isFinite, a <= withYouAge, let m = metres, m.isFinite, m <= withYouMetres else { return .yourWay }
        return .withYou
    }

    /// What the sheet says under its name: "Moves with you", "Goes your way", nothing.
    static func fitWords(_ f: Fit) -> String? {
        switch f {
        case .withYou: return "Moves with you"
        case .yourWay: return "Goes your way"
        case .none: return nil
        }
    }

    /// m: the stops this close to you…
    static let stopsNear = 500.0
    /// s: …and their departures from this long ago…
    static let stopsBack: TimeInterval = 20 * 60
    /// s: …to this far ahead
    static let stopsAhead: TimeInterval = 3 * 60
    /// Departures of one line and direction kept at most (the newest that left; one that hasn't yet after them).
    static let perLine = 2
    /// Rows from which the sheet offers to find a line by its number.
    static let searchFrom = 6

    /// A departure from one of the stops around you (the stop's board).
    struct StopRide: Equatable, Sendable {
        let tripId: String
        let line: String
        let isTrain: Bool
        var mode = ""
        var headsign = ""
        let stop: String
        let time: Date
        let metres: Double              // the stop from you
        var cancelled = false
    }

    /// `rows` and, after them, every line leaving the stops within `near` of you from `stopsBack` ago to `stopsAhead`
    /// ahead that isn't among them: per line and direction the `perLine` newest (one that left before one that hasn't),
    /// each trip once (at its nearest stop), by line. Cancelled ones aren't.
    static func addStops(_ rows: [Row], _ deps: [StopRide], now: Date, near: Double = RidePick.stopsNear) -> [Row] {
        var seen = Set(rows.map(\.tripId))
        let window: [StopRide] = deps.filter { d in
            !d.cancelled && !d.tripId.isEmpty && d.metres.isFinite && d.metres <= near
                && d.time >= now.addingTimeInterval(-stopsBack) && d.time <= now.addingTimeInterval(stopsAhead)
        }
        // each trip at its nearest stop
        var best: [String: StopRide] = [:]
        for d in window {
            if let b = best[d.tripId], b.metres <= d.metres { continue }
            best[d.tripId] = d
        }
        var groups: [String: [StopRide]] = [:]
        for d in best.values where !seen.contains(d.tripId) {
            groups[key(d), default: []].append(d)
        }
        let order: [String] = groups.keys.sorted { a, b in
            let x = groups[a]![0], y = groups[b]![0]
            if x.line != y.line { return lineOrder(x.line, y.line) }
            if x.headsign != y.headsign { return x.headsign < y.headsign }
            return a < b
        }
        var added: [StopRide] = []
        for k in order {
            let g: [StopRide] = groups[k] ?? []
            let left = g.filter { $0.time <= now }.sorted { $0.time != $1.time ? $0.time > $1.time : $0.tripId < $1.tripId }
            let coming = g.filter { $0.time > now }.sorted { $0.time != $1.time ? $0.time < $1.time : $0.tripId < $1.tripId }
            added += Array((left + coming).prefix(perLine))
        }
        var out = rows
        for d in added where seen.insert(d.tripId).inserted {
            var r = Row(tripId: d.tripId, line: d.line, isTrain: d.isTrain, mode: d.mode, headsign: d.headsign, metres: nil,
                        byGPS: false, moves: false, current: false, candidate: false)
            r.stop = d.stop; r.stopTime = d.time
            out.append(r)
        }
        return out
    }

    private static func key(_ d: StopRide) -> String {
        "\(d.isTrain)|\(d.line.lowercased())|\(d.headsign.lowercased())"
    }

    /// Lines by number where both are numbers ("2" before "10"), else as text.
    static func lineOrder(_ a: String, _ b: String) -> Bool {
        if let x = Int(a), let y = Int(b), x != y { return x < y }
        return a.lowercased() < b.lowercased()
    }

    /// The rows that match what you typed: a line by its number ("5" is the 5, not the 50; "bus 5" and "lijn 5" too),
    /// else (3 letters or more) where it goes or the stop it leaves from. Nothing typed: all of them.
    static func matching(_ rows: [Row], _ query: String) -> [Row] {
        var q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for p in ["bus ", "lijn ", "line ", "train "] where q.hasPrefix(p) { q = String(q.dropFirst(p.count)).trimmingCharacters(in: .whitespaces) }
        guard !q.isEmpty else { return rows }
        return rows.filter { r in
            let line = r.line.lowercased()
            if line == q { return true }
            if q.count >= 3 { return r.headsign.lowercased().contains(q) || r.stop.lowercased().contains(q) || line.hasPrefix(q) }
            return false
        }
    }

    /// "Left Vlaszak at 15:31 · by its times", "Leaves Vlaszak at 15:39 · by its times" (`time` as the screens write it).
    static func stopDetail(stop: String, time: String, left: Bool) -> String {
        "\(left ? "Left" : "Leaves") \(stop) at \(time) · by its times"
    }

    /// How far apart you and it are by the evidence: along its road and across it.
    private static func apart(_ e: Evidence) -> Double {
        (e.offset * e.offset + e.crossTrack * e.crossTrack).squareRoot()
    }

    /// Where its times put it at `t`: inside a piece by time along its road; waiting at a stop between two pieces at
    /// the earlier one's end; up to `slack` before its first or after its last at that end. Nil otherwise.
    static func timesPoint(_ v: VehicleTrack, at t: Date) -> GeoPoint? {
        let ps = v.pieces.filter { !$0.path.isEmpty }.sorted { $0.departure < $1.departure }
        guard let first = ps.first, let last = ps.last else { return nil }
        if let p = ps.last(where: { $0.departure <= t && t <= $0.arrival }) {
            let d = p.arrival.timeIntervalSince(p.departure)
            let f = d > 0 ? min(1, max(0, t.timeIntervalSince(p.departure) / d)) : 1
            return point(on: p.path, at: f)
        }
        if t < first.departure { return t >= first.departure.addingTimeInterval(-slack) ? first.path.first : nil }
        if t > last.arrival { return t <= last.arrival.addingTimeInterval(slack) ? last.path.last : nil }
        return ps.last(where: { $0.arrival <= t })?.path.last
    }

    /// The point `fraction` (0…1) of the way along a path.
    static func point(on path: [GeoPoint], at fraction: Double) -> GeoPoint? {
        guard let start = path.first else { return nil }
        let total = Geo.length(path)
        guard path.count > 1, total > 0, fraction.isFinite else { return start }
        var want = min(1, max(0, fraction)) * total
        for i in 1..<path.count {
            let l = Geo.metres(path[i - 1], path[i])
            if want <= l || i == path.count - 1 {
                let u = l > 0 ? min(1, want / l) : 0
                let a = path[i - 1], b = path[i]
                return GeoPoint(lat: a.lat + (b.lat - a.lat) * u, lon: a.lon + (b.lon - a.lon) * u)
            }
            want -= l
        }
        return path.last
    }

    // MARK: what the sheet says

    /// "Bus 306", "Intercity", "Sprinter", "IC 2": as the ride screens name it.
    static func what(line: String, isTrain: Bool) -> String {
        if isTrain { return line == "IC" ? "Intercity" : line == "SPR" ? "Sprinter" : line.isEmpty ? "Train" : line }
        return "Bus \(line.isEmpty ? "?" : line)"
    }

    /// "Bus 306 to Uden" (without a known headsign: "Bus 306").
    static func title(line: String, isTrain: Bool, headsign: String) -> String {
        let w = what(line: line, isTrain: isTrain)
        let h = headsign.trimmingCharacters(in: .whitespaces)
        return h.isEmpty ? w : "\(w) to \(h)"
    }

    /// "120 m from you · GPS", "1.4 km from you · by its times"; not known: "GPS" or "by its times" alone.
    static func detail(metres: Double?, byGPS: Bool) -> String {
        let how = byGPS ? "GPS" : "by its times"
        guard let m = metres, m.isFinite, m >= 0 else { return how }
        let far = m < 1000 ? "\(Int((m / 10).rounded()) * 10) m" : String(format: "%.1f km", m / 1000)
        return "\(far) from you · \(how)"
    }

    /// The question after a pick by hand, off its road a while: "Still on bus 306?", "Still on the Intercity?".
    static func stillOn(line: String, isTrain: Bool) -> String {
        isTrain ? "Still on the \(what(line: line, isTrain: true))?" : "Still on bus \(line.isEmpty ? "?" : line)?"
    }

    /// (travel S1c review) What the off-plan card says under its warning: the way on with "Do this"; "Finding the best
    /// way…" only while that look runs (`looking`); "none found yet" once a look found none (`none`); else nothing more
    /// (no look runs: never a spinner that doesn't end).
    enum OffPlanLine: Equatable, Sendable { case offer, looking, none, quiet }

    static func offPlanLine(offer: Bool, looking: Bool, none: Bool) -> OffPlanLine {
        if offer { return .offer }
        if looking { return .looking }
        return none ? .none : .quiet
    }

    /// "bus 3 at 08:12", "bus 3 at 08:12 and the Intercity at 08:40", "a, b and c".
    static func joined(_ parts: [String]) -> String {
        guard let last = parts.last else { return "" }
        return parts.count == 1 ? last : parts.dropLast().joined(separator: ", ") + " and " + last
    }

    /// What it says before switching to one that doesn't go to this leg's stop (`to`): where you'd get off by the plan
    /// again from it, and what then (`then`, `end`: "BUas at 08:31"); without a plan, that it still wakes you for `to`
    /// by your location.
    static func doesntGo(_ what: String, to: String, getOff: String?, then: [String], end: String?) -> String {
        guard let getOff, !getOff.isEmpty else {
            return "\(what) doesn’t go to \(to), and no way on from it was found just now. Pick it anyway and it still wakes you for \(to) by your location."
        }
        let rest = then.isEmpty ? "" : ", then \(joined(then))"
        let there = end.map { ". \($0)" } ?? ""
        return "\(what) doesn’t go to \(to): you’d get off at \(getOff)\(rest)\(there)."
    }
}

/// After you said by hand which one you're on during a ride (the "I'm actually on…" sheet, 0.20.5): the matcher keeps
/// looking, and its "same bus" looks still go in the field log, but it never switches away by itself for the rest of
/// that leg. Once your GPS has been clearly off that one's road (today's road check, `VehicleMatch.offRoad`: 300 m from
/// a bus's road, 700 m from a train's) for 3 minutes, it asks you once whether you're still on it. Nothing else changes:
/// the alarm, the arrival by GPS, the change and its rules go on as before.
struct HandLock: Equatable, Sendable {
    let tripId: String?             // the one you picked; nil: "none of these: just use my location"
    let leg: Int                    // the leg you picked it on: it holds for that leg only
    var offSince: Date? = nil       // off its road, look by look, since then
    var asked = false               // the question was asked (once a pick)

    static let askAfter: TimeInterval = 180

    /// The matcher may change the ride's vehicle by itself (switch, choose between some, plan again from another):
    /// without a lock, or with a lock from another leg.
    static func autoSwitch(_ lock: HandLock?, leg: Int) -> Bool {
        guard let lock else { return true }
        return lock.leg != leg
    }

    enum Look: Equatable, Sendable { case keep, ask }

    /// One look at the one you picked: `metres` your last fix from its road (nil, or not a number: its road not known,
    /// which says nothing). Never a switch: keep it, or, once it has been off its road `askAfter` (3 minutes), ask.
    /// Back on its road, the time off it starts again. "None of these" has no road to be off: it never asks.
    mutating func look(metres: Double?, isTrain: Bool, now: Date) -> Look {
        guard tripId != nil, let m = metres, m.isFinite else { return .keep }
        guard VehicleMatch.offRoad(m, isTrain: isTrain) else { offSince = nil; return .keep }
        let since = offSince ?? now
        offSince = since
        guard !asked, now.timeIntervalSince(since) >= Self.askAfter else { return .keep }
        asked = true
        return .ask
    }

    /// How long it has been off its road at `now` (0 while on it).
    func offFor(now: Date) -> TimeInterval { offSince.map { max(0, now.timeIntervalSince($0)) } ?? 0 }

    /// "Yes, I'm still on it": not asked again for this pick; the time off its road starts again.
    mutating func confirmed() { offSince = nil; asked = true }
}
