import Foundation

/// (0.57.0, Berlin) What the ride's re-plan (`TripManager.refreshEta`) asks Transitous for, in order. "RAIL" first, as
/// before, for every train leg; only on a German train leg where that finds no ride (a Berlin tram: "RAIL" never answers
/// with TRAM) is it asked once more with "TRAM,FERRY". Never both in one ask: a tram on the same stretch that left a
/// little nearer the leg's start could be taken for a U-Bahn and arrive later (a later backup). A bus: "BUS". Dutch
/// legs keep "RAIL" alone (Dutch trams have the same gap: later). Pure, tested.
enum ReplanModes {
    static func asks(isBus: Bool, german: Bool) -> [String] {
        if isBus { return ["BUS"] }
        return german ? ["RAIL", "TRAM,FERRY"] : ["RAIL"]
    }
}
