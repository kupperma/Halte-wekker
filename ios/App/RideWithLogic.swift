import Foundation

// Planned trips (0.43): "Ride with", the friends who sent you a trip as a row at the top of Planned trips, and a trip
// as a link for friends who don't have the app. Plain values, tested without the planner or the UI. Foundation only.

/// The friend you plan by: kept so the trip says "With Sam", but only while it's still their train.
struct RideWithChoice: Codable, Equatable {
    var account: String
    var name: String
    /// Their shared ride: the live data's trip id, its line and when it leaves (the planner's ids can differ, so a
    /// train of the same line within two minutes counts too).
    var trip: String
    var line: String
    var dep: Date

    static let key = "rideWith"
    static let sameTrainSeconds: TimeInterval = 120

    /// The planner's train is this friend's.
    func matches(tripId: String, line: String, dep: Date) -> Bool {
        if !trip.isEmpty, tripId == trip { return true }
        return line.caseInsensitiveCompare(self.line) == .orderedSame && abs(dep.timeIntervalSince(self.dep)) <= Self.sameTrainSeconds
    }

    static func load(_ d: UserDefaults = .standard) -> RideWithChoice? {
        d.data(forKey: key).flatMap { try? JSONDecoder().decode(RideWithChoice.self, from: $0) }
    }

    static func save(_ c: RideWithChoice?, _ d: UserDefaults = .standard) {
        if let c, let data = try? JSONEncoder().encode(c) { d.set(data, forKey: key) } else { d.removeObject(forKey: key) }
    }
}

enum RideWithPick {
    /// A trip card a friend sent you, from the chats.
    struct Sent: Equatable {
        let from: String
        let at: Date
        let card: TripCard
    }

    /// For each friend (by account), the newest card they sent whose shared ride hasn't left yet (a minute's grace).
    static func latest(_ sent: [Sent], friends: Set<String>, now: Date) -> [String: TripCard] {
        var best: [String: Sent] = [:]
        for s in sent where friends.contains(s.from) {
            guard let r = TripTake.shared(s.card), r.dep >= now.addingTimeInterval(-60) else { continue }
            if let b = best[s.from], b.at >= s.at { continue }
            best[s.from] = s
        }
        return best.mapValues(\.card)
    }

    /// What Plan by train time needs from a card: to school (`out`) or home, the time (the train's arrival on the way
    /// to school, its departure on the way home) and whether that's tomorrow. Nil: no train in it, or it isn't today or
    /// tomorrow.
    static func plan(_ c: TripCard, home: GeoPoint?, school: GeoPoint?, now: Date, calendar: Calendar) -> (out: Bool, time: Date, tomorrow: Bool)? {
        guard let r = TripTake.shared(c), r.isTrain else { return nil }
        var out = true
        if let end = c.to.point ?? c.rides.last?.to.point {
            if let h = home, let s = school {
                out = Geo.metres(end, s) <= Geo.metres(end, h)
            } else if let h = home {
                out = Geo.metres(end, h) > TripTake.samePlaceMetres
            }
        }
        let time = out ? r.arr : r.dep
        let day = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: time)).day ?? 9
        guard day == 0 || day == 1 else { return nil }
        return (out, time, day == 1)
    }

    /// Under a friend's picture: "IC 08:14" (their train, else their longest ride). Nil: no card.
    static func caption(_ c: TripCard?) -> String? {
        guard let c, let r = TripTake.shared(c) else { return nil }
        return "\(r.line.isEmpty ? (r.isTrain ? "Train" : "Bus") : r.line) \(TripCardWords.hhmm(r.dep))"
    }
}

/// A trip as a link anyone can open: kupperma.github.io/Halte-wekker/trip.html, with the rides after the "#" (the
/// browser never sends that part to the server, so the trip stays between you and who you send it to).
enum TripLink {
    static let base = "https://kupperma.github.io/Halte-wekker/trip.html"

    /// The link's body: short keys, times as unix seconds.
    struct Body: Codable, Equatable {
        struct R: Codable, Equatable {
            /// "train" or "bus" (or "tram", "metro", "ferry").
            var m: String
            /// Line as shown ("IC", "305") and a train's number.
            var l: String
            var n: String? = nil
            /// From and to (stop or station names), headsign, platform, minutes of walking before.
            var f: String
            var t: String
            var h: String? = nil
            var p: String? = nil
            var w: Int? = nil
            /// Leaves and arrives.
            var d: Int
            var a: Int
        }
        var v = 1
        var r: [R]
        /// Where it ends, where it starts.
        var to: String
        var from: String? = nil
        /// Leave the door, get there, be there by.
        var start: Int? = nil
        var end: Int? = nil
        var by: Int? = nil
        /// The sender's line, and their name.
        var note: String? = nil
        var who: String? = nil
    }

    static func body(_ c: TripCard, who: String?) -> Body {
        func s(_ d: Date) -> Int { Int(d.timeIntervalSince1970.rounded()) }
        let rides = c.rides.map { x in
            Body.R(m: x.mode, l: x.line, n: x.num, f: x.from.name, t: x.to.name, h: x.head, p: x.plat,
                   w: (x.walk ?? 0) > 0 ? x.walk : nil, d: s(x.dep), a: s(x.arr))
        }
        let name = who?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Body(r: rides, to: c.to.name, from: c.from?.name, start: c.start.map(s), end: c.end.map(s), by: c.by.map(s),
                    note: c.note, who: (name?.isEmpty ?? true) ? nil : name)
    }

    static func url(_ c: TripCard, who: String?) -> URL? {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        guard !c.rides.isEmpty, let data = try? enc.encode(body(c, who: who)) else { return nil }
        return URL(string: base + "#" + encode(data))
    }

    /// Base64 for a URL: "-" and "_", no "=".
    static func encode(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// The other way, as trip.html reads it (here for the tests).
    static func decode(_ fragment: String) -> Body? {
        var s = fragment.hasPrefix("#") ? String(fragment.dropFirst()) : fragment
        s = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        guard let d = Data(base64Encoded: s) else { return nil }
        return try? JSONDecoder().decode(Body.self, from: d)
    }

    /// What goes with the link in a message.
    static func message(_ c: TripCard, now: Date) -> String {
        guard let r = TripTake.shared(c) else { return "My trip to \(c.to.name)" }
        let day = TripCardWords.day(r.dep, now: now)
        let suffix = day == "Today" ? "" : day == "Tomorrow" ? " tomorrow" : " on \(day)"
        return "I’m taking the \(r.isTrain ? r.line : "bus \(r.line)") at \(TripCardWords.hhmm(r.dep))\(suffix) to \(c.to.name). Here’s my trip:"
    }
}
