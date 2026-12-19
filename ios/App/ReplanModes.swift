import Foundation

/// (0.57.0, Berlin) What the ride's re-plan (`TripManager.refreshEta`) asks Transitous for, in order. "RAIL" first, as
/// before, for every train leg; only where that finds no ride (a tram: "RAIL" never answers with TRAM) is it asked once
/// more with "TRAM,FERRY". Never both in one ask: a tram on the same stretch that left a little nearer the leg's start
/// could be taken for a U-Bahn and arrive later (a later backup). A bus: "BUS". (improve B19) Dutch tram legs (a train
/// leg in the app) had the same gap and got no re-planned window; now every non-bus leg gets the tram ask, with the same
/// guards (`askNext`, `takes`). (review) A leg with an end in Belgium (`belgian`) keeps "RAIL" alone, as before: the
/// wave widens the re-plan for Dutch trams only (De Lijn and STIB trams stay as they were). `german` no longer changes
/// the answer. Pure, tested.
enum ReplanModes {
    static func asks(isBus: Bool, german: Bool, belgian: Bool = false) -> [String] {
        if isBus { return ["BUS"] }
        if belgian && !german { return ["RAIL"] }
        return ["RAIL", "TRAM,FERRY"]
    }

    /// The next ask goes out only when the last one found nothing and did not fail (`Transit.planChecked`): a failed ask
    /// (no signal underground) is no sign of a tram leg, and a tram's answer could stand in for the U-Bahn's.
    static func askNext(found: Int, failed: Bool) -> Bool { found == 0 && !failed }

    /// Whether the re-plan takes this answer (its rides' lines, `lines`, and when it gets to the leg's stop, `arrival`)
    /// for a leg planned with `plannedLine` (arriving `plannedArrival`). The first ask's answers (`ask` 0: "RAIL" or "BUS"):
    /// all, as before. The tram ask's: only one ride of the planned line, so never a tram for a U-Bahn or S-Bahn leg, nor
    /// for a leg with no planned line; and for the leg you're on (`current`, whose arrival sets the backup and the ring by
    /// time) not one that gets there later than the planned ride (a later tram of that line): then the planned time stays.
    static func takes(ask: Int, plannedLine: String?, lines: [String], arrival: Date, plannedArrival: Date?, current: Bool) -> Bool {
        if ask == 0 { return true }
        let p: String = (plannedLine ?? "").trimmingCharacters(in: .whitespaces)
        guard !p.isEmpty, lines.count == 1, lines[0].trimmingCharacters(in: .whitespaces) == p else { return false }
        if current, let pa = plannedArrival, arrival > pa { return false }
        return true
    }
}
