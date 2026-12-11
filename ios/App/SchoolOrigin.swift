import Foundation

/// (U8, logs-20; SPEC 7.2 R5, 7.3 U8) Where the school wake alarm plans its days from: the Home you saved, never where
/// the phone is. Until now `SchoolAlarm.homeStart()` planned from the last fix whenever that was under 2 h old and
/// within 6 km of Home, else from the spot it last saw you at home, so the wake time for the next days moved with
/// where the phone happened to re-plan (5 to 6 moves the evening before). Now the fix is no input at all: your saved
/// Home's own spot (so the walk from your door to the stop is still planned, as from a fix at home), else, with no
/// Home saved, Home's stops (`StopsStore.homePlace`), which is what it used before when it had no fix.
/// Plain rules (Foundation only), tested in `SchoolOriginTests`.
enum SchoolOrigin {
    enum From: Equatable {
        /// Your saved Home's own spot: the planner walks you from there to the stop.
        case spot(lat: Double, lon: Double)
        /// No usable saved Home: Home's stops (`StopsStore.homePlace`).
        case homeStops
    }

    /// `savedHome`: the Home in your places (its lat and lon), nil when none is saved. Nothing else is an input, so
    /// neither a fix nor the time of day can move where the alarm plans from.
    static func from(savedHome: (lat: Double, lon: Double)?) -> From {
        guard let h = savedHome, usable(lat: h.lat, lon: h.lon) else { return .homeStops }
        return .spot(lat: h.lat, lon: h.lon)
    }

    /// A real spot on the map: finite, in range, and not the unset 0,0.
    static func usable(lat: Double, lon: Double) -> Bool {
        guard lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180 else { return false }
        return !(lat == 0 && lon == 0)
    }
}
