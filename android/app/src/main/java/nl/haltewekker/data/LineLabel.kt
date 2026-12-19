package nl.haltewekker.data

/**
 * (0.19.3, iOS 0.52.3 `LineLabel`) What a ride's line chip says: never "?". Transitous sends "?" in every name field of
 * a train NS added in its live feed (the IC 's-Hertogenbosch 20:24 to Venlo, 2 Dec 2026): the chip said "?". The label
 * falls back from the route's short name to a train category (in the display name, the long name or the trip's short
 * name, then in an NS trip id ":IFF:IC:"), the operator, and the mode word. Pure; docs/line-label-vectors.json.
 */
object LineLabel {
    /** Labels that are whole already: `trainLabel` keeps them. */
    private val whole = setOf("IC", "ICD", "ICE", "EC", "SPR", "ST", "NS bus", "NS", "Arriva", "Keolis", "Qbuzz", "Connexxion",
        "Hermes", "Breng", "EBS", "RET", "GVB", "HTM", "NMBS", "DB", "Blauwnet", "Train", "Bus", "Tram", "Metro", "Ferry")

    /** Trimmed; null when empty or only "?" / "-". */
    fun clean(s: String?): String? {
        val t = s?.trim() ?: return null
        if (t.isEmpty() || t.all { it == '?' || it == '-' || it == '–' }) return null
        return t
    }

    /** A train category in a name: "IC", "ICD", "ICE", "EC", "SPR", "ST", "NS bus"; null: none. */
    fun category(s: String?): String? {
        val t = clean(s)?.lowercase() ?: return null
        val words = t.split(' ', '-', '_', '/', ':', '.', ',', '(', ')').filter { it.isNotEmpty() }
        fun has(w: String) = w in words
        return when {
            "treinvervangend" in t || "ns bus" in t || "nsbus" in t || has("nsb") -> "NS bus"
            "intercity direct" in t || "ic direct" in t || has("icd") -> "ICD"
            has("ice") -> "ICE"
            "intercity" in t || has("ic") -> "IC"
            "eurocity" in t || has("ec") -> "EC"
            "sprinter" in t || has("spr") -> "SPR"
            "stoptrein" in t || has("st") -> "ST"
            else -> null
        }
    }

    /** The category in an NS trip id ("…:IFF:IC:303571" → "IC"). */
    fun idCategory(tripId: String?): String? {
        val m = Regex(":IFF:([A-Za-z]{1,4}):").find(tripId ?: return null) ?: return null
        return category(m.groupValues[1])
    }

    /** The operator, short: "Bravo (Arriva)" → "Arriva", "Nederlandse Spoorwegen" → "NS"; null: none or too long. */
    fun agencyShort(a: String?): String? {
        val t = clean(a) ?: return null
        val l = t.lowercase()
        val known = listOf("arriva" to "Arriva", "nederlandse spoorwegen" to "NS", "keolis" to "Keolis", "qbuzz" to "Qbuzz",
            "connexxion" to "Connexxion", "hermes" to "Hermes", "breng" to "Breng", "blauwnet" to "Blauwnet", "nmbs" to "NMBS",
            "sncb" to "NMBS", "deutsche bahn" to "DB")
        known.firstOrNull { it.first in l }?.let { return it.second }
        if (l == "ns") return "NS"
        if (l.split(' ').firstOrNull() == "db") return "DB"
        return if (t.length <= 8) t else null
    }

    /** "Train", "Bus", "Tram", "Metro", "Ferry". */
    fun modeWord(mode: String, train: Boolean): String = when {
        "TRAM" in mode -> "Tram"
        "SUBWAY" in mode || "METRO" in mode -> "Metro"
        "FERRY" in mode -> "Ferry"
        "BUS" in mode || "COACH" in mode -> "Bus"
        train -> "Train"
        else -> "Bus"
    }

    /**
     * (Improve wave 1, B13) The feed in a Transitous trip id ("20300107_10:00_de-VBB_100001" → "de-VBB"): the id's first
     * part is eight digits (its day), the third the feed. Null: not that shape. Parsed like `Country.belgianTrip`.
     */
    fun feed(tripId: String?): String? {
        val parts = (tripId ?: return null).split('_', limit = 4)
        if (parts.size < 3 || parts[0].length != 8 || !parts[0].all { it in '0'..'9' }) return null
        return parts[2]
    }

    /** A trip from a German feed ("de-VBB", "de-DELFI"…). A de-DELFI trip may run in the Netherlands (the NS ICE). */
    fun deFeed(tripId: String?): Boolean = feed(tripId)?.startsWith("de-") == true

    private val trainNumber = Regex("""\s*\([0-9]+\)$""")

    /**
     * (Improve wave 1, B13; iOS `LineLabel.germanShort`) A German feed's route short name as the app shows and compares it:
     * the train number after the line goes ("RE2 (18534)" → "RE2", "DRF (452)" → "DRF"), and a high-speed train's line
     * number reads "ICE" ("10" → "ICE"; the plan and the map both carry the mode, so they still label alike). Every other
     * trip (Dutch, Belgian, no feed in its id): `short` exactly as it was. Used at every read of `routeShortName`, so no
     * two sources of one German line disagree (boarding compares them). docs/improve1-vectors.json `germanShort`, `label`.
     */
    fun germanShort(short: String?, mode: String?, tripId: String?): String? {
        if (short == null || !deFeed(tripId)) return short
        val t = short.trim().replace(trainNumber, "")
        if ((mode ?: "").uppercase().contains("HIGHSPEED") && t.isNotEmpty() && t.all { it in '0'..'9' }) return "ICE"
        return t
    }

    /** The chip's label for a ride (never empty, never "?"). (Improve wave 1, B13) A German feed's short name: `germanShort`. */
    fun label(mode: String, train: Boolean, short: String?, display: String?, long: String?, tripShort: String?, agency: String?, tripId: String?): String {
        clean(germanShort(short, mode, tripId))?.let { return if (train) trainLabel(it) else it }
        // (a bus: only "NS bus"; "St. Jacobsdijk" in a bus's long name is no stoptrein)
        for (x in listOf(display, long, tripShort)) category(x)?.takeIf { train || it == "NS bus" }?.let { return it }
        idCategory(tripId)?.let { return it }
        clean(display)?.takeIf { it.length <= 6 }?.let { return if (train) trainLabel(it) else it }
        agencyShort(agency)?.let { return it }
        return modeWord(mode, train)
    }

    /** A train's line as shown: its category, a whole label as it is, else its first four letters ("Train": nothing). */
    fun trainLabel(n: String): String {
        val t = clean(n) ?: return "Train"
        if (t in whole) return t
        category(t)?.let { return it }
        return t.take(4)
    }

    /** Not a ride: a walk, a bike, a transfer, a leg from a stop to itself, one that ends before it starts. */
    fun isRide(mode: String, start: Double, end: Double, fromId: String?, toId: String?): Boolean {
        if (mode in setOf("WALK", "BIKE", "CAR", "CAR_PARKING", "CAR_DROPOFF", "RENTAL", "TRANSFER", "BIKE_RENTAL", "SCOOTER_RENTAL")) return false
        if (end < start) return false
        if (!fromId.isNullOrEmpty() && fromId == toId) return false
        return true
    }

    /** One ride for `via`: its label, its kind ("bus", "train", "tram", "metro", "ferry"), where it takes you. */
    data class Leg(val label: String, val kind: String, val to: String)

    /** "IC to Eindhoven, then bus 305": where you change, under a way's chips (null: direct). */
    fun via(rides: List<Leg>): String? {
        if (rides.size < 2) return null
        fun piece(r: Leg, first: Boolean): String {
            val word = r.kind.replaceFirstChar { it.uppercase() }
            val s = when {
                r.label.equals(r.kind, ignoreCase = true) -> word
                r.kind == "train" -> r.label
                else -> "$word ${r.label}"
            }
            return if (first || r.kind == "train" && s != word) s else s.replaceFirstChar { it.lowercase() }
        }
        val parts = rides.dropLast(1).mapIndexed { i, r -> piece(r, i == 0) + (if (r.to.isNotEmpty()) " to ${r.to}" else "") }
        return parts.joinToString(", ") + ", then " + piece(rides.last(), false)
    }

    /** A ride's kind for `via`. */
    fun kind(mode: String, train: Boolean): String = modeWord(mode, train).lowercase()
}

/**
 * (0.19.3, iOS 0.52.3 `SafePick`) Plan's default pick: the fastest way, unless its change is tight and a way without a
 * tight change gets you there at most 10 minutes later (the IC to Eindhoven with 2 min to the 305 beat the direct 306
 * by 5 min, and was the pick). That one is then the pick (Surest); the fastest stays, as "Fastest · tight change".
 * docs/safe-pick-vectors.json.
 */
object SafePick {
    const val WITHIN = 10 * 60.0
    const val SUREST = "Surest"

    data class Way(val id: String, val arrive: Double, val tight: Boolean)

    private fun fastestOf(ways: List<Way>, fastest: String?): Way? =
        ways.firstOrNull { it.id == fastest } ?: ways.minByOrNull { it.arrive }

    /** The way to pick first (null: none). */
    fun suggested(ways: List<Way>, fastest: String?): String? {
        val f = fastestOf(ways, fastest) ?: return null
        if (!f.tight) return f.id
        return ways.filter { !it.tight && it.arrive <= f.arrive + WITHIN }.minByOrNull { it.arrive }?.id ?: f.id
    }

    /** The fastest's change is tight. */
    fun fastestTight(ways: List<Way>, fastest: String?): Boolean = fastestOf(ways, fastest)?.tight ?: false

    fun fastestWord(tight: Boolean): String = if (tight) "Fastest · tight change" else "Fastest"
}
