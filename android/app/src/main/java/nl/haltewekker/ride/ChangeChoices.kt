package nl.haltewekker.ride

import kotlinx.serialization.Serializable
import nl.haltewekker.core.Geo
import nl.haltewekker.core.GeoPoint
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * (0.13.1, iOS 0.46.1 `ChangeChoices`) At a change: every bus from the station's stops (all its stop letters) that gets
 * you to the next leg's stop, ranked by when it gets there, live, with the walk to its own stop letter counted; and a
 * quiet "Faster:" when another one gets there clearly sooner than the planned one and can still be made.
 *
 * Field, 2026-12-01 18:53, 's-Hertogenbosch, going home to Veghel: the change only ever looked at the planned line (the
 * 306, 21 min late) and the planner's own ways (which leave out a way another beats), so the 158 from stop D never
 * showed. It gets to Veghel, Busstation at 19:46 (46 min round by Berlicum), the late 306 at 19:40: listed now, not
 * offered. Plain values (seconds since 1970, metres); `docs/change-choices-vectors.json` holds the cases both check.
 */
object ChangeChoices {
    const val GAIN = 300.0
    const val SPARE = 60.0
    const val RADIUS = 300.0
    const val DETOUR = 1.25
    const val WALK_SPEED = 1.25

    @Serializable
    data class Option(
        val tripId: String,
        val line: String,
        val letter: String,
        val stop: String,
        val departure: Double,
        val scheduled: Double,
        val live: Boolean,
        val cancelled: Boolean,
        val arrival: Double,
        val walk: Double,
        val isTrain: Boolean = false,
        val stopId: String = "",
        val lat: Double? = null,
        val lon: Double? = null,
        val headsign: String = "",
        /** Its trip starts at this stop: a delay here, before it has left, is only a prediction. */
        val origin: Boolean = false,
        /** (travel S3b, INV-18) the core's choices: you make it only at a run ("Yours · run"). */
        val run: Boolean = false,
    ) {
        val delayMinutes: Int get() = if (live) ((departure - scheduled) / 60).roundToInt() else 0
    }

    data class Call(val stopId: String, val lat: Double, val lon: Double, val arrival: Double?)

    data class Faster(val option: Option, val sooner: Int)

    /** When a departure gets to the next leg's stop: the first next stop that is one of `ids` or within `RADIUS` of `dest`. */
    fun reach(calls: List<Call>, ids: List<String>, dest: GeoPoint): Double? {
        val wanted = ids.toSet()
        for (c in calls) {
            val a = c.arrival ?: continue
            if (c.stopId in wanted) return a
            if (Geo.metres(GeoPoint(c.lat, c.lon), dest) <= RADIUS) return a
        }
        return null
    }

    /** Seconds to walk `metres` as the crow flies at `speed` m/s (0 or less: `WALK_SPEED`), whole minutes, one at least. */
    fun walkSeconds(metres: Double, speed: Double): Double {
        val v = if (speed > 0) speed else WALK_SPEED
        val s = max(0.0, metres) * DETOUR / v
        return max(1.0, ceil(s / 60)) * 60
    }

    /** The ones you can still walk to, each trip once (the first), earliest there first, then the one leaving first. */
    fun rank(options: List<Option>, now: Double): List<Option> {
        val seen = HashSet<String>()
        return options.filter { !it.cancelled && it.departure >= now + it.walk && seen.add(it.tripId) }
            .sortedWith(compareBy<Option>({ it.arrival }, { it.departure }))
    }

    /**
     * The one to offer: at least `GAIN` sooner there than the planned one (as listed, else `plannedArrival`), walkable
     * with `SPARE`. A delay of the planned one at the stop its trip starts from is only predicted (field, 1 December: the
     * 306 "+21" left at 18:59): it's compared by its timetable then.
     */
    fun faster(options: List<Option>, planned: String, plannedArrival: Double? = null, now: Double): Faster? {
        val listed = options.firstOrNull { it.tripId == planned && !it.cancelled }
        val p = (if (listed != null && listed.origin && listed.departure > listed.scheduled) listed.arrival - (listed.departure - listed.scheduled)
            else listed?.arrival ?: plannedArrival) ?: return null
        val b = rank(options, now).firstOrNull { it.tripId != planned && it.departure >= now + it.walk + SPARE && it.arrival <= p - GAIN } ?: return null
        return Faster(b, ((p - b.arrival) / 60).roundToInt())
    }

    /** "stop D", "Perron 2", or the stop's name. */
    fun fromWords(letter: String, stop: String): String {
        val l = letter.trim()
        if (l.isEmpty()) return stop
        return if (l.length <= 3 && l.all { it.isLetterOrDigit() }) "stop $l" else l
    }

    /** "Faster: 158 at 19:00 from stop D, home 19:46" */
    fun text(line: String, letter: String, stop: String, departure: String, dest: String, arrival: String): String =
        "Faster: $line at $departure from ${fromWords(letter, stop)}, $dest $arrival"
}
