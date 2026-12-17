package nl.haltewekker.core

/**
 * (0.23.2, power P3 2.8: and-ui-L8, and-ui-L9; DECISIONS D3) The lively bits calm down: an animation that looped forever
 * plays a few seconds (or one cycle) when it appears or its state changes, then stays still; with animations off
 * (Settings › Accessibility › Remove animations) it never moves. The still state says the same thing (the walker stands
 * or walks by its figure, the ready ring stays drawn, a loading row stays grey). Android only (iOS has its own).
 */
object CalmMotion {
    /** The dock walker's step bob: 5 steps of 0.6 s (3 s). */
    const val BOB_STEPS = 5
    /** The dock's ready ring: 2 breaths of 1.6 s (3.2 s), then a still ring. */
    const val BREATHS = 2
    /** The blue "you" dot on the here line: 3 bobs of 1.2 s (3.6 s). */
    const val HERE_BOBS = 3
    /** Loading rows and bars: 3 pulses (about 5 s), then still. */
    const val SKELETON_PULSES = 3
    /** The music level meter: 6 s after the song shows, then its resting bars. */
    const val MUSIC_FOR = 6.0
    /** Map views draw at most this many frames a second (a glide at 30 fps). */
    const val MAP_FPS = 30
    /** The home map's dots move on by their times every 5 s (P2: 3 s); the vehicles are asked every 30 s, as before. */
    const val MOVE_ON_EVERY = 5.0
    const val ASK_EVERY = 30.0

    /** Whether something that started `since` s ago still moves for a run of `runFor` s (never with animations off). */
    fun moves(reduce: Boolean, since: Double, runFor: Double): Boolean = !reduce && since.isFinite() && since >= 0 && since < runFor

    /** The home map's step `k` (one every [MOVE_ON_EVERY]) asks for the vehicles (else it moves them on). */
    fun asks(k: Int): Boolean = k % (ASK_EVERY / MOVE_ON_EVERY).toInt() == 0
}
