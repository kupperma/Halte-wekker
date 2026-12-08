package nl.haltewekker.ride

/**
 * (0.21.23, iOS 0.54.21 `ArrivalAlert`) How loud the wake-up before your stop is, by whether you're clearly awake,
 * against docs/arrival-alert-vectors.json (iOS checks the same vectors).
 *
 * - App in front: no alarm sound; a strong haptic and a card in the app, "Get off at … · next stop", Got it.
 * - The screen on and unlocked, the app behind: a notification with its normal sound and vibration, not the alarm.
 * - Locked or the screen off: the full alarm as before. Never weaker when you might be asleep.
 * - A gentle one not acknowledged within `ESCALATE_AFTER`, or by the final distance (when it began further out), or
 *   the phone locked meanwhile: the full alarm as usual.
 * - Once acknowledged, nothing rings again for that stop. "Just a notification when I'm on my phone" off: always full.
 */
object ArrivalAlert {
    enum class Screen(val raw: String) { FOREGROUND("foreground"), UNLOCKED("unlocked"), LOCKED("locked") }

    enum class Level(val raw: String, val title: String) {
        NONE("none", "none"), IN_APP("inApp", "in app"), NOTIFY("notify", "notification"), FULL("full", "full alarm");
        val gentle: Boolean get() = this == IN_APP || this == NOTIFY
    }

    const val ESCALATE_AFTER = 60.0
    const val FINAL_METRES = 450.0
    const val GOT_IT = "Got it"

    data class Input(
        val screen: Screen,
        val gentleWhenAwake: Boolean,
        val acked: Boolean,
        val current: Level = Level.NONE,
        val since: Double? = null,
        val metres: Double? = null,
        val startedMetres: Double? = null,
    )

    fun decide(i: Input): Level {
        if (i.acked) return Level.NONE
        if (i.current == Level.FULL || !i.gentleWhenAwake || i.screen == Screen.LOCKED) return Level.FULL
        if (i.current.gentle) {
            if (i.since != null && i.since >= ESCALATE_AFTER) return Level.FULL
            if (i.metres != null && i.metres <= FINAL_METRES && (i.startedMetres ?: Double.POSITIVE_INFINITY) > FINAL_METRES) return Level.FULL
        }
        val want = if (i.screen == Screen.FOREGROUND) Level.IN_APP else Level.NOTIFY
        return if (want.ordinal > i.current.ordinal) want else i.current
    }

    fun why(i: Input, level: Level): String {
        if (level == Level.NONE) return "alert · acknowledged: nothing rings again for this stop"
        if (level == Level.FULL && i.current.gentle) {
            if (i.screen == Screen.LOCKED) return "alert · full alarm: locked before it was acknowledged"
            if (i.since != null && i.since >= ESCALATE_AFTER) return "alert · full alarm: not acknowledged in ${ESCALATE_AFTER.toInt()} s"
            return "alert · full alarm: not acknowledged by ${FINAL_METRES.toInt()} m"
        }
        if (level == Level.FULL && i.current != Level.FULL && !i.gentleWhenAwake) return "alert · full alarm (always: setting off)"
        return "alert · ${level.title} (${i.screen.raw})"
    }

    fun stopKey(lat: Double, lon: Double): String = String.format(java.util.Locale.ROOT, "%.3f,%.3f", lat, lon)

    fun cardTitle(stop: String): String = "Get off at $stop · next stop"
}
