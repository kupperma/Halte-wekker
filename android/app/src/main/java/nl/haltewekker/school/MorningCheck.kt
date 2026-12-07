package nl.haltewekker.school

import kotlinx.serialization.Serializable
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.roundToInt

/*
 * (0.21.13, iOS 0.54.11 `MorningCheck.swift`) The morning trip check: once, 30 to 5 minutes before you leave for the
 * school alarm's trip ("Leave now"'s time), the whole trip's live state, and one plain notification only when something
 * is wrong: a cancelled ride ("IC 07:43 cancelled · take the 07:23 bus instead"), a train that ends before your stop
 * (`TrainNotice`), a change the delays made too tight (the change rules' own room: `ChangeGuide.need`,
 * `ChangeFloor.floor`; "305 +6: change in Eindhoven only 7 min"), a ride 5 min late or more, a shorter train. Nothing
 * when all is fine. Plain values; tested in `MorningCheckTest` against docs/morning-check-vectors.json (iOS checks the
 * same file).
 */
object MorningCheck {
    /** It looks from this long before you leave… */
    const val WINDOW_START = 30 * 60.0
    /** …until this long before ("Leave now" says the rest). */
    const val WINDOW_END = 5 * 60.0
    /** A ride this many minutes late is worth telling. */
    const val LATE_MINUTES = 5

    /** One ride of the trip as planned, with what the live data says now. `need`: minutes the change onto it needs. */
    @Serializable
    data class Ride(
        val label: String, val train: Boolean, val from: String, val to: String,
        val plannedDep: Double, val dep: Double? = null, val plannedArr: Double, val need: Double = 0.0,
        val cancelled: Boolean = false, val endsAt: String? = null, val cut: String = "no", val shorter: Boolean = false,
    )

    /** The first ride of another way, when one is cancelled or cut short. */
    data class Instead(val label: String, val train: Boolean, val dep: Double)

    enum class Kind(val key: String) { CANCELLED("cancelled"), ENDS_EARLY("endsEarly"), TIGHT("tight"), LATE("late"), SHORTER("shorter") }

    data class Warning(val kind: Kind, val title: String, val also: List<String>)

    /** Look now? Not when done today; from `WINDOW_START` to `WINDOW_END` before you leave. */
    fun due(now: Double, leave: Double, done: Boolean): Boolean = !done && now >= leave - WINDOW_START && now <= leave - WINDOW_END

    /** "Eindhoven Centraal" → "Eindhoven", "Veghel, Busstation" → "Veghel". */
    fun place(name: String): String {
        var s = name.split(",", limit = 2).first().trim()
        for (suffix in listOf(" Centraal", " CS", " Centrum")) if (s.endsWith(suffix) && s.length > suffix.length) s = s.dropLast(suffix.length)
        return s
    }

    /** Minutes late (0: on time or not known). */
    fun late(r: Ride): Int = r.dep?.let { max(0, ((it - r.plannedDep) / 60).roundToInt()) } ?: 0

    private data class Found(val rank: Int, val order: Double, val kind: Kind, val title: String)

    /** What's wrong with the trip, the worst first; null when all is fine. */
    fun decide(rides: List<Ride>, instead: Instead?, hhmm: (Double) -> String): Warning? {
        val found = mutableListOf<Found>()
        val lateTold = mutableSetOf<Int>()
        val insteadWords = instead?.let { "take the ${hhmm(it.dep)} ${if (it.train) "train" else "bus"} instead" } ?: "find another way in Haltewekker"
        rides.forEachIndexed { i, r ->
            val name = "${r.label} ${hhmm(r.plannedDep)}"
            if (r.cancelled) {
                found += Found(0, i.toDouble(), Kind.CANCELLED, "$name cancelled · $insteadWords")
                return@forEachIndexed
            }
            if (r.endsAt != null && r.cut == "yes") {
                val rest = if (instead != null) insteadWords else "it won't get you to ${place(r.to)}"
                found += Found(1, i.toDouble(), Kind.ENDS_EARLY, "$name ends at ${r.endsAt} · $rest")
            } else if (r.endsAt != null && r.cut == "may") {
                found += Found(3, i.toDouble(), Kind.ENDS_EARLY, "$name ends at ${r.endsAt} · it may not get you to ${place(r.to)}")
            }
            if (i > 0) {
                val a = rides[i - 1]
                if (!a.cancelled) tightTitle(a, r)?.let { found += Found(2, i.toDouble(), Kind.TIGHT, it); lateTold += i - 1 }
            }
            if (r.shorter) found += Found(5, i.toDouble(), Kind.SHORTER, "$name is a shorter train · it may be full")
        }
        rides.forEachIndexed { i, r ->
            if (r.cancelled || i in lateTold) return@forEachIndexed
            val m = late(r)
            if (m >= LATE_MINUTES) found += Found(4, -m.toDouble(), Kind.LATE, "${r.label} ${hhmm(r.plannedDep)} runs $m min late")
        }
        val sorted = found.sortedWith(compareBy<Found>({ it.rank }, { it.order }))
        val top = sorted.firstOrNull() ?: return null
        return Warning(top.kind, top.title, sorted.drop(1).map { it.title })
    }

    /** The change from `a` onto `b`, when the delays made it too tight (one tight in the plan already isn't news). */
    fun tightTitle(a: Ride, b: Ride): String? {
        val arrive = a.plannedArr + late(a) * 60.0
        val leave = b.dep ?: b.plannedDep
        val room = (leave - arrive) / 60
        val planned = (b.plannedDep - a.plannedArr) / 60
        if (planned < b.need - 0.01 || room >= b.need - 0.01) return null
        val lead = if (late(a) > 0) "${a.label} +${late(a)}: " else ""
        val at = place(b.from)
        if (room < 1) return if (lead.isEmpty()) "No time to change in $at" else "${lead}no time to change in $at"
        val m = floor(room).toInt()
        return if (lead.isEmpty()) "Change in $at only $m min" else "${lead}change in $at only $m min"
    }

    /** The notification's body: the rest that's wrong, or what it checked. */
    fun body(w: Warning): String = if (w.also.isEmpty()) "Morning check of your trip to school." else "Also: " + w.also.joinToString(". ") + "."
}
