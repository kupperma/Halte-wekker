package nl.haltewekker.core

/**
 * (0.10.13, iOS 0.42.17 `Country.swift`) Which country a stop is in, and so where its live train data comes from: NS in
 * the Netherlands, iRail (the relay's `/be/…`) in Belgium. Pure, checked on docs/belgium-vectors.json.
 *
 * In this order: a station's UIC number in its id (84… Netherlands, 88… Belgium, another a third country; DELFI ids
 * and SNCB's `be-sncb_S8821006`); a Belgian feed (`be-…`); inside a rough outline of Belgium (a little inside the Dutch
 * border, so a Dutch stop near it stays Dutch); else the Netherlands. NS's own station list is asked first wherever a
 * train's data is looked up, so nothing Dutch changes.
 *
 * (Berlin, 0.24.0, iOS 0.57.0) Germany is added beside these, never inside them: `of` is unchanged (Frankfurt stays
 * OTHER, Berlin stays NL there), and the German rules ask `german`, "plainly German", checked on
 * docs/germany-vectors.json. Anything not plainly German keeps today's handling.
 */
/** A stop as `Country.onlyBelgium` takes it. */
data class CountryStop(val id: String, val lat: Double?, val lon: Double?)

enum class Country(val code: String) {
    NL("NL"), BE("BE"), OTHER("other");

    companion object {
        /** The 7-digit UIC number in a stop id (DELFI's, or SNCB's `be-sncb_S8821006` / `be-sncb_8812005`). */
        fun uic(id: String): String? {
            if (id.contains("DELFI")) {
                val digits = id.split('_').last().takeWhile { it in '0'..'9' }
                if (digits.length < 7) return null
                val trimmed = digits.trimStart('0')
                return if (trimmed.length == 7 && trimmed.startsWith("8")) trimmed else null
            }
            if (!id.startsWith("be-sncb_")) return null
            var rest = id.removePrefix("be-sncb_")
            if (rest.startsWith("S")) rest = rest.drop(1)
            val digits = rest.takeWhile { it in '0'..'9' }
            if (digits.length != 7 || !digits.startsWith("8")) return null
            val next = rest.getOrNull(7)
            return if (next == null || !(next.code < 128 && next.isLetterOrDigit())) digits else null
        }

        fun of(id: String, lat: Double?, lon: Double?): Country {
            uic(id)?.let { u -> return if (u.startsWith("84")) NL else if (u.startsWith("88")) BE else OTHER }
            if (id.startsWith("be-")) return BE
            if (lat != null && lon != null && inBelgium(lat, lon)) return BE
            return NL
        }

        /** A Transitous trip from a Belgian feed ("20261128_11:36_be-sncb_…"). */
        fun belgianTrip(tripId: String): Boolean {
            val parts = tripId.split('_', limit = 4)
            if (parts.size < 3 || parts[0].length != 8 || !parts[0].all { it in '0'..'9' }) return false
            return parts[2].startsWith("be-")
        }

        /** Every stop in Belgium (none: false): the Dutch rules (check out, student OV, NS's money back) don't apply. */
        fun onlyBelgium(stops: List<CountryStop>): Boolean = stops.isNotEmpty() && stops.all { of(it.id, it.lat, it.lon) == BE }

        /**
         * (Berlin) A plainly German stop, in this order: a UIC number in its id says (80 German; 84, 88 and others not);
         * a Belgian feed is not; a position inside the Belgian outline is not (whatever `of` calls BE is never German);
         * a known position is German only inside the Germany outline, which keeps about 8 km off the Dutch border, so a
         * Dutch stop never turns German and border towns keep today's handling; with no position, a German station
         * (DHID) in its id. A `de-` feed alone never counts: Amsterdam Centraal is `de-DELFI_000008400058`.
         */
        fun german(id: String, lat: Double?, lon: Double?): Boolean {
            uic(id)?.let { return it.startsWith("80") }
            if (id.startsWith("be-")) return false
            if (lat != null && lon != null) {
                if (inBelgium(lat, lon)) return false
                return inGermany(lat, lon)
            }
            return StopRail.germanStation(id) != null
        }

        /** (Berlin) You are in Germany: `here` plainly German. Unknown: false. */
        fun awayInGermany(here: GeoPoint?): Boolean = here != null && german("", here.lat, here.lon)

        /** (Berlin, B12) How far a place home or to school is before the home card stops planning it by itself. */
        const val FAR_IN_GERMANY_M = 400_000.0

        /**
         * (Berlin, B12) No automatic plan home or to school on the home card (a 7 h plan every minute or two from Berlin):
         * only when you are in Germany and that place is more than 400 km away (`Geo.metres`; Berlin to any Dutch home).
         * A day in Köln, Düsseldorf or Frankfurt, or living in Münster with school in Enschede, plans as before; Plan by
         * hand always works. Unknown position or place: as before. docs/germany-vectors.json `farInGermany`.
         */
        fun farInGermany(here: GeoPoint?, target: GeoPoint?): Boolean =
            here != null && target != null && awayInGermany(here) && Geo.metres(here, target) > FAR_IN_GERMANY_M

        /** (Berlin) Every stop plainly German (none: false), as `onlyBelgium`. */
        fun onlyGermany(stops: List<CountryStop>): Boolean = stops.isNotEmpty() && stops.all { german(it.id, it.lat, it.lon) }

        /** (Berlin) A stop outside the Netherlands for the Dutch rules: Belgian (as before) or plainly German. */
        fun abroad(id: String, lat: Double?, lon: Double?): Boolean = of(id, lat, lon) == BE || german(id, lat, lon)

        /** (Berlin) Every stop Belgian (as before) or every stop German; a mixed Belgian and German trip: today's handling. */
        fun allAbroad(stops: List<CountryStop>): Boolean = onlyBelgium(stops) || onlyGermany(stops)

        /**
         * Where a train's live data at a station comes from: the NS code ("BD"), or "be:<UIC>" / "be:<name>" for iRail
         * (by name for the international 8800… codes iRail doesn't know). Null: neither. `ns`: NS's own lookup, asked
         * first, as before, for every stop that isn't plainly Belgian.
         */
        fun railSource(id: String, name: String, lat: Double?, lon: Double?, ns: (String, String) -> String?): String? {
            return when (of(id, lat, lon)) {
                BE -> {
                    val u = uic(id)
                    if (u != null && !u.startsWith("8800")) return "be:$u"
                    if (id.startsWith("be-") && !id.startsWith("be-sncb")) return null
                    val n = name.trim()
                    if (n.isEmpty()) null else "be:$n"
                }
                OTHER -> null
                // (Berlin) a plainly German stop: no NS lookup (no name match by chance), no iRail
                NL -> if (german(id, lat, lon)) null else ns(id, name)
            }
        }

        /** The relay's question for a `be:` source: `/be/liveboard` with `id` or `station`. Null: not one. */
        fun liveboardParams(source: String): List<Pair<String, String>>? {
            if (!source.startsWith("be:")) return null
            val s = source.removePrefix("be:")
            if (s.isEmpty()) return null
            return if (s.length == 7 && s.all { it in '0'..'9' }) listOf("id" to s) else listOf("station" to s)
        }

        /** Belgium, roughly (lat, lon), as iOS. */
        val OUTLINE: List<Pair<Double, Double>> = listOf(
            51.10 to 2.53, 51.37 to 3.36, 51.27 to 3.38, 51.23 to 3.45, 51.22 to 3.60, 51.20 to 3.79, 51.21 to 4.00, 51.24 to 4.10,
            51.27 to 4.20, 51.33 to 4.30, 51.35 to 4.38, 51.45 to 4.40, 51.475 to 4.47, 51.44 to 4.55, 51.42 to 4.68, 51.43 to 4.80,
            51.40 to 4.93, 51.42 to 5.04, 51.33 to 5.10, 51.28 to 5.20, 51.25 to 5.32, 51.23 to 5.48, 51.255 to 5.54, 51.22 to 5.58,
            51.20 to 5.75, 51.12 to 5.80, 51.00 to 5.76, 50.90 to 5.68, 50.83 to 5.64, 50.78 to 5.68, 50.76 to 5.68, 50.74 to 5.78,
            50.75 to 6.00, 50.62 to 6.30, 50.32 to 6.42, 50.13 to 6.15, 49.80 to 5.85, 49.50 to 5.82, 49.48 to 5.45, 49.70 to 5.10,
            49.90 to 4.85, 50.17 to 4.88, 49.95 to 4.40, 50.00 to 4.13, 50.32 to 4.02, 50.40 to 3.65, 50.55 to 3.25, 50.72 to 3.05,
            50.80 to 2.85, 50.75 to 2.60,
        )

        /**
         * (Berlin) Germany, roughly (lat, lon), as iOS and docs/germany-vectors.json `outline`: the west edge keeps about
         * 8 km inside the Dutch and Belgian borders (Emden, Gronau, Bad Bentheim and Aachen fall outside).
         */
        val GERMANY_OUTLINE: List<Pair<Double, Double>> = listOf(
            54.95 to 8.20, 54.82 to 8.60, 54.80 to 9.80, 54.55 to 11.30, 54.75 to 13.40, 54.25 to 14.00,
            53.90 to 14.20, 53.30 to 14.35, 52.85 to 14.10, 52.35 to 14.58, 52.00 to 14.70, 51.55 to 14.70,
            51.15 to 15.05, 51.00 to 14.85, 50.85 to 14.30, 50.70 to 13.60, 50.45 to 12.95, 50.40 to 12.30,
            50.25 to 12.05, 50.05 to 12.25, 49.75 to 12.45, 49.40 to 12.70, 49.15 to 13.10, 48.80 to 13.60,
            48.60 to 13.40, 48.25 to 12.95, 47.92 to 12.85, 47.75 to 12.20, 47.60 to 11.00, 47.55 to 10.20,
            47.70 to 9.60, 47.75 to 9.00, 47.65 to 7.70, 48.10 to 7.70, 48.60 to 7.90, 49.00 to 8.25,
            49.08 to 7.95, 49.20 to 7.05, 49.30 to 6.70, 49.50 to 6.55, 49.85 to 6.60, 50.30 to 6.50,
            50.55 to 6.40, 50.80 to 6.25, 51.00 to 6.30, 51.25 to 6.40, 51.55 to 6.45, 51.80 to 6.65,
            51.95 to 7.05, 52.10 to 7.35, 53.70 to 7.35,
        )

        /** (Berlin) Inside the Germany outline (a box first, then even-odd, as `inBelgium`). */
        fun inGermany(lat: Double, lon: Double): Boolean {
            if (lat !in 47.2..55.1 || lon !in 5.8..15.1) return false
            var inside = false
            var j = GERMANY_OUTLINE.size - 1
            for (i in GERMANY_OUTLINE.indices) {
                val (yi, xi) = GERMANY_OUTLINE[i]
                val (yj, xj) = GERMANY_OUTLINE[j]
                if ((yi > lat) != (yj > lat)) {
                    val x = xj + (lat - yj) / (yi - yj) * (xi - xj)
                    if (lon < x) inside = !inside
                }
                j = i
            }
            return inside
        }

        fun inBelgium(lat: Double, lon: Double): Boolean {
            if (lat !in 49.4..51.6 || lon !in 2.4..6.5) return false
            var inside = false
            var j = OUTLINE.size - 1
            for (i in OUTLINE.indices) {
                val (yi, xi) = OUTLINE[i]
                val (yj, xj) = OUTLINE[j]
                if ((yi > lat) != (yj > lat)) {
                    val x = xj + (lat - yj) / (yi - yj) * (xi - xj)
                    if (lon < x) inside = !inside
                }
                j = i
            }
            return inside
        }
    }
}
