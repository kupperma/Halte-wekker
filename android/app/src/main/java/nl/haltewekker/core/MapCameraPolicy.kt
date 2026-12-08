package nl.haltewekker.core

/**
 * (0.21.25, iOS 0.54.23 `MapCameraPolicy.swift`) Who may move the home map's camera, and when. Field, 8 Dec 2026 (iOS
 * 0.54.22, Breda): results jumped twice as they loaded, and back on the home the map stayed at the plan's zoom. One rule
 * for every automatic move: the route framed once when it is known, again only for a pick by hand; a hand on the map
 * stops every automatic move until recenter; inset changes move the camera only while it follows you; leaving: follow-me
 * at street zoom if it followed you, else the camera you had. Plain values, tested in `MapCameraPolicyTest` against
 * docs/map-camera-vectors.json.
 */
object MapCameraPolicy {
    enum class Mode(val raw: String) { HOME("home"), FOLLOWING("following"), RESULTS("results"), PLAN("plan") }
    enum class Event(val raw: String) {
        ENTER("enter"), LEAVE("leave"), GESTURE("gesture"), INSET_CHANGED("insetChanged"), ROUTE_ARRIVED("routeArrived"),
        PICK_CHANGED("pickChanged"), RECENTER("recenter"), FIX("fix")
    }
    enum class Action(val raw: String) {
        NONE("none"), SAVE("save"), FRAME("frame"), RESTORE("restore"), FOLLOW_STREET("followStreet"), FOLLOW("follow"),
        STOP_FOLLOWING("stopFollowing")
    }

    data class Input(val mode: Mode, val event: Event, val gestured: Boolean = false, val framed: Boolean = false,
                     val hadPrevious: Boolean = false, val previousFollowing: Boolean = false)
    data class Output(val action: Action, val gestured: Boolean, val framed: Boolean)

    fun decide(i: Input): Output {
        val away = i.mode == Mode.RESULTS || i.mode == Mode.PLAN
        return when (i.event) {
            Event.ENTER -> Output(Action.SAVE, false, false)
            Event.ROUTE_ARRIVED -> if (!away || i.framed || i.gestured) Output(Action.NONE, i.gestured, i.framed) else Output(Action.FRAME, false, true)
            Event.PICK_CHANGED -> if (!away) Output(Action.NONE, i.gestured, i.framed) else Output(Action.FRAME, false, true)
            Event.GESTURE -> Output(if (i.mode == Mode.FOLLOWING) Action.STOP_FOLLOWING else Action.NONE, true, i.framed)
            Event.INSET_CHANGED, Event.FIX -> Output(if (i.mode == Mode.FOLLOWING) Action.FOLLOW else Action.NONE, i.gestured, i.framed)
            Event.RECENTER -> Output(Action.FOLLOW_STREET, false, i.framed)
            Event.LEAVE -> Output(if (i.previousFollowing) Action.FOLLOW_STREET else if (i.hadPrevious) Action.RESTORE else Action.NONE, false, false)
        }
    }

    const val STREET_MIN = 250.0
    const val STREET_MAX = 4000.0
    const val STREET_DEFAULT = 1400.0
    fun streetDistance(previous: Double?): Double =
        if (previous == null || !previous.isFinite() || previous <= 0) STREET_DEFAULT else previous.coerceIn(STREET_MIN, STREET_MAX)

    const val STREET_ZOOM_MIN = 13.0
    const val STREET_ZOOM_MAX = 17.5
    const val STREET_ZOOM_DEFAULT = 14.5
    fun streetZoom(previous: Double?): Double =
        if (previous == null || !previous.isFinite() || previous <= 0) STREET_ZOOM_DEFAULT else previous.coerceIn(STREET_ZOOM_MIN, STREET_ZOOM_MAX)

    /** s: inset changes settle this long before they count. */
    const val INSET_DEBOUNCE = 0.3
    /** s: after the way back's fly, follow-me takes over. */
    const val HAND_OVER = 0.7
    /** s: the same camera line at most this often in the field log; a different one at once. */
    const val LOG_EVERY = 10.0

    fun logDue(key: String, lastKey: String?, lastAt: Double?, now: Double): Boolean =
        lastKey == null || lastAt == null || lastKey != key || now - lastAt >= LOG_EVERY

    fun logLine(who: String, why: String, action: Action): String = "map camera · $who · $why · ${action.raw}"

    private var last: Pair<String, Double>? = null

    /** The line in the field log, throttled (`logDue`). */
    fun log(who: String, why: String, action: Action, now: Double = System.currentTimeMillis() / 1000.0) {
        val key = "$who|$why|${action.raw}"
        synchronized(this) {
            if (!logDue(key, last?.first, last?.second, now)) return
            last = key to now
        }
        nl.haltewekker.logs.FieldLog.match(logLine(who, why, action))
    }
}
