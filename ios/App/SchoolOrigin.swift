import Foundation

/// (U8, logs-20; SPEC 7.2 R5, 7.3 U8) Where the school wake alarm plans its days from, so it no longer moves with where
/// the phone happened to re-plan. Until now `SchoolAlarm.homeStart()` planned from the last fix whenever that was under
/// 2 h old and within 6 km of Home, else from the spot it last saw you at home (5 to 6 moves the evening before).
///
/// - A Home you set yourself (Settings › Places): its own spot, so the walk from your door to the stop is planned.
/// - The app's own default Home (`isSeed`): on the corridor that is the bus station (`RoleLogic.legacyHome`), not a
///   front door, so planning from it would drop the walk to the stop and wake you that much too late. Then it plans
///   from your door as the app learned it (`learn`: where the phone lies still at night, and it stays put), and until
///   it knows your door, from where it last saw you at home, as before this change.
/// - Nothing of those: Home's stops (`StopsStore.homePlace`), as before.
/// Plain rules (Foundation only), tested in `SchoolOriginTests`.
enum SchoolOrigin {
    enum From: Equatable {
        /// A spot on the map: the planner walks you from there to the stop.
        case spot(lat: Double, lon: Double)
        /// Home's stops (`StopsStore.homePlace`).
        case homeStops
    }

    /// `savedHome`: your Home in Places (nil: none). `homeIsSeed`: it is still the app's own default (`isSeed`).
    /// `door`: your door as learned (`learn`); `lastAtHome`: where it last saw you at home (the on-the-way rule's spot).
    /// Neither of those two is read while you have a Home of your own.
    static func from(savedHome: GeoPoint?, homeIsSeed: Bool, door: GeoPoint?, lastAtHome: GeoPoint?) -> From {
        if let h = savedHome, usable(h), !homeIsSeed { return .spot(lat: h.lat, lon: h.lon) }
        if let d = door, usable(d) { return .spot(lat: d.lat, lon: d.lon) }
        if let a = lastAtHome, usable(a) { return .spot(lat: a.lat, lon: a.lon) }
        return .homeStops
    }

    /// Is this Home still the app's own default (put there by the app, never moved): within a metre of it.
    static func isSeed(_ home: GeoPoint, seed: GeoPoint) -> Bool { Geo.metres(home, seed) < 1 }

    /// A real spot on the map: finite, in range, and not the unset 0,0.
    static func usable(_ p: GeoPoint) -> Bool { usable(lat: p.lat, lon: p.lon) }
    static func usable(lat: Double, lon: Double) -> Bool {
        guard lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180 else { return false }
        return !(lat == 0 && lon == 0)
    }

    // MARK: your door, learned

    /// Your door as learned, saved on the phone. `newSpot`: another spot seen at night that may be a new door (you moved,
    /// or the first one was wrong), with the nights it was seen on.
    struct Door: Codable, Equatable {
        var spot: GeoPoint
        var newSpot: GeoPoint? = nil
        var newNights: [String] = []
    }

    /// One look at where the phone is. `ageS`: how old the fix is; `speed` in m/s, below 0 when unknown; `hour`: the
    /// local hour of the fix (0-23); `night`: the night it belongs to (the evening's date, so the late evening and the small
    /// hours after it are one night);
    /// `sinceRideS`: from the end of your last ride to the fix (nil: no ride ended since the app started).
    struct Seen: Equatable {
        var spot: GeoPoint
        var accuracy: Double
        var speed: Double
        var ageS: Double
        var hour: Int
        var night: String
        var sinceRideS: Double?
    }

    /// Only a fix this fresh, this sharp and this still counts.
    static let freshS = 120.0
    static let sharpM = 100.0
    static let stillMps = 1.0
    /// Not this soon after a ride ended: you may still be at its stop, or walking home from it.
    static let afterRideS = 600.0
    /// Within this of Home (main's "at home" reach, as the on-the-way rule's).
    static let homeM = 6000.0
    /// Not this close to the default Home itself: that is the bus station, not a door.
    static let notAtSeedM = 150.0
    /// Within this of your door it is your door (the door stays exactly where it is: nothing jitters).
    static let sameM = 150.0
    /// Another spot becomes your door after this many nights with no night at your door in between.
    static let nightsToMove = 2

    /// At night (from 8 in the evening to 6 in the morning) the phone lies at home, not at a stop on the way to school or back.
    static func night(_ hour: Int) -> Bool { hour >= 20 || hour < 6 }

    /// The door after one look. `idle`: no trip runs. `home`: the default Home (the seed). Returns the door as it is now
    /// (the same value when the look teaches nothing).
    static func learn(_ door: Door?, seen: Seen?, idle: Bool, home: GeoPoint) -> Door? {
        guard idle, let s = seen, usable(s.spot), night(s.hour) else { return door }
        guard s.ageS >= -5, s.ageS <= freshS, s.accuracy >= 0, s.accuracy < sharpM, s.speed < stillMps else { return door }
        if let r = s.sinceRideS, r < afterRideS { return door }
        let fromHome: Double = Geo.metres(s.spot, home)
        guard fromHome < homeM, fromHome >= notAtSeedM else { return door }
        guard var d = door else { return Door(spot: s.spot) }
        if Geo.metres(s.spot, d.spot) <= sameM {
            // at your door: it stays, and a spot seen elsewhere starts over
            d.newSpot = nil
            d.newNights = []
            return d
        }
        if let n = d.newSpot, Geo.metres(s.spot, n) <= sameM {
            if !d.newNights.contains(s.night) { d.newNights.append(s.night) }
            if d.newNights.count >= nightsToMove { return Door(spot: n) }
            return d
        }
        d.newSpot = s.spot
        d.newNights = [s.night]
        return d
    }

    static func decode(_ data: Data?) -> Door? {
        guard let data, let d = try? JSONDecoder().decode(Door.self, from: data), usable(d.spot) else { return nil }
        return d
    }
    static func encode(_ d: Door) -> Data? { try? JSONEncoder().encode(d) }
}
