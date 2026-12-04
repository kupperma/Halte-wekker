package nl.haltewekker.travel

import kotlin.math.roundToInt

/**
 * (0.21.3, iOS 0.54.3 `FarStart`) Field: "I'm on it" with no bus or train found, far from the stop (f925c2b0 on 0.19.1,
 * our own install at 19.5 km), started a ride that rang for nothing. A start by hand with no vehicle it knows you're
 * on, more than `FAR` from the ride's first stop, asks first: "Start anyway" or "Not now". The BoardAsk flow (a bus near
 * you, the one you picked from the list) and going on with a trip don't ask. Plain values, tested in `FarStartTest`.
 */
object FarStart {
    const val FAR = 1000.0
    const val YES = "Start anyway"
    const val NO = "Not now"

    /** Ask first: no vehicle known, not said already, its stop known to be more than `FAR` from you. */
    fun asks(stopMetres: Double?, vehicleKnown: Boolean, sure: Boolean): Boolean =
        !sure && !vehicleKnown && stopMetres != null && stopMetres.isFinite() && stopMetres > FAR

    /** "19.5 km": tenths below 10 km, whole km above. */
    fun km(m: Double): String {
        val k = m / 1000
        return if (k < 10) "${((k * 10).roundToInt() / 10.0)} km" else "${k.roundToInt()} km"
    }

    fun title(m: Double) = "You’re ${km(m)} from the stop"

    fun body(what: String, stop: String) =
        "It hasn’t seen you on $what yet. Start the ride from $stop anyway? It wakes you for your stop by your location."
}
