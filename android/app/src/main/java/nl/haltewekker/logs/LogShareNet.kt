package nl.haltewekker.logs

/**
 * (0.23.1, power P2 and-net-L18) The opt-in log and GPS share uploads on a network that isn't metered (Wi-Fi), as
 * docs/logs-export.md says; on a metered one (mobile data) only when nothing went for [WAIT_MOST] (3 days) or the GPS
 * points waiting are near their cap ([NEAR_CAP] of 20 000); never with saver on (Data Saver on a metered network; iOS:
 * Low Data). Field data then reaches the maker later; nothing else changes. docs/power-save-vectors.json `logShareNet`.
 */
object LogShareNet {
    const val WAIT_MOST = 3 * 24 * 3600.0
    const val NEAR_CAP = 18_000

    /**
     * `saver`: Data Saver on a metered network; `waited`: seconds since the last upload that went, else since sharing
     * began (null: not known, as 0); `queued`: GPS points waiting.
     */
    fun allowed(metered: Boolean, saver: Boolean, waited: Double?, queued: Int): Boolean {
        if (saver) return false
        if (!metered) return true
        return (waited ?: 0.0) >= WAIT_MOST || queued >= NEAR_CAP
    }
}
