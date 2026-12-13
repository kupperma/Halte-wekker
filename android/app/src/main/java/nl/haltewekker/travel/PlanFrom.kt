package nl.haltewekker.travel

import nl.haltewekker.core.GeoPoint

/**
 * (travel S6a review, plan-16) Where Plan plans from, and how it says so. The core's best fix (`Reach.best`: within
 * 100 m and 60 s, else 300 m and 120 s) when there is one, "From where you are". Else the place this Plan screen last
 * found you by that same rule: it stays the origin of the trips on screen, so a refresh with no new fix (Plan asks for
 * no GPS of its own, only the fixes the phone gets anyway) does not flip them to home. Else home, said as such: "From
 * home · no location yet" while location is allowed but no fix is good enough, "From home" when it is not allowed.
 * Never a last-known fix of any age from before Plan opened. Plain values (tested: `PlanFromTest`).
 */
object PlanFrom {
    const val HERE = "From where you are"
    const val HOME = "From home"
    const val HOME_NO_FIX = "From home · no location yet"

    /** `point` null: nowhere to plan from (no fix and no home). `here`: planned from where you are (or were found). */
    data class From(val point: GeoPoint?, val here: Boolean, val label: String)

    fun of(best: GeoPoint?, kept: GeoPoint?, home: GeoPoint?, granted: Boolean): From {
        val here = best ?: kept
        if (here != null) return From(here, true, HERE)
        return From(home, false, if (granted) HOME_NO_FIX else HOME)
    }
}
