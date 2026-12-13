import Foundation

/// (travel S5, SPEC 3.2, 3.8) The travel core's `Memo`, kept for a relaunch: the docked trip by its key and snapshot,
/// the reminded key, the itinerary's version and who planned each leg, the notices told and the guard lines logged; (S7)
/// the version you planned last, the fixed destination, the itinerary's legs and `meant` (absent in a Memo kept before).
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
            var from: String
            var to: String
            var rideKey: String
            var plannedBy: String

            init(_ l: TC.ItinLeg) {
                no = l.no
                from = l.from
                to = l.to
                rideKey = l.rideKey
                plannedBy = l.plannedBy
            }

            var leg: TC.ItinLeg { TC.ItinLeg(no: no, from: from, to: to, rideKey: rideKey, plannedBy: plannedBy) }
        }

        var tripKey: String?
        var snap: Snap?
        var planned: Bool
        var remind: String?
        var version: Int
        var plannedBy: [String]
        var told: [String]
        var once: [String]
        var userVersion: Int?
        var dest: String?
        var itinLegs: [ItinLeg]?
        var itinMeant: [ItinLeg]?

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
            userVersion = m.userVersion > 0 ? m.userVersion : nil
            dest = m.dest
            itinLegs = m.legs.isEmpty ? nil : m.legs.map(ItinLeg.init)
            itinMeant = m.meant.isEmpty ? nil : m.meant.map(ItinLeg.init)
        }

        var memo: TC.Memo {
            let s: TC.TripSnap? = snap.map { x in
                TC.TripSnap(key: x.key, rides: x.rides.map { TC.TripSnap.Ride(trip: $0.trip, line: $0.line, from: $0.from, dep: $0.dep,
                                                                             at: $0.at, kind: $0.kind, arr: $0.arr) },
                            start: x.start, end: x.end)
            }
            return TC.Memo(tripKey: tripKey, snap: s, planned: planned, remind: remind, version: version, plannedBy: plannedBy,
                           told: told, once: once, userVersion: userVersion ?? 0, dest: dest,
                           legs: (itinLegs ?? []).map(\.leg), meant: (itinMeant ?? []).map(\.leg))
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
