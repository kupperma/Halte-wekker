package nl.haltewekker.ride

/**
 * (0.10.25, iOS 0.43.4 `RideGuards.switchToFitting`) Another vehicle of the held one's kind fits your GPS on the newest
 * two looks in a row (60 s apart at most), and the held one is off its road on the newest look (a train 700 m, a bus
 * 400 m) and not on it on the look before: switch at once. Against docs/wrong-ride-vectors.json (iOS checks the same
 * vectors), with the replay of 27 November (iOS held the planned train you weren't on for 10 minutes).
 *
 * Android holds no planned ride on its road yet (it doesn't plan again from another vehicle: `LegAlarm.onRoad`), so
 * nothing calls this yet; it's here so both apps decide alike once it does.
 */
object WrongRide {
    const val OFF_ROAD_TRAIN = 700.0
    const val OFF_ROAD_BUS = 400.0
    const val ROW_GAP = 60.0

    /** One look: the best match (`best`, null: none), whether it fits and is of the held one's kind, the held one's road. */
    data class Look(val at: Double, val best: String?, val fits: Boolean, val sameKind: Boolean, val heldMetres: Double?)

    /** The trip to switch to, or null: hold. */
    fun switchToFitting(looks: List<Look>, heldIsTrain: Boolean): String? {
        val limit = if (heldIsTrain) OFF_ROAD_TRAIN else OFF_ROAD_BUS
        val sorted = looks.sortedBy { it.at }
        if (sorted.size < 2) return null
        val b = sorted[sorted.size - 1]; val a = sorted[sorted.size - 2]
        val id = b.best ?: return null
        if (a.best != id || !a.fits || !b.fits || !a.sameKind || !b.sameKind || b.at - a.at > ROW_GAP) return null
        val m = b.heldMetres ?: return null
        if (!m.isFinite() || m <= limit) return null
        val p = a.heldMetres
        if (p != null && p.isFinite() && p <= limit) return null
        return id
    }
}

/**
 * (0.12.1, iOS 0.45.1 `OffRoute`) Off the route of the one it follows, with nothing else fitting: a quiet word, with the
 * way on. 1 December, Breda: on bus 5 the ride followed the 374 to Zundert while the 5 went into the centre, and nothing
 * was said. Now: off its road (a bus 400 m, a train 700 m) for `OFF_FOR` s without a look back on it, still off on the
 * newest look, no other one fitting, not picked by hand, not told on this leg, not on the trip's own way (`tripMetres`,
 * when known): tell, once a leg, without sound. Against docs/wrong-ride-vectors.json's "offRoute" (iOS checks the same).
 */
object OffRoute {
    const val OFF_FOR = 60.0

    /** One look: s, how far you were from the followed one's road (null: not known), and from the trip's planned way. */
    data class Look(val at: Double, val heldMetres: Double?, val tripMetres: Double? = null)

    fun limit(isTrain: Boolean) = if (isTrain) WrongRide.OFF_ROAD_TRAIN else WrongRide.OFF_ROAD_BUS

    private fun run(looks: List<Look>, isTrain: Boolean): Pair<Look, Look>? {
        val lim = limit(isTrain)
        val known = looks.filter { it.heldMetres?.isFinite() == true }.sortedBy { it.at }
        val last = known.lastOrNull() ?: return null
        if ((last.heldMetres ?: 0.0) <= lim) return null
        var first = last
        for (l in known.asReversed()) { val h = l.heldMetres ?: break; if (h <= lim) break; first = l }
        return first to last
    }

    fun due(looks: List<Look>, isTrain: Boolean, otherFits: Boolean, byHand: Boolean, told: Boolean): Boolean {
        if (otherFits || byHand || told) return false
        val (first, last) = run(looks, isTrain) ?: return false
        val t = last.tripMetres
        if (t != null && t.isFinite() && t <= limit(isTrain)) return false
        return last.at - first.at >= OFF_FOR
    }

    fun offSeconds(looks: List<Look>, isTrain: Boolean): Double = run(looks, isTrain)?.let { it.second.at - it.first.at } ?: 0.0

    fun title(line: String, isTrain: Boolean): String {
        val l = line.trim()
        if (isTrain) return "You’ve left the ${if (l.isEmpty()) "train" else if (l == "IC") "Intercity" else if (l == "SPR") "Sprinter" else l}’s route"
        return "You’ve left bus ${l.ifEmpty { "?" }}’s route"
    }

    fun body(to: String, line: String?, isTrain: Boolean, from: String?, at: String?): String {
        if (line.isNullOrEmpty() || at.isNullOrEmpty()) return "Get off at the next stop: it plans the way to $to from there."
        val what = if (isTrain) (if (line == "IC") "the Intercity" else if (line == "SPR") "the Sprinter" else "train $line") else "bus $line"
        val place = (from ?: "").trim()
        return "To $to: $what${if (place.isEmpty()) "" else " from $place"} at $at."
    }

    fun logLine(label: String, metres: Double, seconds: Double, body: String): String =
        "off route · $label off its road ${Math.round(metres / 10) * 10} m for ${Math.round(seconds)} s · told: $body"
}
