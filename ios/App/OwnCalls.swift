import Foundation

/// (0.54.28) The bus or train you're on, by its own calls. Field, 9 December 2026, 17:25, going home from Breda: on the
/// Intercity to Zwolle (Tilburg, 's-Hertogenbosch, Oss, …) the ride said "Get off at Eindhoven", the plan's 18:09 and,
/// under its own stops, Eindhoven as "your stop": the departures list had it as the first train of a way via Eindhoven
/// (a change at Tilburg), and that won over where it goes itself. Now its own calls decide:
/// - your own route follows the station it really calls at (`hub`);
/// - it doesn't call at the leg's stop at all: it says so ("This train doesn't stop at Eindhoven", `doesntStop`,
///   `words`), the screen goes by its own calls (its next one, its last stop) and the way on is planned from its calls
///   still to come (`picks`, `BetterStop`'s limits), offered as "Get off at 's-Hertogenbosch 17:50 · bus 306 17:58 ·
///   home 18:33" (`offerText`);
/// - it does call there but isn't the ride the leg was planned with: the way on from that stop is looked at too, as
///   from its later stops (`picks`);
/// - a leg before the one you're on whose ride hasn't left yet isn't "done" (`legDone`, field 17:40: "141 17:53 done");
/// - a trip ends where it was going: a rebuilt one that stops short of it gets the way on from its last stop
///   (`reaches`, field 17:40: the trip ended at 's-Hertogenbosch, no 306 to Veghel).
/// Plain values, tested against docs/own-calls-vectors.json (Android's `OwnCalls` is the same).
enum OwnCalls {
    /// m: a trip's last stop this near where it was going gets you there (the rest is a walk).
    static let reachNear = 2000.0
    /// s: a leg whose ride leaves later than this from now isn't done, whatever the index says.
    static let doneGrace: TimeInterval = 60

    /// Its call at a stop, at any time: within `TrainRules.stayNear` of it, or `stayNameNear` with the same station name
    /// ("Eindhoven" / "Eindhoven Centraal"). -1: it doesn't call there.
    static func at(_ p: GeoPoint, name: String, in calls: [TrainRules.StayCall], from: Int = 0) -> Int {
        let key: String = TrainRules.stationKey(name)
        guard from < calls.count else { return -1 }
        for i in max(0, from)..<calls.count {
            let m: Double = Geo.metres(calls[i].p, p)
            if m <= TrainRules.stayNear { return i }
            if !key.isEmpty, m <= TrainRules.stayNameNear, TrainRules.stationKey(calls[i].name) == key { return i }
        }
        return -1
    }

    /// It doesn't stop there: its own calls are known (two at least) and none of them is that stop.
    static func doesntStop(_ p: GeoPoint, name: String, in calls: [TrainRules.StayCall]) -> Bool {
        calls.count >= 2 && at(p, name: name, in: calls) < 0
    }

    /// "This train doesn't stop at Eindhoven", "This bus doesn't stop at Uden, Centrum".
    static func words(isTrain: Bool, stop: String) -> String {
        "This \(isTrain ? "train" : "bus") doesn’t stop at \(stop)"
    }

    /// The ride's notification and lock screen line: "Intercity to Zwolle · doesn't stop at Eindhoven".
    static func lockHeadline(vehicle: String, headsign: String, stop: String) -> String {
        let sign: String = headsign.trimmingCharacters(in: .whitespaces)
        let going: String = sign.isEmpty ? vehicle : "\(vehicle) to \(sign)"
        return "\(going) · doesn’t stop at \(stop)"
    }

    /// The leg card's footer instead of the change there: "No change at Eindhoven: this train doesn't stop there".
    static func footer(isTrain: Bool, stop: String) -> String {
        "No change at \(stop): this \(isTrain ? "train" : "bus") doesn’t stop there"
    }

    /// The first of its calls still to come (arrival after `now`). -1: none (it's at its last stop).
    static func next(_ calls: [TrainRules.StayCall], now: Date) -> Int {
        calls.firstIndex { ($0.arrival ?? .distantPast) > now } ?? -1
    }

    /// The calls to plan the way on from, one planner question each (`BetterStop.maxCandidates` at most, within
    /// `BetterStop.horizon`). `stop`: its call at the leg's stop (-1: it doesn't call there). `offPlan`: it isn't the ride
    /// the leg was planned with. Calling there: the leg's stop itself first when off the plan, then its later calls
    /// nearest `dest` (`BetterStop.candidates`). Not calling there: its calls still to come, nearest `dest` first.
    static func picks(calls: [TrainRules.StayCall], stop: Int, offPlan: Bool, dest: GeoPoint, now: Date) -> [Int] {
        if stop >= 0 {
            let own: [Int] = offPlan && (calls[stop].arrival ?? .distantPast) > now ? [stop] : []
            let later: [Int] = BetterStop.candidates(calls: calls, after: stop, dest: dest, now: now)
            return Array((own + later).prefix(BetterStop.maxCandidates))
        }
        let until: Date = now.addingTimeInterval(BetterStop.horizon)
        let ahead: [Int] = calls.indices.filter { i in
            guard let a = calls[i].arrival else { return false }
            return a > now && a <= until
        }
        let near: [Int] = ahead.sorted { a, b in
            let da: Double = Geo.metres(calls[a].p, dest)
            let db: Double = Geo.metres(calls[b].p, dest)
            return da != db ? da < db : a < b
        }
        return Array(near.prefix(BetterStop.maxCandidates))
    }

    /// "Get off at 's-Hertogenbosch 17:50 · bus 306 17:58 · home 18:33". `then`: the first ride from there with its
    /// time ("bus 306 17:58"), nil when it's a walk.
    static func offerText(stop: String, at: String, then: String?, dest: String, destAt: String) -> String {
        [ "Get off at \(stop) \(at)", then, "\(dest) \(destAt)" ].compactMap { $0 }.joined(separator: " · ")
    }

    /// The first ride's words: "bus 306 17:58", "Intercity 18:04", "Sprinter 18:10".
    static func rideWords(line: String, isTrain: Bool, at: String) -> String {
        guard isTrain else { return "bus \(line) \(at)" }
        let name: String = line == "IC" ? "Intercity" : line == "SPR" ? "Sprinter" : line
        return "\(name) \(at)"
    }

    /// The field log: "own calls · IC·0517 doesn't stop at Eindhoven · next Tilburg 17:32 · last Zwolle".
    static func log(vehicle: String, stop: String, next: String?, last: String?) -> String {
        let n: String = next.map { " · next \($0)" } ?? ""
        let l: String = last.map { " · last \($0)" } ?? ""
        return "own calls · \(vehicle) doesn’t stop at \(stop)\(n)\(l)"
    }

    /// Your own two routes (the corridor): the hub station its own calls go to, by a word of its name
    /// ("hertogenbosch", "eindhoven"). The route's own when it calls there, else the one the departures list or the
    /// matcher had when it calls there, else the first of `hubs` it calls at. Nil: its calls go to none of them (it
    /// doesn't stop at yours either: said so by `doesntStop`). With its calls not known (fewer than two): the listed one,
    /// else the route's own, as before.
    static func hub(current: String, listed: String?, hubs: [String], calls: [String]) -> String? {
        guard calls.count >= 2 else { return listed ?? current }
        let names: [String] = calls.map { $0.lowercased() }
        func goes(_ k: String) -> Bool { names.contains { $0.contains(k) } }
        if goes(current) { return current }
        if let l = listed, goes(l) { return l }
        return hubs.first(where: goes)
    }

    /// A leg before the one you're on is done only once its ride has left (or it has no time): one you skipped by hand,
    /// or a trip started further on, whose ride still leaves later, isn't.
    static func legDone(index k: Int, current: Int, departure: Double?, now: Double?) -> Bool {
        guard k < current else { return false }
        guard let d = departure, let now else { return true }
        return d <= now + doneGrace
    }

    /// The trip's last stop gets you where it was going (within `reachNear`); unknown places count as reached.
    static func reaches(last: GeoPoint?, dest: GeoPoint?) -> Bool {
        guard let last, let dest else { return true }
        return Geo.metres(last, dest) <= reachNear
    }
}
