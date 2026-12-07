package nl.haltewekker.travel

import kotlin.math.max

/**
 * (0.21.17, iOS 0.54.15 `DockDetent.swift`) The T2 chosen trip page at each height of the open dock (field: half open,
 * the page was laid out for all the way up, its button below the edge). Half is the same page made small: the ring
 * scaled down by the golden ratio (170 / 1.618) beside the times and the lines, and the one button. The rest comes in as
 * the room allows (dragged up, a tall phone): keep looking with the screen off by the button, then the other times, then
 * the steps. At the stop the trip line with you (H3) is always on the page (it scrolls when there's no room); the train
 * notices always are. Heights are the page's own estimates in dp: plain values, tested against
 * docs/dock-detent-vectors.json (iOS checks the same).
 */
object DockDetent {
    enum class Button(val raw: String) { GREEN("green"), WAIT("wait"), NONE("none");
        companion object { fun of(raw: String?) = entries.firstOrNull { it.raw == raw } ?: GREEN } }

    data class Input(val detent: String, val height: Double, val largeText: Boolean = false, val here: Boolean = false,
                     val times: Boolean = false, val button: Button = Button.GREEN, val look: Boolean = false,
                     val standing: Boolean = false)

    data class Fit(val header: Boolean, val row: Boolean, val ring: Double, val waitInline: Boolean, val lookPinned: Boolean,
                   val here: Boolean, val times: Boolean, val steps: Boolean, val details: Boolean)

    const val RING_COMPACT = 105.0          // 170 / 1.618
    const val RING_COMPACT_LARGE = 88.0
    const val LARGE_TEXT_SCALE = 1.3
    const val HEADER = 48.0
    const val HERO_ROW_PAD = 20.0
    const val HERO_ROW_WORDS = 86.0
    const val TIMES = 56.0
    const val STEPS = 64.0
    const val HERE_LINE = 132.0
    const val CTA = 54.0
    const val PLAIN = 44.0
    const val GAP = 6.0
    const val BOTTOM_PAD = 14.0
    const val QUESTION = 24.0

    fun fit(i: Input): Fit {
        if (i.detent == "large") return Fit(header = true, row = false, ring = ChosenTrip.ringSize(i.largeText), waitInline = false,
            lookPinned = i.look, here = i.here, times = i.times, steps = true, details = true)
        val s = if (i.largeText) LARGE_TEXT_SCALE else 1.0
        val ring = if (i.largeText) RING_COMPACT_LARGE else RING_COMPACT
        val hero = max(ring, HERO_ROW_WORDS * s) + HERO_ROW_PAD
        var base = BOTTOM_PAD
        val wait = !i.standing && i.button == Button.WAIT
        when {
            i.standing -> base += QUESTION * s + CTA + GAP + PLAIN
            i.button == Button.GREEN -> base += CTA
            wait -> base += CTA + GAP + PLAIN
        }
        var rest = i.height - hero - base
        var inline = false
        if (wait && rest < 0) { inline = true; rest += CTA + GAP }
        val look = i.look && rest >= GAP + PLAIN * s
        if (look) rest -= GAP + PLAIN * s
        if (i.here) rest -= HERE_LINE * s
        val times = i.times && rest >= TIMES * s
        if (times) rest -= TIMES * s
        val steps = rest >= STEPS * s
        return Fit(header = false, row = true, ring = ring, waitInline = inline, lookPinned = look, here = i.here, times = times,
            steps = steps, details = true)
    }
}
