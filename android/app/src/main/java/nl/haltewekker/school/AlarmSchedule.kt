package nl.haltewekker.school

/**
 * (0.21.21) iOS `AlarmSchedule` (0.54.19): the school wake-up's plan and the days that are off decide the exact set of
 * alarms and wake-up notifications, and `reconcile` says what to remove and what to set so the phone holds exactly that.
 * On Android each day's alarm already has the day's own request code (`WakeAlarm`), and `WakeReceiver` checks the day and
 * the planned time when it fires, so an alarm that should be gone never rings here; these are the same rules, kept in
 * step with iOS through docs/alarm-schedule-vectors.json. Times in seconds since 1970.
 */
object AlarmSchedule {
    const val REPEATS = 3
    const val REPEAT_GAP = 120.0
    const val TEST_DAY = "test"

    data class Day(val day: String, val alarm: Double?, val off: Boolean)
    data class Pending(val id: String, val at: Double?, val alerting: Boolean = false)
    data class Want(val day: String, val at: Double)
    enum class Why(val word: String) { OLD("old"), OFF("off"), UNPLANNED("unplanned"), STALE("stale"), TWICE("twice") }
    data class Removal(val id: String, val day: String?, val why: Why)
    data class Plan(val remove: List<Removal>, val add: List<Want>, val keep: List<String>)

    /** The day's own alarm id: a UUID made from the day, the same each time (FNV-1a over two salts). */
    fun wakeId(day: String): String {
        val bytes = ByteArray(16)
        val a = fnv("hw-wake|$day"); val b = fnv("hw-wake2|$day")
        for (k in 0 until 8) { bytes[k] = (a ushr (56 - 8 * k)).toByte(); bytes[8 + k] = (b ushr (56 - 8 * k)).toByte() }
        bytes[6] = ((bytes[6].toInt() and 0x0f) or 0x50).toByte()
        bytes[8] = ((bytes[8].toInt() and 0x3f) or 0x80).toByte()
        val hex = bytes.joinToString("") { "%02X".format(it.toInt() and 0xff) }
        return "${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}"
    }

    fun noteIds(day: String): List<String> = (0 until REPEATS).map { "wake-$day-$it" }

    /** The alarms the plan wants set: a day that's on, with an alarm planned more than a minute ahead. */
    fun want(days: List<Day>, now: Double): List<Want> =
        days.filter { !it.off && (it.alarm ?: -1.0) > now + 60 }.map { Want(it.day, it.alarm!!) }.sortedBy { it.day }

    fun reconcile(days: List<Day>, pending: List<Pending>, now: Double): Plan {
        val byDay = LinkedHashMap<String, Day>()
        for (d in days) if (d.day !in byDay) byDay[d.day] = d
        val alarmDay = days.associate { wakeId(it.day) to it.day }
        val testId = wakeId(TEST_DAY)
        val remove = ArrayList<Removal>(); val keep = ArrayList<String>()
        val covered = HashSet<String>(); val notes = sortedMapOf<String, MutableList<String>>()
        for (p in pending.sortedBy { it.id }) {
            if (p.alerting || p.id == testId || p.id.startsWith("wake-$TEST_DAY-")) { keep.add(p.id); continue }
            val m = morningDay(p.id)
            if (m != null) {
                if (byDay[m]?.off == true) remove.add(Removal(p.id, m, Why.OFF)) else keep.add(p.id)
                continue
            }
            val nd = noteDay(p.id)
            if (nd != null) {
                val why = problem(byDay[nd.first], p.at, nd.second * REPEAT_GAP)
                if (why != null) remove.add(Removal(p.id, nd.first, why)) else notes.getOrPut(nd.first) { ArrayList() }.add(p.id)
                continue
            }
            val day = alarmDay[p.id.uppercase()]
            if (day == null) { remove.add(Removal(p.id, null, Why.OLD)); continue }
            val why = problem(byDay[day], p.at, 0.0)
            when {
                why != null -> remove.add(Removal(p.id, day, why))
                day in covered -> remove.add(Removal(p.id, day, Why.TWICE))
                else -> { covered.add(day); keep.add(p.id) }
            }
        }
        val coveredByNotes = HashSet<String>()
        for ((day, ids0) in notes) {
            val ids = ids0.sorted()
            if (day in covered) ids.forEach { remove.add(Removal(it, day, Why.TWICE)) } else {
                keep.addAll(ids)
                if ("wake-$day-0" in ids) coveredByNotes.add(day)
            }
        }
        val add = want(days, now).filter { it.day !in covered && it.day !in coveredByNotes }
        return Plan(remove, add, keep.sorted())
    }

    private fun problem(d: Day?, at: Double?, offset: Double): Why? {
        if (d == null) return Why.UNPLANNED
        if (d.off) return Why.OFF
        val a = d.alarm ?: return Why.UNPLANNED
        if (at == null || minute(at) != minute(a + offset)) return Why.STALE
        return null
    }

    private fun minute(t: Double): Long = Math.floor(t / 60).toLong()

    fun noteDay(id: String): Pair<String, Int>? {
        if (!id.startsWith("wake-")) return null
        val rest = id.substring(5)
        val dash = rest.lastIndexOf('-')
        if (dash < 0) return null
        val i = rest.substring(dash + 1).toIntOrNull() ?: return null
        val day = rest.substring(0, dash)
        return if (day.length == 10) day to i else null
    }

    fun morningDay(id: String): String? {
        for (pre in listOf("leavenow-", "morningcheck-")) if (id.startsWith(pre)) {
            val day = id.substring(pre.length).take(10)
            return if (day.length == 10) day else null
        }
        return null
    }

    private fun fnv(s: String): Long {
        var h = -0x340d631b7bdddcdbL          // 0xcbf29ce484222325
        for (b in s.toByteArray(Charsets.UTF_8)) { h = h xor (b.toLong() and 0xff); h *= 0x100000001b3L }
        return h
    }
}
