package nl.haltewekker.travelcore

import nl.haltewekker.ride.RideBar

/**
 * TCProject (SPEC 3.6, 4.5, iOS `TC.Project`): each surface is one pure function of `(frame, now)`. Words come from the
 * existing word functions (`RideBar`, `OwnCalls`, `TrainRules`), so their vectors stay valid. Vectors:
 * docs/travel/tc-project-vectors.json. S1b: the dock ride row, the Live Activity (iOS; shared vectors) and the Android
 * ride notification. S1c: the ride hero, the current leg's tab, the live-bus sheet (iOS; shared vectors), friends and
 * the live link.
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

    /** S1c: what the ride hero, the current leg's tab and the live-bus sheet print: the time, its label and the kicker. */
    data class Hero(val arrival: Long?, val label: String?, val kicker: String?)

    /** S1c: the ride screen's hero: the frame's arrival, its label (4.2) and the kicker (null before a vehicle is known). */
    fun rideHero(f: RideFrame, now: Double): Hero = Hero(f.arrival?.at, f.arrival?.label, f.kicker)

    /** S1c: the current leg's tab (the same time, label and kicker as the hero). */
    fun tab(f: RideFrame, now: Double): Hero = rideHero(f, now)

    /** S1c: the vehicle a live-bus sheet shows, with its own printed time (`at`), and whether that time is live. */
    data class Sheet(val key: String, val at: Long? = null, val live: Boolean = false, val delayMin: Int? = null)

    /**
     * S1c (live-11): the live-bus sheet. The ride's own vehicle: the frame's time, label and kicker. Another vehicle: its
     * own printed time with the 4.2 label of `live` when that time is live, else of `timetable` ("on time" only live).
     */
    fun bus(f: RideFrame, now: Double, sheet: Sheet): Hero {
        if (sheet.key == f.vehicle.key) return rideHero(f, now)
        val source = if (sheet.live) Source.LIVE else Source.TIMETABLE
        return Hero(sheet.at, Time.label(source, if (sheet.live) sheet.delayMin else 0), null)
    }

    /**
     * S1c: the current leg for friends and the live link: where it ends (short), when, and how late (4.5). `pageLate`:
     * what the live link's page gets (iOS `Share.pageLate`; the page says "on time" at 0 and shows no "early").
     */
    data class Leg(val to: String?, val eta: Long?, val late: Int?, val pageLate: Int? = null)

    /**
     * S1c (K12, INV-01, INV-06): `to` the target's short name (null when it doesn't call there), `eta` the frame's
     * arrival, `late` its delay only from a live time, or a last live time or the stops passed late when not 0.
     */
    fun friends(f: RideFrame): Leg {
        val late = late(f.arrival)
        return Leg(if (f.notCalling) null else f.to.short, f.arrival?.at, late, pageLate(late, f.arrival?.source == Source.LIVE))
    }

    /** S1c: the live link's current leg (the same as friends; S3a adds the change and later legs). */
    fun liveLink(f: RideFrame): Leg = friends(f)

    /** The minutes late friends and the live link send: 0 only for a live time; else only a real delay (4.5). */
    fun late(a: TimeView?): Int? = when {
        a == null -> null
        a.source == Source.LIVE -> a.delayMin
        (a.source == Source.LAST_LIVE || a.source == Source.LATE) && a.delayMin != null && a.delayMin != 0 -> a.delayMin
        else -> null
    }

    /**
     * The live link page's minutes (iOS `pageLate`): 1 or more as they are (at most 600); 0 ("on time") only from a live
     * time at or before its timetable; else null (the page shows nothing: never "on time" from a timetable, a last live
     * or a late time at 0, nor from an early one that isn't live).
     */
    fun pageLate(late: Int?, live: Boolean): Int? {
        val l = late ?: return null
        if (l >= 1) return minOf(600, l)
        return if (live) 0 else null
    }

    /** INV-01: the leg arrival each surface shows, by surface (null: it shows none). S1b: dock, LA, notification; S1c: hero, tab, friends, live link. */
    fun shown(f: RideFrame, now: Double): Map<String, Long?> = mapOf(
        "dockRide" to dockRide(f, now).arrival,
        "activity" to activity(f, now, null).legTo,
        "notification" to notification(f, now).chronometer,
        "rideHero" to rideHero(f, now).arrival,
        "tab" to tab(f, now).arrival,
        "friends" to friends(f).eta,
        "liveLink" to liveLink(f).eta,
    )
}
