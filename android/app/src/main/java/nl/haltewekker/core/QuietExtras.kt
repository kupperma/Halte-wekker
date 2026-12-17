package nl.haltewekker.core

/**
 * (0.23.2, power P3 2.7: and-net-L14, and-net-L21, and-ui-L9; iOS ios-net-L14; DECISIONS D1) Battery Saver (Android) and
 * Low Power Mode (iOS) quiet the extras on a fixed list ([What]), and only while no trip is docked, starting or riding.
 * Nothing that feeds the dock, boarding, the ride, the alarm or the ride notification is on the list ([NEVER]); those
 * never read [quiet]. docs/power-wave2-vectors.json `quietExtras`.
 */
object QuietExtras {
    const val WIDGET_MOST = 30 * 60.0
    const val FRIENDS_FACTOR = 2.0

    /** The whole list, in the shared order. */
    enum class What(val key: String) { WIDGETS("widgets"), FRIENDS("friends"), MUSIC("music"), MAP_DOTS("mapDots") }

    /** Never slowed by Battery Saver here. */
    val NEVER = listOf("dock", "boarding", "ride", "alarm", "rideNotification", "watch", "regionLook", "tripUpdates", "schoolAlarm")

    /** Quiet: Battery Saver on and no trip docked (a docked trip or a watch), starting (a look after leaving a place, a
     *  trip starting) or riding. */
    fun quiet(saver: Boolean, docked: Boolean, starting: Boolean, riding: Boolean): Boolean = saver && !docked && !starting && !riding

    /** A widget's network reload: no sooner than 30 minutes while quiet. */
    fun widgetReload(quiet: Boolean, reload: Double): Double = if (quiet) maxOf(reload, WIDGET_MOST) else reload

    /** Friends polling (the Friends screen, the chat): half speed while quiet. */
    fun friendsEvery(quiet: Boolean, every: Double): Double = if (quiet) every * FRIENDS_FACTOR else every

    /** Music lookups: off with the screen off while quiet. */
    fun musicLooks(quiet: Boolean, screenOn: Boolean): Boolean = !(quiet && !screenOn)

    /** The map's live vehicle dots: only while the map is on screen while quiet. */
    fun mapDots(quiet: Boolean, mapShown: Boolean): Boolean = !quiet || mapShown
}
