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

    // ------------------------------------------------------------------ S3a: the next ride and the trip end (SPEC 4.8, 4.9)

    /** The next ride every surface shows (INV-13): dep, label and arr only while pending; a missed ride has words. */
    data class Next(val key: String, val line: String, val kind: String, val name: String, val from: String?, val dep: Long?,
                    val label: String?, val arr: Long?, val call: String, val words: String?)

    fun next(f: Frame): Next? {
        val c = f.change ?: return null
        if (!c.showChange) return null
        val r = c.ride
        // S3b: counted down for pending and tight only; the other calls say what they are (a missed, cancelled, maybe,
        // look-out or made ride is never "N min to change")
        val counted = c.call in Change.COUNTED
        val dep = if (counted) r.dep else null
        return Next(r.key, r.line, r.kind, r.name, r.from, dep?.at, dep?.label, if (counted) r.arr?.at else null, c.call,
            if (counted) null else Change.words(c))
    }

    /** "Then bus 9 at 16:01 from Stop B" for a pending next ride with a departure. */
    fun nextText(f: Frame): String? {
        val n = next(f) ?: return null
        val dep = n.dep ?: return null
        if (n.call !in Change.COUNTED) return null
        val tz = f.change?.tz ?: 3600
        return "Then ${n.name} at ${Num.hhmm(dep.toDouble(), tz)}" + (n.from?.let { " from $it" } ?: "")
    }

    /** The change section's words: the host's own while pending, the core's when missed; S1b's rule without a change. */
    fun changeText(f: Frame, legacy: String?): String? {
        if (f.change == null) return legacy.takeIf { f.ride?.showChange == true }
        val n = next(f) ?: return null
        return n.words ?: legacy
    }

    data class ActivityS3a(val nextText: String?, val changeText: String?, val changeLeaves: Long?, val arrival: Long?)

    fun activityS3a(f: Frame, now: Double, legacyChangeText: String?): ActivityS3a {
        val n = next(f)
        return ActivityS3a(nextText(f), changeText(f, legacyChangeText), n?.takeIf { it.call in Change.COUNTED }?.dep, f.trip?.end?.at)
    }

    data class NotificationS3a(val change: String?, val end: Long?)

    fun notificationS3a(f: Frame, now: Double, legacyChangeLine: String?): NotificationS3a =
        NotificationS3a(changeText(f, legacyChangeLine), f.trip?.doorEnd)

    /** Friends, the live link and the tabs at a change: the next ride's departure (pending only) and the door end. */
    data class End(val dep: Long?, val end: Long?)
    data class LegsS3a(val friends: End, val liveLink: End, val tabs: End)

    fun legsS3a(f: Frame): LegsS3a {
        val e = End(next(f)?.takeIf { it.call in Change.COUNTED }?.dep, f.trip?.doorEnd)
        return LegsS3a(e, e, e)
    }

    /** INV-13's surfaces: each one's (key, dep) as these projections make them. */
    data class Shown13(val key: String?, val dep: Long?)

    fun shown13(f: Frame): Map<String, Shown13> {
        val k = next(f)?.key
        val a = activityS3a(f, f.t.toDouble(), null)
        val l = legsS3a(f)
        return linkedMapOf("tab" to Shown13(k, l.tabs.dep), "activity" to Shown13(k, a.changeLeaves), "notification" to Shown13(k, a.changeLeaves),
            "friends" to Shown13(k, l.friends.dep), "liveLink" to Shown13(k, l.liveLink.dep))
    }

    /** INV-36's surfaces: activity the station end; notification, friends, live link and tabs the door end. */
    fun shown36(f: Frame): Map<String, Long?> {
        val a = activityS3a(f, f.t.toDouble(), null)
        val l = legsS3a(f)
        return linkedMapOf("activity" to a.arrival, "notification" to notificationS3a(f, f.t.toDouble(), null).end,
            "friends" to l.friends.end, "liveLink" to l.liveLink.end, "tabs" to l.tabs.end)
    }
    // ---------------------------------------------------------------- S6b: the leave clock's surfaces and the resume rule

    /** (S6b) The widget's docked entry (Android NextLeaveWidget prefs): the docked trip's one leave clock. */
    data class Widget(val tripKey: String, val leaveAt: Long, val leaveWords: String, val departure: TimeView?)

    /** {tripKey, leaveAt, leaveWords, departure} of frame.dock while a trip is docked with a leave clock, else null. */
    fun widget(f: Frame): Widget? {
        val d = f.dock ?: return null
        val k = d.tripKey ?: return null
        val la = d.leaveAt ?: return null
        return Widget(k, la, d.leaveWords ?: "", d.departure)
    }

    /** (S6b, iOS GoPace.planWait's leaveIn, SPEC 3.5) dock.leaveAt - t, or null without a leave clock. */
    fun planWait(f: Frame): Long? = f.dock?.leaveAt?.let { it - f.t }

    /** (S6b) Beyond this many metres from the ended leg's first stop you were on your way (`resume`). */
    const val FAR_FROM_BOARD = 500L

    /**
     * (S6b, logs-13) Whether the ended leg may offer "Continue your trip": it had a confirmed vehicle (known, how gps or
     * live, as S1u's `Ride.CONFIRMED`: never a hand pick), or you were more than 500 m from its first stop. Null without
     * a ride frame (the host offers nothing).
     */
    fun resume(r: RideFrame?): Boolean? {
        if (r == null) return null
        val confirmed = r.known && r.vehicle.how in Ride.CONFIRMED
        val far = (r.fromBoardM ?: return confirmed) > FAR_FROM_BOARD
        return confirmed || far
    }
}
