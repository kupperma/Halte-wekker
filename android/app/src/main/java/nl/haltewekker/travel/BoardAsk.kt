package nl.haltewekker.travel

/**
 * (0.19.9, iOS 0.52.5 `BoardAsk`) "I'm on this bus", made one tap (field, 2 December, 's-Hertogenbosch CS, the 306 to
 * Veghel docked): the dock asks "On the 306 now?" with one "Yes, I'm on it" once its bus is near you, or once you move
 * and nothing else around you could be it; when it can't tell (you move and other buses or trains are around you), a
 * short list of the nearest ones, each one tap. The same list opens from "I'm on another bus". Plain values, tested
 * against docs/board-ask-vectors.json (iOS checks the same). Times in seconds, distances in metres. Only what the dock
 * and the map's card show; the looks that find you on board (BoardStart, MovingWith, VehicleMatch, PickRules) are theirs.
 */
object BoardAsk {
    const val OWN_NEAR_BUS = 200.0
    const val OWN_NEAR_TRAIN = 400.0
    const val AROUND = 600.0
    const val STOP_NEAR = 1500.0
    const val DUE_BEFORE = 3 * 60.0
    const val DUE_AFTER = 5 * 60.0
    const val MAX_ROWS = 3
    const val CARD_NEAR = 1500.0

    data class Vehicle(val tripId: String, val line: String, val isTrain: Boolean, val headsign: String = "", val metres: Double? = null)

    /** `asked`: a row of the start gate's open "Which one?" (travel S2b): a tap answers the gate (its `user pick`). */
    data class Row(val vehicle: Vehicle, val yours: Boolean, val asked: Boolean = false) { val id: String get() = vehicle.tripId }

    data class Input(
        val riding: Boolean = false,
        val docked: Boolean = false,
        val standing: Boolean = false,
        val own: Vehicle,
        val departure: Double,
        val now: Double,
        val stopMetres: Double? = null,
        val atStop: Boolean = false,
        /** (travel S2b rule 7) the start gate's boarding vehicle is set (E2+ at your stop); before S2b: at vehicle speed. */
        val seen: Boolean = false,
        val moving: Boolean = false,
        val vehicles: List<Vehicle> = emptyList(),
        val sameKind: Boolean = false,
        /** (travel S2b, dock-11) you move at vehicle speed (`WaitStore.atVehicleSpeed`): with no boarding vehicle, the pick ask. */
        val fast: Boolean = false,
        /**
         * (travel S2b, carried over from S2a) the rows the start gate asks "Which one?" between (its open ask while it
         * watches, rule 4's order: planned, docked, E3, cost); fewer than two: none.
         */
        val asked: List<Vehicle> = emptyList(),
        /**
         * (S2b review, dock-11) the start gate's boarding vehicle itself (rule 7) when `seen`: another trip than `own`
         * asks which one (its row first), never "On the <planned line> now?" while the status names the other one.
         */
        val boarding: Vehicle? = null,
    )

    enum class Prompt(val key: String) { NONE("none"), CONFIRM("confirm"), PICK("pick") }

    fun ownNear(i: Input): Boolean {
        val m = i.vehicles.firstOrNull { it.tripId == i.own.tripId }?.metres ?: return false
        if (!m.isFinite() || m < 0) return false
        return m <= if (i.own.isTrain) OWN_NEAR_TRAIN else OWN_NEAR_BUS
    }

    /** What the dock shows: nothing new (its "I'm on it"), the question, or the list. */
    fun prompt(i: Input): Prompt {
        if (i.riding || !i.docked || i.standing || i.own.tripId.isEmpty()) return Prompt.NONE
        // (travel S2b) the start gate asks which one: its rows, each one tap that answers it
        if (asking(i)) return Prompt.PICK
        val near = ownNear(i)
        if (i.seen || i.moving || i.fast) {
            // (S2b review) the gate sees you board another vehicle than the docked trip's: which one, not "Yes, I'm on it"
            if (otherBoarding(i)) return Prompt.PICK
            if (near) return Prompt.CONFIRM
            if (rows(i).any { !it.yours }) return Prompt.PICK
            // (travel S2b, dock-11) speed alone, no vehicle the gate sees you board: "Are you on a bus or train?", never
            // "On the <planned line> now?"
            if (i.fast && !i.seen) return Prompt.PICK
            val far = i.stopMetres?.let { it.isFinite() && it > STOP_NEAR } ?: false
            return if (far) Prompt.NONE else Prompt.CONFIRM
        }
        if (near) return Prompt.CONFIRM
        val due = i.now >= i.departure - DUE_BEFORE && i.now <= i.departure + DUE_AFTER
        return if (i.atStop && due) Prompt.CONFIRM else Prompt.NONE
    }

    /** (S2b review, dock-11) The gate's boarding vehicle is set and is another trip than the docked one. */
    fun otherBoarding(i: Input): Boolean {
        val b = i.boarding ?: return false
        return i.seen && b.tripId.isNotEmpty() && b.tripId != i.own.tripId
    }

    /** (travel S2b) The start gate holds a "Which one?" between two or more rows. */
    fun asking(i: Input): Boolean = i.asked.map { it.tripId }.filter { it.isNotEmpty() }.distinct().size >= 2

    /**
     * The nearest within `AROUND` (nearest first, each once), at most `MAX_ROWS`, your trip's own always among them.
     * (travel S2b) While the start gate asks which one: its rows in its order (at most `MAX_ROWS`, each once), with the
     * metres of the vehicles around you where known.
     */
    fun rows(i: Input): List<Row> {
        if (asking(i)) {
            val ids = HashSet<String>()
            return i.asked.filter { it.tripId.isNotEmpty() && ids.add(it.tripId) }.take(MAX_ROWS).map { a ->
                val v = i.vehicles.firstOrNull { it.tripId == a.tripId }
                val yours = a.tripId == i.own.tripId
                val h = a.headsign.ifEmpty { v?.headsign?.takeIf { it.isNotEmpty() } ?: if (yours) i.own.headsign else "" }
                Row(a.copy(line = a.line.ifEmpty { v?.line ?: "" }, headsign = h, metres = v?.metres ?: a.metres), yours, asked = true)
            }
        }
        val seen = HashSet<String>()
        val near = ArrayList<Vehicle>()
        for (v in i.vehicles) {
            if (v.tripId.isEmpty() || !seen.add(v.tripId)) continue
            val m = v.metres ?: continue
            if (!m.isFinite() || m < 0 || m > AROUND) continue
            if (i.sameKind && v.isTrain != i.own.isTrain && v.tripId != i.own.tripId) continue
            near.add(v)
        }
        near.sortWith(Comparator { a, b ->
            val ma = a.metres ?: Double.POSITIVE_INFINITY; val mb = b.metres ?: Double.POSITIVE_INFINITY
            if (ma != mb) ma.compareTo(mb) else a.tripId.compareTo(b.tripId)
        })
        // (S2b review, dock-11) the vehicle the gate sees you board comes first, also with no position near you (a live
        // bus at your stop has no metres here)
        if (otherBoarding(i)) {
            val b = i.boarding!!
            val at = near.indexOfFirst { it.tripId == b.tripId }
            val v = if (at >= 0) near.removeAt(at) else (i.vehicles.firstOrNull { it.tripId == b.tripId }?.let { b.copy(metres = it.metres,
                headsign = b.headsign.ifEmpty { it.headsign }) } ?: b)
            near.add(0, v)
        }
        val own = i.own.tripId
        if (own.isEmpty()) return near.take(MAX_ROWS).map { Row(it, false) }
        val top = near.take(MAX_ROWS)
        if (top.any { it.tripId == own }) return top.map { Row(it, it.tripId == own) }
        val mine = i.vehicles.firstOrNull { it.tripId == own }?.let { i.own.copy(metres = it.metres) } ?: i.own
        return near.filter { it.tripId != own }.take(MAX_ROWS - 1).map { Row(it, false) } + Row(mine, true)
    }

    /** (travel S2b, dock-11) The list's title: speed alone with no boarding vehicle asks which kind first. */
    fun pickTitle(i: Input): String = if (!asking(i) && i.fast && !i.seen && !ownNear(i)) MOVING_TITLE else PICK_TITLE

    const val MOVING_TITLE = "Are you on a bus or train?"

    /**
     * (travel S2b rule 8, dock-12) A row's vehicle is known near you: another one from the vehicles around you, or your
     * trip's own found near (as [ownNear]). The "your trip" row is there also from far away: then it is not near, and a
     * start from it asks FarStart first.
     */
    fun rowNear(r: Row): Boolean {
        val m = r.vehicle.metres ?: return false
        if (!m.isFinite() || m < 0) return false
        return if (r.yours) m <= (if (r.vehicle.isTrain) OWN_NEAR_TRAIN else OWN_NEAR_BUS) else m <= AROUND
    }

    fun name(line: String, isTrain: Boolean): String =
        if (isTrain) when (line) { "IC" -> "Intercity"; "SPR" -> "Sprinter"; "" -> "train"; else -> line }
        else line.ifEmpty { "bus" }

    fun question(line: String, isTrain: Boolean) = "On the ${name(line, isTrain)} now?"

    const val YES = "Yes, I’m on it"
    const val PICK_TITLE = "Which one are you on?"
    const val ON_THIS_ONE = "I’m on this one"
    const val BACK = "Back"

    fun another(isTrain: Boolean) = "I’m on another ${if (isTrain) "train" else "bus"}"

    fun rowTitle(line: String, isTrain: Boolean, headsign: String): String {
        val h = headsign.trim()
        val n = name(line, isTrain)
        if (h.isEmpty()) return if (isTrain) n.replaceFirstChar { it.uppercase() } else "Bus $n"
        return "$n to $h"
    }

    fun rowDetail(metres: Double?, yours: Boolean): String {
        val far = metres?.takeIf { it.isFinite() && it >= 0 }?.let { m ->
            when {
                m < 30 -> "Here"
                m < 1000 -> "${Math.round(m / 10) * 10} m away"
                else -> String.format(java.util.Locale.US, "%.1f km away", m / 1000)
            }
        }
        return when {
            far != null && yours -> "$far · your trip"
            far != null -> far
            yours -> "Your trip"
            else -> ""
        }
    }

    sealed class CardStart {
        object Docked : CardStart()
        data class Next(val index: Int) : CardStart()
        object OnBoard : CardStart()
        object DockedPick : CardStart()
        object None : CardStart()
    }

    fun cardStart(tripId: String, isTrain: Boolean, idle: Boolean, metres: Double?, dockedTrip: String?, dockedTrain: Boolean,
                  next: List<String>, canPlanOnBoard: Boolean): CardStart {
        if (!idle || tripId.isEmpty() || metres == null || !metres.isFinite() || metres < 0 || metres > CARD_NEAR) return CardStart.None
        if (dockedTrip != null && dockedTrip == tripId) return CardStart.Docked
        val k = next.indexOf(tripId)
        if (k >= 0) return CardStart.Next(k)
        if (canPlanOnBoard) return CardStart.OnBoard
        if (dockedTrip != null && dockedTrain == isTrain) return CardStart.DockedPick
        return CardStart.None
    }

    fun cardDetail(metres: Double?, nextStop: String): String {
        val d = rowDetail(metres, false)
        val n = nextStop.trim()
        if (n.isEmpty()) return d
        return if (d.isEmpty()) "Next stop $n" else "$d · next stop $n"
    }
}
