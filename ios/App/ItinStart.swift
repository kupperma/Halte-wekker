import Foundation

/// (travel S7, SPEC 4.13, INV-30; match-5) The first versions of the itinerary a trip's start sends (`TC.Itinerary`), so
/// that `meant` (the ride of each leg in your latest version) is the trip you planned and never a vehicle the app only
/// guessed you're on.
/// - A start you made (by hand, a pick, a trip you planned, Go on): your take of the trip as it starts.
/// - A start by itself on the vehicle it found (`guessed`): your take of the trip you planned (`yours`: the one docked or
///   watched for you), then, when it started on other rides, the engine's switch onto them. With nothing planned: your
///   take of the trip's stops with no ride of yours (what you meant isn't known, so nothing is compared with it: no
///   wrong-bus notice, and the usual line learns the one you rode), then the engine's switch onto its rides.
/// Plain values (tested: `TravelS7Tests`).
enum ItinStart {
    /// The `how` of a start from Go's "Which one?" when you picked the row yourself (`GoStore.runPicked`).
    static let pickedHow = "picked"

    /// Which legs an edit writes: the trip as it started, the trip you planned, or the trip's stops with no rides.
    enum Legs: Equatable, Sendable {
        case started
        case yours
        case bare
    }

    /// One edit of the start: its kind, by whom, and which legs.
    struct Edit: Equatable, Sendable {
        let kind: String
        let by: String
        let legs: Legs
    }

    /// The start's edits, in order (`started`, `yours`: each leg's ride and stop as the edit would write them).
    static func edits(guessed: Bool, started: [TC.EditLeg], yours: [TC.EditLeg]?) -> [Edit] {
        let take = Edit(kind: "take", by: TC.Itinerary.user, legs: .started)
        guard guessed else { return [take] }
        let switched = Edit(kind: "vehicleSwitch", by: TC.Itinerary.engine, legs: .started)
        if let y = yours, !y.isEmpty {
            if same(y, started) { return [take] }
            return [Edit(kind: "take", by: TC.Itinerary.user, legs: .yours), switched]
        }
        // nothing to leave out (a fixed route has no rides of its own): the take as it is
        if bare(started) == started { return [take] }
        return [Edit(kind: "take", by: TC.Itinerary.user, legs: .bare), switched]
    }

    /// The legs with no rides: their stops only.
    static func bare(_ legs: [TC.EditLeg]) -> [TC.EditLeg] {
        legs.map { TC.EditLeg(ride: "", line: "", to: $0.to) }
    }

    /// The same rides to the same stops (a line name may be written otherwise).
    static func same(_ a: [TC.EditLeg], _ b: [TC.EditLeg]) -> Bool {
        a.map(\.ride) == b.map(\.ride) && a.map(\.to) == b.map(\.to)
    }
}

/// (travel S8a, S7 parity note) The RebuildGate's leg age as Android's `TravelEdits.legAge` has it: from when you got on
/// the vehicle you're on now (`found`, the vehicle the host saw arrive at `foundAt`), never from the leg's start alone,
/// so a wait at the change and the time on the vehicle before a switch don't count; another vehicle than the one found
/// (or none): 0. Plain values (tested: `TravelS8aTests`).
enum ItinGate {
    static func legAge(now: Double, legStart: Double, vehicle: String?, found: String?, foundAt: Double) -> Double {
        guard let v = vehicle, v == found else { return 0 }
        return now - max(legStart, foundAt)
    }
}
