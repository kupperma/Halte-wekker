import Foundation

/// (travel S5, SPEC 3.2, 3.8) The travel core's `Memo`, kept for a relaunch: the docked trip by its key and snapshot,
/// the reminded key, the itinerary's version and who planned each leg, the notices told and the guard lines logged; (S7)
/// the itinerary's legs, your latest version's legs and its version, the destination and the engine's offer (absent in a
/// Memo kept before).
/// Only `TravelHost` writes it (from the core's `.memo` effect) and reads it at launch for the `restore` event. Plain
/// Foundation (UserDefaults by injection, so the round trip is tested).
enum TravelMemoStore {
    static let key = "travel.memo.v1"

    /// The Memo as it is stored (JSON).
    struct Stored: Codable, Equatable {
        struct Ride: Codable, Equatable {
            var trip: String
            var line: String
            var from: String
            var dep: Int
            var at: Int
            var kind: String?
            var arr: Int?
        }

        struct Snap: Codable, Equatable {
            var key: String
            var rides: [Ride]
            var start: Int
            var end: Int?
        }

        /// (S7) One leg of the itinerary.
        struct ItinLeg: Codable, Equatable {
            var no: Int
            var ride: String
            var line: String
            var to: String
            var by: String

            init(_ l: TC.ItinLeg) {
                no = l.no
                ride = l.ride
                line = l.line
                to = l.to
                by = l.by
            }

            var leg: TC.ItinLeg { TC.ItinLeg(no: no, ride: ride, line: line, to: to, by: by) }
        }

        /// (S7) The engine's offer.
        struct Offer: Codable, Equatable {
            var kind: String
            var version: Int
            var to: String
        }

        var tripKey: String?
        var snap: Snap?
        var planned: Bool
        var remind: String?
        var version: Int
        var plannedBy: [String]
        var told: [String]
        var once: [String]
        var itinLegs: [ItinLeg]?
        var itinUserLegs: [ItinLeg]?
        var userVersion: Int?
        var dest: String?
        var offer: Offer?

        init(_ m: TC.Memo) {
            tripKey = m.tripKey
            snap = m.snap.map { s in
                Snap(key: s.key, rides: s.rides.map { Ride(trip: $0.trip, line: $0.line, from: $0.from, dep: $0.dep, at: $0.at,
                                                          kind: $0.kind, arr: $0.arr) },
                     start: s.start, end: s.end)
            }
            planned = m.planned
            remind = m.remind
            version = m.version
            plannedBy = m.plannedBy
            told = m.told
            once = m.once
            if !m.legs.isEmpty {
                itinLegs = m.legs.map(ItinLeg.init)
                itinUserLegs = m.userLegs.map(ItinLeg.init)
                userVersion = m.userVersion
                dest = m.dest
                offer = m.offer.map { Offer(kind: $0.kind, version: $0.version, to: $0.to) }
            }
        }

        var memo: TC.Memo {
            let s: TC.TripSnap? = snap.map { x in
                TC.TripSnap(key: x.key, rides: x.rides.map { TC.TripSnap.Ride(trip: $0.trip, line: $0.line, from: $0.from, dep: $0.dep,
                                                                             at: $0.at, kind: $0.kind, arr: $0.arr) },
                            start: x.start, end: x.end)
            }
            return TC.Memo(tripKey: tripKey, snap: s, planned: planned, remind: remind, version: version, plannedBy: plannedBy,
                           told: told, once: once, legs: (itinLegs ?? []).map(\.leg),
                           userLegs: (itinUserLegs ?? []).map(\.leg), userVersion: userVersion ?? 0, dest: dest,
                           offer: offer.map { TC.ItinOffer(kind: $0.kind, version: $0.version, to: $0.to) })
        }
    }

    static func save(_ m: TC.Memo, to d: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(Stored(m)) else { return }
        d.set(data, forKey: key)
    }

    /// The Memo kept; nil: none (a first launch on this version) or unreadable.
    static func load(from d: UserDefaults = .standard) -> TC.Memo? {
        guard let data = d.data(forKey: key), let s = try? JSONDecoder().decode(Stored.self, from: data) else { return nil }
        return s.memo
    }
}
