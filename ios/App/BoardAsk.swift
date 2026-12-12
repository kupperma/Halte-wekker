import Foundation

/// "I'm on this bus", made one tap (field, 2 December, 's-Hertogenbosch CS, the 306 to Veghel docked): the dock asks
/// "On the 306 now?" with one "Yes, I'm on it" once its bus is near you, or once you move and nothing else around you
/// could be it; when it can't tell (you move and other buses or trains are around you), a short list of the nearest
/// ones, each one tap. The same list opens from "I'm on another bus". Plain values, tested against
/// docs/board-ask-vectors.json (Android checks the same). Times in seconds, distances in metres. Only what the dock and
/// the map's card show; the looks that find you on board (BoardStart, MovingWith, VehicleMatch, PickRules) are theirs.
enum BoardAsk {
    /// Its bus this near you (by its position on the map) is near.
    static let ownNearBus = 200.0
    /// …its train (a train's marker lags more, and a platform is long).
    static let ownNearTrain = 400.0
    /// The list: buses and trains this near you.
    static let around = 600.0
    /// Moving with nothing else around: it asks about its bus only this near its first stop (not on the train there).
    static let stopNear = 1500.0
    /// (travel S2b, SPEC 4.6 rule 7) The start gate's "near the stop" for a candidate that does not move with you by its
    /// own GPS: you this close to the ride's first stop (`GatePick.nearStop`; Android `StartLook.NEAR_STOP`). Only that
    /// candidate is the vehicle "boarding" names; `stopNear` stays the dock's asking radius.
    static let gateNearStop = 300.0
    /// At its stop, it asks from this long before it leaves…
    static let dueBefore = 3.0 * 60
    /// …to this long after.
    static let dueAfter = 5.0 * 60
    /// Rows in the list at most (Hick's law: 2 or 3 to choose from).
    static let maxRows = 3
    /// The map's card offers "I'm on this one" for a bus or train this near you.
    static let cardNear = 1500.0

    /// A bus or train on the map around you.
    struct Vehicle: Equatable, Sendable {
        let tripId: String
        let line: String
        let isTrain: Bool
        var headsign = ""
        var metres: Double? = nil       // from you (nil: not known)
    }

    /// A row of the list: the bus or train, and whether it's the one of your trip.
    struct Row: Equatable, Sendable {
        let vehicle: Vehicle
        let yours: Bool
        var id: String { vehicle.tripId }
    }

    struct Input: Equatable, Sendable {
        var riding = false              // a ride runs: the ride screen asks
        var docked = false              // a trip in the dock, watched now (not one planned for later)
        var standing = false            // "Looks like you're on the 305 · Yes / No" is up: that asks
        var own: Vehicle                // its first ride: the trip id, line, kind and where it goes
        var departure: Double
        var now: Double
        var stopMetres: Double? = nil   // you from its first stop (nil: not known)
        var atStop = false              // at its first stop (`TripDock.atStop`)
        var seen = false                // the watching sees you at a bus's speed, or checks one
        var moving = false              // your phone moves like a bus or train
        var vehicles: [Vehicle] = []    // the buses and trains on the map around you
        var sameKind = false            // the list only of its own kind (bus, train): Android, that rides it on the trip
        /// (travel S3a, the S2b review's dock-11 parity with Android) the start gate's boarding vehicle itself (rule 7,
        /// `GoStore.seen`) when `seen`: another trip than `own` asks which one (its row first), never "On the <planned
        /// line> now?" while the status names the other one. nil: not given (the chosen page), as before.
        var boarding: Vehicle? = nil
    }

    enum Prompt: String, Equatable, Sendable { case nothing = "none", confirm, pick }

    /// (travel S2b, SPEC 4.6 rule 8, dock-12) A row's or a card's bus or train near you: within `ownNearBus` (a train:
    /// `ownNearTrain`) by its position on the map; not known: not near. A start by hand on one that is not near you, more
    /// than a km from its first stop, asks "Start anyway?" first (`TC.Start.byHand`).
    static func near(metres: Double?, isTrain: Bool) -> Bool {
        guard let m = metres, m.isFinite, m >= 0 else { return false }
        return m <= (isTrain ? ownNearTrain : ownNearBus)
    }

    static func ownNear(_ i: Input) -> Bool {
        guard let v = i.vehicles.first(where: { $0.tripId == i.own.tripId }), let m = v.metres, m.isFinite, m >= 0 else { return false }
        return m <= (i.own.isTrain ? ownNearTrain : ownNearBus)
    }

    /// What the dock shows: nothing new (its "I'm on it"), the question, or the list.
    static func prompt(_ i: Input) -> Prompt {
        guard !i.riding, i.docked, !i.standing, !i.own.tripId.isEmpty else { return .nothing }
        let near: Bool = ownNear(i)
        if i.seen || i.moving {
            // (travel S3a, dock-11) the gate sees you board another vehicle than the docked trip's: which one, not "Yes, I'm on it"
            if otherBoarding(i) { return .pick }
            if near { return .confirm }
            if rows(i).contains(where: { !$0.yours }) { return .pick }
            let far: Bool = i.stopMetres.map { $0.isFinite && $0 > stopNear } ?? false
            return far ? .nothing : .confirm
        }
        if near { return .confirm }
        let due: Bool = i.now >= i.departure - dueBefore && i.now <= i.departure + dueAfter
        return i.atStop && due ? .confirm : .nothing
    }

    /// (travel S3a, dock-11) The gate's boarding vehicle is given, seen, and another trip than the docked one.
    static func otherBoarding(_ i: Input) -> Bool {
        guard let b = i.boarding else { return false }
        return i.seen && !b.tripId.isEmpty && b.tripId != i.own.tripId
    }

    /// The list: the nearest buses and trains within `around` of you (nearest first, each once), at most `maxRows`,
    /// your trip's own always among them (last when it isn't one of the nearest; without a place on the map, not known).
    /// (travel S3a, dock-11) The vehicle the gate sees you board comes first, also with no position near you (a live bus
    /// at your stop has no metres here).
    static func rows(_ i: Input) -> [Row] {
        var seen = Set<String>()
        var near: [Vehicle] = []
        for v in i.vehicles where !v.tripId.isEmpty && seen.insert(v.tripId).inserted {
            guard let m = v.metres, m.isFinite, m >= 0, m <= around else { continue }
            if i.sameKind && v.isTrain != i.own.isTrain && v.tripId != i.own.tripId { continue }
            near.append(v)
        }
        near.sort { a, b in
            let ma = a.metres ?? .infinity, mb = b.metres ?? .infinity
            return ma != mb ? ma < mb : a.tripId < b.tripId
        }
        if otherBoarding(i), let b = i.boarding {
            let first: Vehicle
            if let at = near.firstIndex(where: { $0.tripId == b.tripId }) {
                first = near.remove(at: at)
            } else if let v = i.vehicles.first(where: { $0.tripId == b.tripId }) {
                var c = b
                c.metres = v.metres
                if c.headsign.isEmpty { c.headsign = v.headsign }
                first = c
            } else {
                first = b
            }
            near.insert(first, at: 0)
        }
        let own: String = i.own.tripId
        guard !own.isEmpty else { return near.prefix(maxRows).map { Row(vehicle: $0, yours: false) } }
        let top = Array(near.prefix(maxRows))
        if top.contains(where: { $0.tripId == own }) { return top.map { Row(vehicle: $0, yours: $0.tripId == own) } }
        let mine: Vehicle = i.vehicles.first(where: { $0.tripId == own }).map { v in
            var c = i.own
            c.metres = v.metres
            return c
        } ?? i.own
        let others: [Row] = near.filter { $0.tripId != own }.prefix(maxRows - 1).map { Row(vehicle: $0, yours: false) }
        return others + [Row(vehicle: mine, yours: true)]
    }

    // MARK: what it says

    /// "Intercity", "Sprinter", "306", "IC 2": the line as the dock writes it.
    static func name(line: String, isTrain: Bool) -> String {
        if isTrain { return line == "IC" ? "Intercity" : line == "SPR" ? "Sprinter" : line.isEmpty ? "train" : line }
        return line.isEmpty ? "bus" : line
    }

    /// "On the 306 now?", "On the Intercity now?"
    static func question(line: String, isTrain: Bool) -> String { "On the \(name(line: line, isTrain: isTrain)) now?" }

    static let yes = "Yes, I’m on it"
    static let pickTitle = "Which one are you on?"
    static let onThisOne = "I’m on this one"
    static let back = "Back"

    /// "I'm on another bus", "I'm on another train".
    static func another(isTrain: Bool) -> String { "I’m on another \(isTrain ? "train" : "bus")" }

    /// "306 to Uden", "Intercity to Zwolle", "Bus 306" (no headsign: the kind first).
    static func rowTitle(line: String, isTrain: Bool, headsign: String) -> String {
        let h = headsign.trimmingCharacters(in: .whitespaces)
        let n = name(line: line, isTrain: isTrain)
        if h.isEmpty { return isTrain ? n.prefix(1).uppercased() + n.dropFirst() : "Bus \(n)" }
        return "\(n) to \(h)"
    }

    /// "Here", "120 m away", "1.2 km away"; "your trip" after it for yours; nothing known: "" (or "Your trip").
    static func rowDetail(metres: Double?, yours: Bool) -> String {
        var far: String? = nil
        if let m = metres, m.isFinite, m >= 0 {
            if m < 30 { far = "Here" }
            else if m < 1000 { far = "\(Int((m / 10).rounded()) * 10) m away" }
            else { far = String(format: "%.1f km away", m / 1000) }
        }
        switch (far, yours) {
        case let (f?, true): return "\(f) · your trip"
        case let (f?, false): return f
        case (nil, true): return "Your trip"
        case (nil, false): return ""
        }
    }

    // MARK: the map's card

    /// What "I'm on this one" on a tapped bus or train starts: the trip in the dock (its first ride is this one), one of
    /// your next trips from here (`next`: their first rides' trip ids), from on board (planned on from it, where the
    /// app can), the trip in the dock with this one picked for it (where it can't: Android, its own kind only), or
    /// nothing (not near you, a ride runs).
    enum CardStart: Equatable, Sendable { case docked, next(Int), onBoard, dockedPick, none }

    static func cardStart(tripId: String, isTrain: Bool, idle: Bool, metres: Double?, dockedTrip: String?, dockedTrain: Bool,
                          next: [String], canPlanOnBoard: Bool) -> CardStart {
        guard idle, !tripId.isEmpty, let m = metres, m.isFinite, m >= 0, m <= cardNear else { return .none }
        if let d = dockedTrip, d == tripId { return .docked }
        if let k = next.firstIndex(of: tripId) { return .next(k) }
        if canPlanOnBoard { return .onBoard }
        if dockedTrip != nil, dockedTrain == isTrain { return .dockedPick }
        return .none
    }

    /// The card's line under the name: "120 m away · next stop Uden"; nothing known: "".
    static func cardDetail(metres: Double?, nextStop: String) -> String {
        let d = rowDetail(metres: metres, yours: false)
        let n = nextStop.trimmingCharacters(in: .whitespaces)
        if n.isEmpty { return d }
        return d.isEmpty ? "Next stop \(n)" : "\(d) · next stop \(n)"
    }
}
