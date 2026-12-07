import Foundation

/// (0.54.11, Android 0.21.13 `MorningCheck.kt`) The morning trip check: once, 30 to 5 minutes before you leave for the
/// school alarm's trip ("Leave now"'s time), the whole trip's live state, and one plain notification only when something
/// is wrong: a cancelled ride ("IC 07:43 cancelled · take the 07:23 bus instead"), a train that ends before your stop
/// (`TrainNotice`), a change the delays made too tight (the change rules' own room: `ChangeGuide.need`,
/// `ChangeRoom.floor`; "305 +6: change in Eindhoven only 7 min"), a ride 5 min late or more, a shorter train. Nothing
/// when all is fine. Plain values; tested in `MorningCheckTests` against docs/morning-check-vectors.json (Android checks
/// the same file).
enum MorningCheck {
    /// It looks from this long before you leave…
    static let windowStart: TimeInterval = 30 * 60
    /// …until this long before ("Leave now" says the rest).
    static let windowEnd: TimeInterval = 5 * 60
    /// A ride this many minutes late is worth telling.
    static let lateMinutes = 5

    /// One ride of the trip as planned, with what the live data says now.
    struct Ride: Codable, Equatable, Sendable {
        var label: String           // "305", "IC"
        var train: Bool
        var from: String
        var to: String
        var plannedDep: TimeInterval
        var dep: TimeInterval?      // live departure (nil: not known)
        var plannedArr: TimeInterval
        /// Minutes the change onto this ride needs (the first ride: 0).
        var need: Double = 0
        var cancelled = false
        var endsAt: String? = nil   // a train that ends early: where
        var cut: String = "no"      // `TrainNotice.Cut`: "yes", "may", "no"
        var shorter = false
    }

    /// The first ride of another way, when one is cancelled or cut short.
    struct Instead: Equatable, Sendable {
        var label: String
        var train: Bool
        var dep: TimeInterval
    }

    enum Kind: String, Sendable { case cancelled, endsEarly, tight, late, shorter }

    struct Warning: Equatable, Sendable {
        let kind: Kind
        let title: String
        /// The other things wrong, each as its own title.
        let also: [String]
    }

    /// Look now? Not when done today; from `windowStart` to `windowEnd` before you leave.
    static func due(now: TimeInterval, leave: TimeInterval, done: Bool) -> Bool {
        !done && now >= leave - windowStart && now <= leave - windowEnd
    }

    /// "Eindhoven Centraal" → "Eindhoven", "Veghel, Busstation" → "Veghel".
    static func place(_ name: String) -> String {
        var s: String = String(name.split(separator: ",", maxSplits: 1).first ?? Substring(name)).trimmingCharacters(in: .whitespaces)
        for suffix in [" Centraal", " CS", " Centrum"] where s.hasSuffix(suffix) && s.count > suffix.count {
            s = String(s.dropLast(suffix.count))
        }
        return s
    }

    /// Minutes late (0: on time or not known).
    static func late(_ r: Ride) -> Int {
        guard let d = r.dep else { return 0 }
        return max(0, Int(((d - r.plannedDep) / 60).rounded()))
    }

    private struct Found {
        let rank: Int
        let order: Double
        let kind: Kind
        let title: String
    }

    /// What's wrong with the trip, the worst first; nil when all is fine.
    static func decide(_ rides: [Ride], instead: Instead?, hhmm: (TimeInterval) -> String) -> Warning? {
        var found: [Found] = []
        var lateTold = Set<Int>()               // a late ride already in a change's words
        let insteadWords: String = instead.map { "take the \(hhmm($0.dep)) \($0.train ? "train" : "bus") instead" } ?? "find another way in Haltewekker"
        for (i, r) in rides.enumerated() {
            let name: String = "\(r.label) \(hhmm(r.plannedDep))"
            if r.cancelled {
                found.append(Found(rank: 0, order: Double(i), kind: .cancelled, title: "\(name) cancelled · \(insteadWords)"))
                continue
            }
            if let st = r.endsAt, r.cut == "yes" {
                let rest: String = instead.map { _ in insteadWords } ?? "it won't get you to \(place(r.to))"
                found.append(Found(rank: 1, order: Double(i), kind: .endsEarly, title: "\(name) ends at \(st) · \(rest)"))
            } else if let st = r.endsAt, r.cut == "may" {
                found.append(Found(rank: 3, order: Double(i), kind: .endsEarly, title: "\(name) ends at \(st) · it may not get you to \(place(r.to))"))
            }
            if i > 0 {
                let a: Ride = rides[i - 1]
                if !a.cancelled, let t = tightTitle(a, r) {
                    found.append(Found(rank: 2, order: Double(i), kind: .tight, title: t))
                    lateTold.insert(i - 1)
                }
            }
            if r.shorter { found.append(Found(rank: 5, order: Double(i), kind: .shorter, title: "\(name) is a shorter train · it may be full")) }
        }
        for (i, r) in rides.enumerated() where !r.cancelled && !lateTold.contains(i) {
            let m: Int = late(r)
            if m >= lateMinutes {
                found.append(Found(rank: 4, order: -Double(m), kind: .late, title: "\(r.label) \(hhmm(r.plannedDep)) runs \(m) min late"))
            }
        }
        let sorted: [Found] = found.sorted { ($0.rank, $0.order) < ($1.rank, $1.order) }
        guard let top = sorted.first else { return nil }
        return Warning(kind: top.kind, title: top.title, also: sorted.dropFirst().map(\.title))
    }

    /// The change from `a` onto `b`, when the delays made it too tight (one tight in the plan already isn't news).
    static func tightTitle(_ a: Ride, _ b: Ride) -> String? {
        let lateA: Double = Double(late(a)) * 60
        let arrive: TimeInterval = a.plannedArr + lateA
        let leave: TimeInterval = b.dep ?? b.plannedDep
        let room: Double = (leave - arrive) / 60
        let planned: Double = (b.plannedDep - a.plannedArr) / 60
        guard planned >= b.need - 0.01, room < b.need - 0.01 else { return nil }
        let lead: String = late(a) > 0 ? "\(a.label) +\(late(a)): " : ""
        let at: String = place(b.from)
        if room < 1 { return lead.isEmpty ? "No time to change in \(at)" : "\(lead)no time to change in \(at)" }
        let m = Int(room.rounded(.down))
        return lead.isEmpty ? "Change in \(at) only \(m) min" : "\(lead)change in \(at) only \(m) min"
    }

    /// The notification's body: the rest that's wrong, or what it checked.
    static func body(_ w: Warning) -> String {
        w.also.isEmpty ? "Morning check of your trip to school." : "Also: " + w.also.joined(separator: ". ") + "."
    }
}
