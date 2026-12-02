package nl.haltewekker.core

/**
 * (0.18.0, iOS 0.51.0 `YouNav`, overhaul 3.5) Where you are in the You tab. Its top is one page of rows: your days (What
 * to wear, Your day, Your week), your rides (Your year in travel, Leaderboard, Before you nap: they moved here out of
 * Settings), then the settings topics. A row opens its page as the tab's first level; a page opens at most one more
 * under it (`top › page › detail`). A search hit opens its topic's page, or, for the ones that moved, their own page.
 * Back pops one page; at the top it is the tab's (Trips). docs/you-nav-vectors.json. It stores nothing: every setting
 * keeps its key and value.
 */
object YouNav {
    const val MAX_DEPTH = 2

    fun topic(name: String) = "topic:$name"

    fun topicName(page: String): String? = if (page.startsWith("topic:")) page.removePrefix("topic:") else null

    /** The top page, in its groups, in order (topic names as iOS's `SettingsTopic` has them: lower case). */
    val SECTIONS: List<List<String>> = listOf(
        listOf("wear", "day", "week"),
        listOf("year", "leaderboard", "tips"),
        listOf("trips", "places", "school", "friends", "map", "notifications").map(::topic),
        listOf("battery", "share", "advanced").map(::topic),
    )

    val HEADERS: List<String?> = listOf(null, "Your rides", "Settings", null)

    val ROWS: Map<String, Pair<String, String>> = mapOf(
        "wear" to ("What to wear" to "The weather on your rides today"),
        "day" to ("Your day" to "Today’s trips, alarms and classes"),
        "week" to ("Your week" to "Your classes, alarms and school dates for seven days"),
        "year" to ("Your year in travel" to "Your rides, minutes and places this year"),
        "leaderboard" to ("Leaderboard" to "Your fastest trips between home and school"),
        "tips" to ("Before you nap" to "What makes the alarm sure to wake you"),
    )

    val OWN_PAGE: Map<String, String> = mapOf("more.tips" to "tips", "more.leaderboard" to "leaderboard", "adv.year" to "year")

    fun hit(id: String, topic: String): String = OWN_PAGE[id] ?: topic(topic)

    fun movedToYou(id: String) = OWN_PAGE.containsKey(id)

    fun push(s: List<String>, p: String): List<String> {
        val i = s.indexOf(p)
        if (i >= 0) return s.take(i + 1)
        return (if (s.size >= MAX_DEPTH) s.dropLast(1) else s) + p
    }

    fun open(p: String): List<String> = listOf(p)

    fun back(s: List<String>): Pair<List<String>, Boolean> = if (s.isEmpty()) s to false else s.dropLast(1) to true
}
