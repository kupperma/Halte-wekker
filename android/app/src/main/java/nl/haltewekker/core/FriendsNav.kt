package nl.haltewekker.core

/**
 * (0.17.0, iOS 0.50.0 `FriendsNav`, overhaul 3.4) Where you are in the Friends tab. Its top is one list (friends,
 * groups, their chats as rows); a person's page is always the first level: a friend's has Chat · Trips · Timetable, a
 * group's Chat · Timetable (`part`). Under it one detail at most (a day, the group's info, Take this trip), so the tab
 * never goes deeper than `top › page › detail`. Meet halfway and Send a trip are one sheet each, never pages. Asks from
 * anywhere (a chat link, "Message", Compare, a face on the Trips map) land on the person's page with the right part.
 * docs/friends-nav-vectors.json. Nothing here touches the relay, the trips or the alarm.
 *
 * Pages: `person:<chat key>` (a friend's account, or `g.<group id>`), `day:<chat key>|<day>`, `info:<group id>`,
 * `take`, and the list's own (`add`, `account`, `mytrips`, `mytimetable`, `extras`, `waiting`, `leaderboard`, `code`,
 * `scan`, `newgroup`). Pushed asks: `friend:<id>` (on Trips), `chat:<key>` (on Chat), `compare:<key>` (on Timetable),
 * `person:<key>` (on its first part).
 */
object FriendsNav {
    const val MAX_DEPTH = 2
    val FRIEND_PARTS = listOf("chat", "trips", "timetable")
    val GROUP_PARTS = listOf("chat", "timetable")

    data class State(val pages: List<String> = emptyList(), val part: String? = null)

    sealed class Action {
        data class Push(val page: String) : Action()
        data object Back : Action()
        data class Part(val part: String) : Action()
        data object Top : Action()
        data class Gone(val key: String) : Action()
        data class Path(val path: List<String>) : Action()
    }

    fun isGroup(key: String) = key.startsWith("g.")
    fun person(key: String) = "person:$key"
    fun parts(key: String) = if (isGroup(key)) GROUP_PARTS else FRIEND_PARTS
    /** A friend's page opens on Trips; a group's on its chat. */
    fun firstPart(key: String) = if (isGroup(key)) "chat" else "trips"

    fun split(page: String): Pair<String, String?> {
        val i = page.indexOf(':')
        return if (i < 0) page to null else page.substring(0, i) to page.substring(i + 1)
    }

    /** The chat key a page belongs to (a person's page, a day of theirs, a group's info), if any. */
    fun key(page: String): String? {
        val (k, rest) = split(page)
        if (rest.isNullOrEmpty()) return null
        return when (k) {
            "person" -> rest
            "day" -> rest.substringBefore('|')
            "info" -> "g.$rest"
            else -> null
        }
    }

    fun personKey(s: State): String? {
        val first = s.pages.firstOrNull() ?: return null
        return if (split(first).first == "person") key(first) else null
    }

    fun reduce(s: State, a: Action): Pair<State, Boolean> = when (a) {
        is Action.Push -> push(s, a.page) to true
        Action.Back -> if (s.pages.isEmpty()) s to false else fix(State(s.pages.dropLast(1), s.part)) to true
        is Action.Part -> {
            val k = personKey(s)
            if (k == null || a.part !in parts(k)) s to false else State(listOf(person(k)), a.part) to true
        }
        Action.Top -> State() to true
        is Action.Gone -> {
            val i = s.pages.indexOfFirst { key(it) == a.key }
            (if (i < 0) s else fix(State(s.pages.take(i), s.part))) to true
        }
        is Action.Path -> {
            val p = a.path
            when {
                p.size < s.pages.size && s.pages.take(p.size) == p -> fix(State(p, s.part)) to true
                p.size == s.pages.size + 1 && p.take(s.pages.size) == s.pages -> push(s, p.last()) to true
                p == s.pages -> s to true
                else -> p.fold(State()) { n, q -> push(n, q) } to true
            }
        }
    }

    private fun push(s: State, p: String): State {
        val (kind, rest) = split(p)
        val r = rest ?: ""
        return when {
            kind == "friend" && r.isNotEmpty() -> onPerson(r, "trips")
            kind == "chat" && r.isNotEmpty() -> onPerson(r, "chat")
            kind == "compare" && r.isNotEmpty() -> onPerson(r, "timetable")
            kind == "person" && r.isNotEmpty() -> onPerson(r, firstPart(r))
            kind == "day" && r.isNotEmpty() -> {
                val k = key(p) ?: return s
                val n = onPerson(k, "timetable")
                n.copy(pages = n.pages + p)
            }
            kind == "info" && r.isNotEmpty() -> {
                val k = "g.$r"
                val n = if (personKey(s) == k) State(listOf(person(k)), s.part) else onPerson(k, "chat")
                n.copy(pages = n.pages + p)
            }
            else -> {
                val i = s.pages.indexOf(p)
                if (i >= 0) fix(State(s.pages.take(i + 1), s.part))
                else fix(State((if (s.pages.size >= MAX_DEPTH) s.pages.dropLast(1) else s.pages) + p, s.part))
            }
        }
    }

    private fun onPerson(key: String, part: String) = State(listOf(person(key)), if (part in parts(key)) part else firstPart(key))

    private fun fix(s: State): State {
        val k = personKey(s) ?: return s.copy(part = null)
        return if (s.part == null || s.part !in parts(k)) s.copy(part = firstPart(k)) else s
    }
}

/**
 * (0.17.0, iOS 0.50.0 `FriendsList`) The order of the Friends tab's one list. "Now": friends travelling (the newest
 * word first), then friends on campus. Then everyone else, friends and groups together: the latest chat line first,
 * then the ones without a line in the order given. docs/friends-nav-vectors.json `list`.
 */
object FriendsList {
    data class Row(val key: String, val moving: Double? = null, val campus: Boolean = false, val last: Double? = null)
    data class Sections(val now: List<String>, val rest: List<String>)

    fun sections(rows: List<Row>): Sections {
        // (sortedByDescending is stable: the same time keeps the order given)
        val moving = rows.filter { it.moving != null }.sortedByDescending { it.moving ?: 0.0 }
        val campus = rows.filter { it.moving == null && it.campus }
        val others = rows.filter { it.moving == null && !it.campus }
        val talked = others.filter { it.last != null }.sortedByDescending { it.last ?: 0.0 }
        val quiet = others.filter { it.last == null }
        return Sections((moving + campus).map { it.key }, (talked + quiet).map { it.key })
    }
}
