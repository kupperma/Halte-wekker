package nl.haltewekker.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull

/*
 * (0.21.12, iOS 0.54.10 `UpdateCheck.swift`) The update banner's rules: which version is newer, the newest Android
 * release in GitHub's release list, the newest iPhone version in the SideStore source (source.json), when to ask (at
 * most every 6 h, a failed ask again after 15 min, never during a ride or an alarm), the banner's words and the About
 * line. Plain values; tested in `UpdateCheckTest` against docs/update-check-vectors.json (iOS checks the same file).
 */
object UpdateCheck {
    /** Asked at most this often (seconds). */
    const val EVERY = 6 * 3600.0
    /** A failed ask (offline, a server error) is tried again after this. */
    const val RETRY = 15 * 60.0

    /** "0.21.11", "v0.21.11", "android-v0.21.11", "0.54.9 (201)": its numbers, from the first digit up to the first
     *  character that isn't a digit or a dot; null without a number. */
    fun parse(s: String): List<Int>? {
        val t = s.trim()
        val start = t.indexOfFirst { it in '0'..'9' }
        if (start < 0) return null
        val run = t.substring(start).takeWhile { it in '0'..'9' || it == '.' }
        val parts = run.split('.').filter { it.isNotEmpty() }.mapNotNull { it.toIntOrNull() }
        return parts.ifEmpty { null }
    }

    /** -1, 0 or 1; a missing number counts as 0 ("0.21" is "0.21.0"); what doesn't read counts as the lowest. */
    fun compare(a: String, b: String): Int {
        val x = parse(a) ?: emptyList()
        val y = parse(b) ?: emptyList()
        for (i in 0 until maxOf(x.size, y.size)) {
            val p = x.getOrElse(i) { 0 }
            val q = y.getOrElse(i) { 0 }
            if (p != q) return if (p < q) -1 else 1
        }
        return 0
    }

    fun newer(a: String, than: String): Boolean = compare(a, than) > 0

    data class Release(val tag: String, val title: String, val draft: Boolean)

    /** The newest Android version: releases tagged android-v…, titled "Android app …" (the iPhone's share the list),
     *  not a draft or a test build (a debug key, which can't update a signed install). */
    fun androidLatest(releases: List<Release>): String? =
        releases.filter {
            !it.draft && it.tag.startsWith("android-v") && it.title.startsWith("Android app") &&
                !it.title.lowercase().contains("test build") && parse(it.tag) != null
        }.map { it.tag.removePrefix("android-v") }.maxWithOrNull { a, b -> compare(a, b) }

    /** GitHub's release list (JSON): its releases; null if it doesn't read. */
    fun releases(json: String): List<Release>? {
        val a = try { Json.parseToJsonElement(json) as? JsonArray } catch (e: Exception) { null } ?: return null
        return a.mapNotNull { e ->
            val o = e as? JsonObject ?: return@mapNotNull null
            Release(str(o["tag_name"]) ?: "", str(o["name"]) ?: "", (o["draft"] as? JsonPrimitive)?.booleanOrNull ?: false)
        }
    }

    /** The newest version in a SideStore / AltStore source (`apps[0].versions[].version`). */
    fun iosLatest(source: JsonObject): String? {
        val app = (source["apps"] as? JsonArray)?.firstOrNull() as? JsonObject ?: return null
        val versions = app["versions"] as? JsonArray ?: return null
        return versions.mapNotNull { str((it as? JsonObject)?.get("version")) }.filter { parse(it) != null }
            .maxWithOrNull { a, b -> compare(a, b) }
    }

    private fun str(e: Any?): String? = (e as? JsonPrimitive)?.takeIf { it.isString }?.content

    /** Ask now? Not during a ride or an alarm (`busy`); else when the last answer is 6 h old (or from the future: the
     *  clock went back) and the last try, if it failed, 15 min old. */
    fun shouldCheck(now: Double, lastOk: Double?, lastTry: Double?, busy: Boolean): Boolean {
        if (busy) return false
        if (lastOk != null && lastOk <= now && now - lastOk < EVERY) return false
        if (lastTry != null && lastTry <= now && now - lastTry < RETRY) return false
        return true
    }

    /** The banner's words ("New version 0.21.11"), or null: not newer than this one, not known, or dismissed for it. */
    fun banner(current: String, latest: String?, dismissed: String?): String? {
        if (latest == null || !newer(latest, current)) return null
        if (dismissed != null && compare(dismissed, latest) == 0) return null
        return "New version $latest"
    }

    /** About: "You're on 0.21.5 · newest 0.21.11", "… · the newest", or the version alone before an answer. */
    fun aboutLine(current: String, latest: String?): String {
        val on = "You're on $current"
        if (latest == null) return on
        return if (newer(latest, current)) "$on · newest $latest" else "$on · the newest"
    }
}
