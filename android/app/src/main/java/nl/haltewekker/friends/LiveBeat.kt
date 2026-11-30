package nl.haltewekker.friends

import java.security.MessageDigest

/**
 * (0.10.19, iOS 0.42.23 `LiveBeat.swift`) Live links stay fresh while you stand still: on the ride's network tick (the
 * foreground service's own timer, fix or no fix), what goes out is the whole state at once when the trip changed in a
 * way the page shows at once (the stage, the leg, the vehicle, the platform, the delay), else every 45 s the whole
 * state when anything in it changed, or a small heartbeat (relay `/live/v1/beat`) when nothing did. Pure: plain values
 * only; both platforms check docs/live-heartbeat-vectors.json.
 */
object LiveBeat {
    /** Something goes out at least this often while a trip runs and a link is shared. */
    const val EVERY = 45.0
    /** Never within this of the last put or heartbeat (the relay takes one every 5 s). */
    const val MIN_GAP = 6.0
    /** The ride's network tick, at least this far apart (iOS `RideTick.every`). */
    const val TICK_EVERY = 30.0

    enum class Send(val word: String) { NONE("none"), PUT("put"), BEAT("beat") }

    /** The ride's network tick without a fix: a trip runs, something is shared, and the last tick is `TICK_EVERY` old. */
    fun tick(running: Boolean, sharing: Boolean, lastTick: Double?, now: Double): Boolean {
        if (!running || !sharing) return false
        if (lastTick == null) return true
        val gap = now - lastTick
        return gap < 0 || gap >= TICK_EVERY
    }

    /**
     * What goes to the relay: the whole state at once when `key` changed, and every `EVERY` seconds: the whole state if
     * anything in it changed (`body`), else a heartbeat. `lastSent`: the last put or heartbeat; `lastBody`: the last
     * put's (empty: not known, put again).
     */
    fun decide(sharing: Boolean, lastSent: Double?, lastKey: String, key: String, lastBody: String, body: String, now: Double): Send {
        if (!sharing) return Send.NONE
        if (lastSent == null) return Send.PUT
        val gap = now - lastSent
        if (gap < 0) return Send.PUT
        if (gap < MIN_GAP) return Send.NONE
        if (key != lastKey) return Send.PUT
        if (gap < EVERY) return Send.NONE
        return if (lastBody.isNotEmpty() && body == lastBody) Send.BEAT else Send.PUT
    }

    /** What changes the page at once: `LiveRules.key`, and the leg, when it leaves (to the minute), how late, and the
     *  platforms of the leg you're on. */
    fun key(s: LiveState): String {
        val i = s.leg ?: 0
        val l = s.legs?.getOrNull(i)
        val dep = s.dep?.let { Math.floor(it / 60).toLong() } ?: -1L
        return LiveRules.key(s) + "|${s.leg ?: -1}|$dep|${s.late ?: -1}|${l?.depPlatform ?: ""}|${l?.arrPlatform ?: ""}|${l?.late ?: -1}"
    }

    /** A fingerprint of the state without when it was written (SHA-256 of its JSON, 32 hex): the same body, the same page. */
    fun body(s: LiveState): String = try {
        val d = FriendJson.encode(LiveState.serializer(), s.copy(t = 0.0))
        Hex.encode(MessageDigest.getInstance("SHA-256").digest(d).copyOf(16))
    } catch (_: Exception) { "" }
}
