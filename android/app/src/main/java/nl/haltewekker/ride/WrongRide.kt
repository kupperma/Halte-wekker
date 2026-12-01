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
