import Foundation

// 0.42.18: "buses are often full". Trains have a crowd forecast (NS, iRail for Belgium); buses have none, so the app
// learns it from you: after a bus ride a quiet "Was it full? Full / Busy / Fine", kept on this phone per line, stop,
// weekday and time of day (around the same time, as `NearbySlot`). A ride is "Often full" once at least two recent
// answers around that time say so; then a ride that isn't full and still gets you there in time is offered: "Less
// busy: 07:41". Plain rules (Foundation only), tested in `BusyBusTests` against docs/leave-busy-vectors.json (Android:
// `travel/BusyBus.kt`, `BusyBusTest`).

enum BusyBus {
    enum Level: Int, Codable, Equatable, Sendable, CaseIterable {
        case fine = 0, busy = 1, full = 2

        var word: String {
            switch self {
            case .fine: return "Fine"
            case .busy: return "Busy"
            case .full: return "Full"
            }
        }
    }

    /// One answer: how full the bus was, on that line from that stop, that weekday (1 Monday … 7 Sunday), at that
    /// minute of the day (its timetable time).
    struct Report: Codable, Equatable, Sendable {
        let line: String
        let stop: String            // `stopKey`
        let weekday: Int
        let minute: Int
        let level: Level
        let at: Date
    }

    /// Answers this far either side of a time count for it.
    static let slot = 30
    /// Answers needed around a time before it says anything.
    static let needed = 2
    /// An answer counts half after this many days…
    static let halfLife: Double = 28
    /// …and not at all after this many.
    static let maxAge: Double = 120
    /// Together they must weigh this much (two fresh answers weigh 2; two of ten weeks ago about 0.35).
    static let minWeight: Double = 0.6
    /// Answers kept.
    static let keep = 400

    /// A stop's name as a key: lower case, letters and digits only ("Veghel, Busstation" → "veghelbusstation").
    static func stopKey(_ name: String) -> String {
        String(name.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    static func weekend(_ weekday: Int) -> Bool { weekday >= 6 }

    /// Monday 1 … Sunday 7.
    static func weekday(_ d: Date, calendar: Calendar) -> Int {
        let w: Int = calendar.component(.weekday, from: d)        // Sunday 1 … Saturday 7
        return w == 1 ? 7 : w - 1
    }

    /// How much an answer counts now: half every `halfLife` days, nothing after `maxAge`.
    static func weight(_ r: Report, now: Date) -> Double {
        let age: Double = max(0, now.timeIntervalSince(r.at) / 86400)
        guard age <= maxAge else { return 0 }
        return pow(0.5, age / halfLife)
    }

    /// How full that ride usually is: nil until there are `needed` answers around that time that weigh `minWeight`.
    /// The same weekday first; else the other weekdays (or the weekend) too, at half weight.
    static func predict(_ reports: [Report], line: String, stop: String, weekday: Int, minute: Int, now: Date) -> Level? {
        let near: [Report] = reports.filter {
            $0.line == line && $0.stop == stop && NearbySlot.apart($0.minute, minute) <= slot && weight($0, now: now) > 0
        }
        let same: [Report] = near.filter { $0.weekday == weekday }
        var pairs: [(Report, Double)] = same.map { ($0, weight($0, now: now)) }
        if same.count < needed {
            let kind: [Report] = near.filter { $0.weekday != weekday && weekend($0.weekday) == weekend(weekday) }
            pairs += kind.map { ($0, weight($0, now: now) * 0.5) }
        }
        guard pairs.count >= needed else { return nil }
        var total: Double = 0
        var sum: Double = 0
        for (r, w) in pairs {
            total += w
            sum += w * Double(r.level.rawValue)
        }
        guard total >= minWeight else { return nil }
        let score: Double = sum / total
        if score >= 1.4 { return .full }
        if score >= 0.7 { return .busy }
        return .fine
    }

    /// A train's crowd forecast (NS, iRail: 1 quiet, 2 busy, 3 very busy; 0 not known) as a level.
    static func fromCrowd(_ c: Int) -> Level? {
        switch c {
        case 3: return .full
        case 2: return .busy
        case 1: return .fine
        default: return nil
        }
    }

    /// An answer kept: old ones (past `maxAge`) go, a second answer for the same ride replaces the first, at most `keep`.
    static func add(_ list: [Report], _ r: Report, now: Date) -> [Report] {
        var out: [Report] = list.filter { now.timeIntervalSince($0.at) / 86400 <= maxAge }
        out.removeAll { $0.line == r.line && $0.stop == r.stop && abs($0.at.timeIntervalSince(r.at)) < 6 * 3600 }
        out.append(r)
        if out.count > keep { out.removeFirst(out.count - keep) }
        return out
    }

    // MARK: a less busy one

    /// A ride to weigh against a full one.
    struct Choice: Equatable, Sendable {
        let id: String
        let departure: Date
        let arrival: Date
        let level: Level?
    }

    /// In time: by the be-there time when there is one, else within 10 minutes of the full one's arrival.
    static func deadline(beThere: Date?, fullArrival: Date) -> Date {
        beThere ?? fullArrival.addingTimeInterval(10 * 60)
    }

    /// The ride to offer instead of a full one: still to leave, not full, there by `deadline` (a minute's slack); the
    /// closest in time to the full one, one known not to be full before one not known.
    static func lessBusy(_ full: Choice, among: [Choice], deadline: Date, now: Date) -> Choice? {
        let ok: [Choice] = among.filter {
            $0.id != full.id && $0.level != .full && $0.departure >= now && $0.arrival <= deadline.addingTimeInterval(60)
        }
        return ok.min { a, b in
            let ka: Int = a.level == nil ? 1 : 0
            let kb: Int = b.level == nil ? 1 : 0
            if ka != kb { return ka < kb }
            let da: Double = abs(a.departure.timeIntervalSince(full.departure))
            let db: Double = abs(b.departure.timeIntervalSince(full.departure))
            if da != db { return da < db }
            return a.departure < b.departure
        }
    }

    // MARK: the words

    static let tag = "Often full"

    /// "Less busy: 07:41".
    static func lessBusyWords(_ time: String) -> String { "Less busy: \(time)" }

    /// The question after a bus ride.
    static func ask(line: String) -> (title: String, body: String) {
        ("Was the \(line) full?", "One tap: it learns which buses are often full and warns you next time.")
    }
}

/// (0.43.5) When "Was the 305 full?" is asked, and what a tap on it does. From 1 December: it came while still on the
/// trip (the wake-up stopped before the stop ends the leg), and tapping its body opened nothing. Now it's asked once the
/// leg has really ended (at the stop by GPS, "I'm off", on the next leg's ride, the trip over), never while the alarm
/// rings or is due within `wakeWindow`; its buttons answer without opening the app, and a tap on it shows the question
/// over whatever is open (the ride too). Plain values (docs/busy-ask-vectors.json; Android `BusyAsk`).
enum BusyAsk {
    enum Timing: String, Equatable, Sendable { case now, later }
    enum Route: Equatable, Sendable { case answer(BusyBus.Level), sheet, none }

    static let wakeWindow: Double = 5 * 60
    /// The ways a leg ends for real (you're off the bus, or on the next one).
    static let ended: Set<String> = ["by GPS", "by GPS, quietly", "by hand", "on the next leg's ride", "trip ended"]

    static func timing(why: String, ringing: Bool, secondsToWake: Double?) -> Timing {
        guard ended.contains(why), !ringing else { return .later }
        if let s = secondsToWake, s >= 0, s < wakeWindow { return .later }
        return .now
    }

    /// A response to the question's notification: a button answers; the body (default action) shows the question.
    static func route(action: String, isBusyAsk: Bool, defaultAction: String, full: String, busy: String, fine: String) -> Route {
        guard isBusyAsk else { return .none }
        switch action {
        case full: return .answer(.full)
        case busy: return .answer(.busy)
        case fine: return .answer(.fine)
        case defaultAction: return .sheet
        default: return .none
        }
    }
}
