package nl.haltewekker.ride

/**
 * How long each kind of notification stays before the app takes it off (iOS 0.24.2 `NoticeExpiry`). Android can time
 * a notification out by itself (`setTimeoutAfter`), so each is posted with its time; the sweep at each wake-up (the app,
 * a background plan) takes off the ones a reboot or an old version left. Kinds by their tag's start. The ride's own
 * notification and the alarms are never taken off here, and an unknown tag stays.
 */
object NoticeExpiry {
    /** (0.10.20, iOS 0.42.25) One tag per kind: the newest replaces the one before (no stack of them). */
    const val GO_BOARD = "goboard"

    private val rules: List<Pair<String, Double>> = listOf(
        "trip-ended" to 10.0,
        // (0.10.20, iOS 0.42.25) "started by itself", "you're on it": 2 minutes, the ride's own notification carries it
        "goboard" to 2.0,
        "stayon-" to 10.0,
        "autostart-ask" to 10.0,
        "autostart" to 2.0,       // "your trip started by itself", "looking for your bus"
        "arrived-" to 10.0,        // "You're at …"
        "resume-" to 30.0,         // "Continue your trip"
        "wake-missed" to 90.0,     // the school alarm wasn't stopped: leave by …
        "school-" to 12 * 60.0,    // "School alarm tomorrow 07:10", "moved to …"
        "ready-" to 10.0,          // (A8, iOS 0.39) the quiet "Get ready" one stop before yours
        "wrongbus-" to 20.0,       // (A7, iOS 0.39.1) "You're on the 154 to Schijndel, not your 306"
        "otherbus-" to 10.0,       // (A7, iOS 0.39.1) "That's the 154 to Schijndel — not yours"
        "heads-up-" to 10.0,       // (A7, iOS 0.37.1) the quiet wake-up while you used your phone
        "platform-" to 20.0,       // (0.10.1) a platform change or cancelled train: the train has left by then
        "livemsg-" to 60.0,        // (0.10.1) a message from someone with your live link
        "busy-" to 60.0,           // (0.10.20, iOS 0.42.25) "Was it full?": an hour to answer it
    ).sortedByDescending { it.first.length }

    /** Minutes a notification with this tag stays; null: until you clear it. */
    fun minutes(tag: String?): Double? {
        val t = tag ?: return null
        return rules.firstOrNull { t.startsWith(it.first) }?.second
    }

    /** (0.10.20, iOS 0.42.25) What happened on the ride that makes some of its notices old. */
    enum class Moment { LEG_STARTED, RIDE_ENDED, STOP_PASSED }

    /**
     * The tag prefixes to take off at `m` (iOS `clearedOn`). Never the alarm, its backup, a platform change or
     * cancellation, "Was it full?", a missed change.
     */
    fun clearedOn(m: Moment): List<String> {
        val boarding = listOf("goboard", "autostart", "samebus", "otherbus-")
        return when (m) {
            Moment.STOP_PASSED -> boarding
            Moment.LEG_STARTED -> boarding + listOf("arrived-", "ready-", "wrongbus-")
            Moment.RIDE_ENDED -> boarding + listOf("ready-", "wrongbus-")
        }
    }

    /** Never taken off by the sweep or a moment. */
    fun never(tag: String?): Boolean = tag == null || tag == WristNotice.ALARM_ID || tag == WristNotice.AGAIN_ID || tag.startsWith("alarm") || tag == "backup"

    /** Of `tags`, the ones to take off at `m`. */
    fun dueOn(tags: List<String?>, m: Moment): List<String> {
        val p = clearedOn(m)
        return tags.filterNotNull().filter { t -> !never(t) && p.any { t.startsWith(it) } }
    }

    /** The posted notifications to take off now: (tag, posted at, seconds since 1970). */
    fun due(posted: List<Pair<String?, Double>>, now: Double): List<String> =
        posted.mapNotNull { (tag, at) -> val m = minutes(tag) ?: return@mapNotNull null; if (now - at >= m * 60) tag else null }
}

/** The ride made smaller (iOS 0.26.1 `RideBar`): the bar over the home while a trip runs. Plain, tested. */
object RideBar {
    enum class Wake { FINDING, SLEEPING, AWAKE, ALARM }

    fun wake(phase: Phase, vehicleKnown: Boolean): Wake = when {
        phase == Phase.ALARM -> Wake.ALARM
        phase == Phase.AWAKE || phase == Phase.FINISHED -> Wake.AWAKE
        !vehicleKnown -> Wake.FINDING
        else -> Wake.SLEEPING
    }

    fun wakeText(w: Wake, ringAtStop: Boolean): String = when (w) {
        Wake.ALARM -> "Wake up"
        Wake.FINDING -> "Finding your bus or train"
        Wake.SLEEPING -> "Wakes you before your stop"
        Wake.AWAKE -> if (ringAtStop) "You're awake · a chime there" else "You're awake"
    }

    /** "Bus 305 to Uden", or "To Uden" before it knows which one. */
    fun title(vehicle: String?, to: String): String {
        if (vehicle.isNullOrEmpty()) return if (to.isEmpty()) "Your trip" else "To $to"
        return if (to.isEmpty()) vehicle else "$vehicle to $to"
    }

    data class Countdown(val value: String, val unit: String)

    /** The minutes to your stop while its time is known (and not more than two minutes past); else the distance. */
    fun countdown(eta: Double?, metres: Double?, now: Double): Countdown? {
        // (0.21.23, iOS 0.54.21) never 0 min: near the stop (or no distance) "Arriving", further out at least 1 min
        if (eta != null && eta > now - 120) {
            var m = maxOf(0, Math.round((eta - now) / 60).toInt())
            if (m == 0) { if (metres != null && metres > RideEta.ARRIVING_METRES) m = 1 else return Countdown("Arriving", "") }
            return Countdown("$m", "min")
        }
        val d = metres ?: return null
        if (!d.isFinite()) return null
        if (d < 1000) return Countdown("${maxOf(0, Math.round(d / 10).toInt() * 10)}", "m")
        return Countdown(String.format(java.util.Locale.ROOT, "%.1f", d / 1000), "km")
    }

    /** "12 min · leg 1 of 2". */
    fun detail(countdown: Countdown?, index: Int, legs: Int): String =
        listOfNotNull(countdown?.let { if (it.unit.isEmpty()) it.value else "${it.value} ${it.unit}" }, if (legs > 1) "leg ${index + 1} of $legs" else null).joinToString(" · ")

    /** Made smaller holds for this trip only while it doesn't ring: the alarm opens it full again. */
    fun keepsSmall(small: Boolean, rideOn: Boolean, alarm: Boolean): Boolean = small && rideOn && !alarm
}
