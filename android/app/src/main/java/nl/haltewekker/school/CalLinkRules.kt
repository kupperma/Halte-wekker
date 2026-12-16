package nl.haltewekker.school

/**
 * (0.21.5, iOS 0.54.5 `CalLinkRules`) The rules of a calendar link, plain and tested against docs/ics-vectors.json:
 * what a pasted link becomes (always HTTPS), its name, when it may be fetched again (never within 30 minutes), and
 * what a failed fetch says. The link itself is a secret (a Google "secret address" opens your whole calendar): it is
 * never logged, never sent to the relay, and kept locked (`CalLinkStore`).
 */
object CalLinkRules {
    /** Never fetched more often than this, in front or in the background. */
    const val MIN_GAP = 30 * 60.0
    /** "Try again" after a failure (nothing was read): not more often than this. */
    const val RETRY_GAP = 10.0
    const val MAX_LENGTH = 4096

    /**
     * A pasted link as the HTTPS address to fetch: webcal(s):// and http:// become https://, a bare
     * "host/path" gets https://, spaces and <> or quotes around it go. Null: not a web link to a host.
     */
    fun normalize(raw: String): String? {
        var s = raw.trim().trim('<', '>', '"', '\'').trim()
        if (s.isEmpty() || s.length > MAX_LENGTH || s.any { it.isWhitespace() }) return null
        val lower = s.lowercase()
        val rest = when {
            lower.startsWith("https://") -> s.substring(8)
            lower.startsWith("http://") -> s.substring(7)
            lower.startsWith("webcals://") -> s.substring(10)
            lower.startsWith("webcal://") -> s.substring(9)
            lower.contains("://") -> return null
            else -> s
        }
        val host = host(rest) ?: return null
        if (!host.contains('.') || host.startsWith('.') || host.endsWith('.')) return null
        s = "https://$rest"
        return s
    }

    /** The host of "host[:port]/path…" (lower case, no port), if it is one. */
    private fun host(rest: String): String? {
        val end = rest.indexOfFirst { it == '/' || it == '?' || it == '#' }.let { if (it < 0) rest.length else it }
        val hp = rest.substring(0, end)
        if (hp.contains('@')) return null                      // no user:password@ in a link
        val h = hp.substringBefore(':').lowercase()
        if (h.isEmpty() || !h.all { it.isLetterOrDigit() || it == '.' || it == '-' }) return null
        val port = hp.substringAfter(':', "")
        if (hp.contains(':') && (port.isEmpty() || !port.all(Char::isDigit))) return null
        return h
    }

    /** The host of a normalized link ("calendar.google.com"), without "www.". */
    fun hostOf(url: String): String = host(url.substringAfter("://"))?.removePrefix("www.") ?: "Calendar link"

    /** The row's name: the calendar's own (X-WR-CALNAME), else the host. */
    fun name(calName: String?, url: String): String =
        calName?.trim()?.replace(Regex("\\s+"), " ")?.takeIf { it.isNotEmpty() }?.take(60) ?: hostOf(url)

    /** May it be fetched now? Not within `MIN_GAP` of the last try (a failure counts too); `retry`: the user's "Try
     *  again" after a failure, `RETRY_GAP` apart. */
    fun due(lastTry: Double?, now: Double, failed: Boolean = false, retry: Boolean = false): Boolean {
        if (lastTry == null) return true
        val gap = now - lastTry
        if (gap < 0) return true                                // the clock went back
        return if (retry && failed) gap >= RETRY_GAP else gap >= MIN_GAP
    }

    /** What went wrong, from the answer: null when it's a calendar. */
    fun error(status: Int?, isCalendar: Boolean, tooBig: Boolean = false): String? = when {
        status == null -> "offline"
        status in listOf(401, 403, 404, 410) -> "gone"
        status !in 200..299 -> "server"
        tooBig -> "tooBig"
        !isCalendar -> "notCalendar"
        else -> null
    }

    /**
     * (0.23.1, power P2 ios-net-L12, iOS `CalLinkRules.Validators`; second review) The validators the link's server gave
     * last time, kept per link: sent back with the next fetch (`If-None-Match` / `If-Modified-Since`), so an unchanged
     * calendar costs a header, not the whole file.
     */
    @kotlinx.serialization.Serializable
    data class Validators(val etag: String? = null, val lastModified: String? = null)

    /** The headers for a fetch: the kept validators when the text they belong to is on the phone, else none (all of it). */
    fun conditional(v: Validators?, haveText: Boolean): Map<String, String> {
        if (!haveText || v == null) return emptyMap()
        val h = LinkedHashMap<String, String>()
        v.etag?.takeIf { it.isNotEmpty() }?.let { h["If-None-Match"] = it }
        v.lastModified?.takeIf { it.isNotEmpty() }?.let { h["If-Modified-Since"] = it }
        return h
    }

    /** The validators an answer brings (null: none, so nothing to send next time). */
    fun validators(etag: String?, lastModified: String?): Validators? {
        val e = etag?.takeIf { it.isNotEmpty() }; val m = lastModified?.takeIf { it.isNotEmpty() }
        return if (e == null && m == null) null else Validators(e, m)
    }

    /** 304: the calendar didn't change since the text on the phone (only when validators were sent). */
    fun unchanged(status: Int?, sent: Boolean): Boolean = sent && status == 304

    /** The validators kept after a fetch: only when the text they belong to is on the phone (written, or the same as the
     *  text there). A text that couldn't be written keeps none, so the next check asks for all of it again; else every
     *  later check would get a 304 and the phone would keep the old classes (the school alarm's) for good. */
    fun keep(v: Validators?, saved: Boolean): Validators? = if (saved) v else null

    /** The error's words for its row (the row adds "Try again"). */
    fun message(code: String): String = when (code) {
        "offline" -> "Couldn't load this link. Check your connection."
        "gone" -> "This link no longer works. Copy it again from your calendar app."
        "notCalendar" -> "This isn't a calendar link. Look for the iCal or ICS address."
        "tooBig" -> "This calendar is too big to read."
        else -> "Couldn't load this link."
    }

    /** "Updated 14:05", "Updated yesterday 14:05", "Updated 3 Dec", "Not loaded yet". */
    fun updated(lastOK: Double?, now: Double, clock: (Double) -> String, dayKey: (Double) -> String, shortDate: (Double) -> String): String {
        if (lastOK == null) return "Not loaded yet"
        val today = dayKey(now)
        return when (dayKey(lastOK)) {
            today -> "Updated ${clock(lastOK)}"
            dayKey(now - 86400) -> "Updated yesterday ${clock(lastOK)}"
            else -> "Updated ${shortDate(lastOK)}"
        }
    }
}

/** (0.21.5) The phone's calendars grouped by account, as the Calendars page shows them. */
object CalendarGroups {
    /** An account type as words: "Google", "Samsung", "Exchange", "On this phone". */
    fun kind(type: String?): String {
        val t = type?.lowercase() ?: return "On this phone"
        return when {
            t == "local" || t.isEmpty() -> "On this phone"
            t == "com.google" -> "Google"
            t.startsWith("com.osp.app.signin") || t.startsWith("com.samsung") -> "Samsung"
            t.contains("exchange") || t.contains("eas") -> "Exchange"
            t.contains("outlook") || t.contains("microsoft") -> "Outlook"
            t.contains("icsdroid") || t.contains("icsx") -> "Subscription"
            t.contains("davdroid") || t.contains("davx") -> "CalDAV"
            else -> t.substringAfterLast('.').replaceFirstChar { it.uppercase() }
        }
    }

    data class Group(val account: String, val kind: String, val calendars: List<PhoneCalendar>)

    /** By account (its name, then its kind), the phone's own last; inside, by name. */
    fun group(all: List<PhoneCalendar>): List<Group> =
        all.groupBy { it.account to kind(it.accountType) }
            .map { (k, l) -> Group(k.first.ifBlank { k.second }, k.second, l.sortedBy { it.name.lowercase() }) }
            .sortedWith(compareBy<Group> { it.kind == "On this phone" }.thenBy { it.account.lowercase() })
}
