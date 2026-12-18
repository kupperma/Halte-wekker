package nl.haltewekker.core

/**
 * (Berlin, 0.24.0, iOS 0.57.0 `StopRail.swift`) A German station in a stop id, and which stops are rail stations.
 * Pure; both apps against docs/germany-vectors.json (`germanStation`, `railStop`, `nearKey`).
 *
 * German feeds name their stops by the station's DHID (`de:11000:900100003`) after the feed's own prefix:
 * `de-VBB_de:11000:900100003::5`, `de-DELFI_de:11000:900100003:1:50`, `at-…_de:11000:900003200:1:51`. Dutch ids
 * (OpenOV, DELFI's UIC form `de-DELFI_000008400058`) never hold one, so every rule here keeps today's answer for them.
 */
object StopRail {
    private val DHID = Regex("(?:^|_)(de:[0-9]{5}:[^:_]+)")

    /** The German station (DHID) in a stop id: `de:11000:900100003`; null: none (UIC ids, OpenOV, `be-`). */
    fun germanStation(id: String): String? = DHID.find(id)?.groupValues?.get(1)

    /** Today's rail rule: any mode with RAIL in it, LONG_DISTANCE or HIGHSPEED (`TransitParse.isRailStop`). */
    fun railToday(modes: List<String>): Boolean = modes.any { it.contains("RAIL") || it == "LONG_DISTANCE" || it == "HIGHSPEED" }

    /**
     * A rail station's platform: today's rule, or a German station's S-Bahn or U-Bahn platform (SUBURBAN, SUBWAY, or
     * METRO as the map names the S-Bahn). Dutch metro stops (SUBWAY too) hold no DHID, so they stay as they are.
     */
    fun isRail(modes: List<String>, id: String): Boolean =
        railToday(modes) || (germanStation(id) != null && modes.any { it == "SUBURBAN" || it == "SUBWAY" || it == "METRO" })

    /**
     * The key that makes one Nearby entry of a station's platforms: a German rail station by its DHID (the VBB, DELFI
     * and other feeds' copies of one station are one entry), another rail station by its parent (as before), any other
     * stop by its own id (as before). The entry keeps a real id (`parentId ?: id`) to ask its board with.
     */
    fun nearKey(id: String, parentId: String?, modes: List<String>): String {
        if (!isRail(modes, id)) return id
        val station = parentId ?: id
        return germanStation(station) ?: station
    }

    /**
     * The setup's stop choices (`TransitParse.stopChoices`): one per stop area, a German station's VBB and DELFI copies by
     * its DHID; with no stop area, one per name (both sides of the road), as before. docs/germany-vectors.json `choiceKey`.
     */
    fun choiceKey(parentId: String?, name: String): String =
        parentId?.let { "p:" + (germanStation(it) ?: it) } ?: "n:${name.lowercase()}"
}
