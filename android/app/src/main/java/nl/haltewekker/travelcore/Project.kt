package nl.haltewekker.travelcore

import nl.haltewekker.ride.RideBar

/**
 * TCProject (SPEC 3.6, 4.5, iOS `TC.Project`): each surface is one pure function of `(frame, now)`. Words come from the
 * existing word functions (`RideBar`, `OwnCalls`, `TrainRules`), so their vectors stay valid. Vectors:
 * docs/travel/tc-project-vectors.json. S1b: the dock ride row, the Live Activity (iOS; shared vectors) and the Android
 * ride notification.
 */
object Project {
    /**
     * The dock ride row: title, countdown (none while boarding or when it doesn't call at your stop), the next stop (not
     * while boarding), the detail line ("Next stop X" when it doesn't call at your stop; RideBar's "12 min · leg 1 of 2")
     * and the time it counts to (INV-01).
     */
    data class DockRide(val title: String, val countdown: RideBar.Countdown?, val next: String?, val detail: String, val arrival: Long?)

    fun dockRide(f: RideFrame, now: Double): DockRide {
        val boarding = f.phase == RidePhase.BOARDING
        val calling = f.to.calls != Calls.NO
        val a = f.arrival
        val cd = if (calling && !boarding) RideBar.countdown(a?.at?.toDouble(), f.metres?.toDouble(), now) else null
        val next = if (boarding) null else f.nextStop?.name
        val head = if (!calling) next?.let { "Next stop $it" } else null
        val detail = listOfNotNull(head, RideBar.detail(cd, f.legNo - 1, f.legCount).ifEmpty { null }).joinToString(" · ")
        return DockRide(f.dockTitle, cd, next, detail, a?.at)
    }

    /** The iOS Live Activity's leg fields (`state`, `progress()`, `lockExtras`); `changeText` the legacy one until S3a. */
    data class Activity(
        val legTitle: String,
        val stopName: String?,
        val legTo: Long?,
        val distanceText: String?,
        val progress: Double,
        val isTrain: Boolean,
        val nextStop: String?,
        val delay: Int?,
        val changeText: String?,
    )

    fun activity(f: RideFrame, now: Double, legacyChangeText: String?): Activity {
        val riding = f.phase == RidePhase.RIDING
        return Activity(
            legTitle = f.lockTitle,
            stopName = if (f.to.calls != Calls.NO) f.to.spoken else null,
            legTo = f.arrival?.at,
            distanceText = f.distanceText,
            progress = f.progress ?: 0.0,
            isTrain = f.vehicle.kind == "train",
            nextStop = if (riding) f.nextStop?.name else null,
            delay = if (riding) delay(f.arrival) else null,
            changeText = if (f.showChange) legacyChangeText else null,
        )
    }

    /**
     * The Android ride notification's leg fields: the title, the parts ("Next: X" while riding, and only with `next`;
     * the delay words; "last known HH:MM" when stale; "<distance> to go"; "there HH:MM"), the progress (0 when unknown)
     * and the chronometer. The host adds its own parts (door side, rings before, leg n of m, offline) around these.
     * `next`: the host's own rule for "Next:" (Android: only while asleep, as before S1b; the alarm's and the awake
     * notification leave it out).
     */
    data class Notification(val title: String, val parts: List<String>, val progress: Double, val chronometer: Long?) {
        val text: String get() = parts.joinToString(" · ")
    }

    fun notification(f: RideFrame, now: Double, next: Boolean = true): Notification {
        val a = f.arrival
        val parts = mutableListOf<String>()
        if (next && f.phase == RidePhase.RIDING) f.nextStop?.let { parts += "Next: ${it.name}" }
        delayWords(a)?.let { parts += it }
        if (a != null && a.stale && a.asOf != null) parts += "last known ${Num.hhmm(a.asOf.toDouble(), f.tz)}"
        f.distanceText?.let { parts += "$it to go" }
        if (a != null) parts += "there ${Num.hhmm(a.at.toDouble(), f.tz)}"
        return Notification(f.lockTitle, parts, f.progress ?: 0.0, a?.at)
    }

    /** The minutes late to show: only from live data, a last known live time or the stops it passed late (INV-06). */
    fun delay(a: TimeView?): Int? = a?.takeIf { it.source == Source.LIVE || it.source == Source.LAST_LIVE || it.source == Source.LATE }?.delayMin

    /** "3 min late", "2 min early", "on time" (live only). */
    fun delayWords(a: TimeView?): String? {
        val d = delay(a) ?: return null
        return when {
            d >= 1 -> "$d min late"
            d <= -1 -> "${-d} min early"
            a!!.source == Source.LIVE -> "on time"
            else -> null
        }
    }

    /** INV-01: the leg arrival each S1b surface shows, by surface (null: it shows none). */
    fun shown(f: RideFrame, now: Double): Map<String, Long?> = mapOf(
        "dockRide" to dockRide(f, now).arrival,
        "activity" to activity(f, now, null).legTo,
        "notification" to notification(f, now).chronometer,
    )
}
