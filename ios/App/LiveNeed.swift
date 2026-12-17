import Foundation

/// (0.57.0, Berlin) Which live feeds a trip or a look needs, in one pure place (Foundation only, tested; the same rules on
/// Android, `LiveNeed.kt`, checked on docs/germany-vectors.json):
///
/// - NS's train positions (by train number) are never put on a German leg: S-Bahn and DB numbers (7142, ICE 857) collide
///   with NS trains, and NS has no train in Germany. A Belgian trip is ruled out as before.
/// - OVapi's bus positions and NS's train positions (whole-Netherlands downloads, every 30 s) are skipped only when
///   everything asked for is German; one thing unknown or Dutch (a friend's bus in Utrecht) and the fetch goes ahead.
///
/// A trip's stops are whatever is known: its leg's from and to, or a map segment's position. None known: today's handling.
enum LiveNeed {
    typealias Stop = (id: String, lat: Double?, lon: Double?)

    /// One trip a look asks for, with its stops as far as they're known.
    struct Trip {
        var tripId: String
        var stops: [Stop]
        init(tripId: String, stops: [Stop]) { self.tripId = tripId; self.stops = stops }
    }

    /// A stop known only by where it is (a place, a map segment's next stop, your position).
    static func at(id: String = "", lat: Double, lon: Double) -> Stop { (id: id, lat: lat, lon: lon) }

    /// NS's train positions may be put on this trip: not a Belgian trip (as before), and not a leg whose stops are all
    /// plainly German.
    static func nsEligible(_ tripId: String, stops: [Stop]) -> Bool {
        !Country.belgianTrip(tripId) && !Country.onlyGermany(stops)
    }

    /// A German trip: not an OpenOV one (OVapi knows those), every stop plainly German.
    static func germanTrip(_ tripId: String, stops: [Stop]) -> Bool {
        RealPositions.key(tripId) == nil && Country.onlyGermany(stops)
    }

    /// Skip OVapi's and NS's downloads for this look: something is known (a place or trips), the place (when known) is
    /// plainly German, and every trip is a German trip. A skip vetoes both feeds; otherwise today's code decides as now.
    static func skipFeeds(place: GeoPoint?, trips: [Trip]) -> Bool {
        if place == nil && trips.isEmpty { return false }
        if let p = place, !Country.german(id: "", lat: p.lat, lon: p.lon) { return false }
        return trips.allSatisfy { germanTrip($0.tripId, stops: $0.stops) }
    }

    /// The trip can be in a feed: OVapi's (an OpenOV trip id), or NS's (a train NS's positions may be put on).
    static func inFeed(_ tripId: String, isTrain: Bool, stops: [Stop]) -> Bool {
        RealPositions.key(tripId) != nil || (isTrain && nsEligible(tripId, stops: stops))
    }
}
