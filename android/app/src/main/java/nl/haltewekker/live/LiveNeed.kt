package nl.haltewekker.live

import nl.haltewekker.core.Country
import nl.haltewekker.core.CountryStop
import nl.haltewekker.core.GeoPoint

/**
 * (Berlin, 0.24.0, iOS 0.57.0 `LiveNeed.swift`) Which live positions a trip can have, so German rides never take a Dutch
 * NS train's position by its number (Berlin S-Bahn numbers such as 7142 or 9130 are NS numbers too) and the OVapi and NS
 * downloads are skipped when everything asked for is German. Pure; both apps against docs/germany-vectors.json
 * (`nsEligible`, `germanTrip`, `skipFeeds`, `inFeed`). A trip's `stops` are whatever is known of it (its leg's from and
 * to); none known keeps today's handling.
 */
object LiveNeed {
    /** A trip the app asks about, with the stops known of it. */
    data class Asked(val tripId: String, val stops: List<CountryStop>)

    /** NS's positions by train number may be this trip's: not a Belgian train (as before), not a leg in Germany. */
    fun nsEligible(tripId: String, stops: List<CountryStop>): Boolean = !Country.belgianTrip(tripId) && !Country.onlyGermany(stops)

    /** A trip in neither feed: no OVapi key, and every known stop of it plainly German. */
    fun germanTrip(tripId: String, stops: List<CountryStop>): Boolean = RealPositions.key(tripId) == null && Country.onlyGermany(stops)

    /**
     * Skip both downloads (OVapi and NS): only when something is known (a place or trips), the place (the map's centre,
     * a stop, you) is plainly German when known, and every trip asked about is a German trip. A friend's Dutch bus
     * watched from Berlin, a trip with no stops known, or a Berlin board looked at from Utrecht: fetched as before.
     * Otherwise today's code decides, with its pacing, ETag and backoff untouched.
     */
    fun skipFeeds(place: GeoPoint?, trips: List<Asked>): Boolean {
        if (place == null && trips.isEmpty()) return false
        if (place != null && !Country.german("", place.lat, place.lon)) return false
        return trips.all { germanTrip(it.tripId, it.stops) }
    }

    /** Whether the trip could be in a positions feed at all: OVapi by its key, or NS by its number (a train, eligible). */
    fun inFeed(tripId: String, isTrain: Boolean, stops: List<CountryStop>): Boolean =
        RealPositions.key(tripId) != null || (isTrain && nsEligible(tripId, stops))

    /** A ride's from and to as the rules take them (only `from` has an id on a `Ride`). */
    fun stops(r: nl.haltewekker.data.Ride): List<CountryStop> = stops(r.from, r.to, r.fromId)

    /** A leg's from and to as the rules take them. */
    fun stops(from: GeoPoint?, to: GeoPoint?, fromId: String = "", toId: String = ""): List<CountryStop> =
        listOfNotNull(from?.let { CountryStop(fromId, it.lat, it.lon) }, to?.let { CountryStop(toId, it.lat, it.lon) })
}
