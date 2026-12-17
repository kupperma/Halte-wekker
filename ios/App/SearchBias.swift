import Foundation

/// (0.57.0, Berlin) Where stop and place search is biased to: your position while you are plainly in Germany (a fix at
/// most an hour old), else Home, as before. In Berlin "Friedrichstraße" then finds Berlin's, not one near Home. Pure,
/// tested.
enum SearchBias {
    /// A position older than this doesn't count.
    static let maxAge: TimeInterval = 3600

    /// `here`: your last position and how old it is (seconds); nil: none.
    static func pick(here: GeoPoint?, hereAge: TimeInterval?, home: GeoPoint) -> GeoPoint {
        guard let h = here, let age = hereAge, age >= 0, age <= maxAge,
              Country.german(id: "", lat: h.lat, lon: h.lon) else { return home }
        return h
    }
}
