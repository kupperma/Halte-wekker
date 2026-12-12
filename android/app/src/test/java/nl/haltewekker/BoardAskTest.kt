package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.travel.BoardAsk
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.19.9, iOS 0.52.5 `BoardAskVectorTests`) "I'm on this bus", one tap, against docs/board-ask-vectors.json. */
class BoardAskTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/board-ask-vectors.json", "../docs/board-ask-vectors.json", "docs/board-ask-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun JsonObject.dn(k: String): Double? = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.double
    private fun JsonObject.s(k: String): String? = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.content
    private fun JsonObject.b(k: String) = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.boolean ?: false

    private fun vehicle(c: JsonObject) = BoardAsk.Vehicle(c.s("tripId") ?: "", c.s("line") ?: "", c.b("isTrain"), c.s("headsign") ?: "", c.dn("metres"))

    private fun input(c: JsonObject) = BoardAsk.Input(riding = c.b("riding"), docked = c.b("docked"), standing = c.b("standing"),
        own = vehicle(c["own"]!!.jsonObject), departure = c.dn("departure") ?: 0.0, now = c.dn("now") ?: 0.0, stopMetres = c.dn("stopMetres"),
        atStop = c.b("atStop"), seen = c.b("seen"), moving = c.b("moving"),
        vehicles = c["vehicles"]?.jsonArray?.map { vehicle(it.jsonObject) } ?: emptyList(), sameKind = c.b("sameKind"))

    private fun checkRows(got: List<BoardAsk.Row>, want: List<JsonObject>, name: String) {
        assertEquals(name, want.map { it.s("tripId") }, got.map { it.id })
        assertEquals(name, want.map { it.b("yours") }, got.map { it.yours })
        got.zip(want).forEach { (g, w) -> w.dn("metres")?.let { assertEquals(name, it, g.vehicle.metres!!, 0.0) } }
    }

    @Test fun constants() {
        assertEquals(v.dn("ownNearBus")!!, BoardAsk.OWN_NEAR_BUS, 0.0)
        assertEquals(v.dn("ownNearTrain")!!, BoardAsk.OWN_NEAR_TRAIN, 0.0)
        assertEquals(v.dn("around")!!, BoardAsk.AROUND, 0.0)
        assertEquals(v.dn("stopNear")!!, BoardAsk.STOP_NEAR, 0.0)
        assertEquals(v.dn("dueBefore")!!, BoardAsk.DUE_BEFORE, 0.0)
        assertEquals(v.dn("dueAfter")!!, BoardAsk.DUE_AFTER, 0.0)
        assertEquals(v.dn("maxRows")!!.toInt(), BoardAsk.MAX_ROWS)
        assertEquals(v.dn("cardNear")!!, BoardAsk.CARD_NEAR, 0.0)
    }

    @Test fun prompt() {
        for (e in v["prompt"]!!.jsonArray) {
            val c = e.jsonObject
            val name = c.s("name") ?: ""
            val i = input(c)
            assertEquals(name, c.s("want"), BoardAsk.prompt(i).key)
            c["rows"]?.jsonArray?.let { r -> checkRows(BoardAsk.rows(i), r.map { it.jsonObject }, name) }
        }
    }

    @Test fun rows() {
        for (e in v["rows"]!!.jsonArray) {
            val c = e.jsonObject
            checkRows(BoardAsk.rows(input(c)), c["rows"]!!.jsonArray.map { it.jsonObject }, c.s("name") ?: "")
        }
    }

    @Test fun words() {
        val w = v["words"]!!.jsonObject
        for (e in w["question"]!!.jsonArray) { val c = e.jsonObject; assertEquals(c.s("want"), BoardAsk.question(c.s("line") ?: "", c.b("isTrain"))) }
        for (e in w["another"]!!.jsonArray) { val c = e.jsonObject; assertEquals(c.s("want"), BoardAsk.another(c.b("isTrain"))) }
        assertEquals(w.s("yes"), BoardAsk.YES)
        assertEquals(w.s("pickTitle"), BoardAsk.PICK_TITLE)
        assertEquals(w.s("onThisOne"), BoardAsk.ON_THIS_ONE)
        assertEquals(w.s("back"), BoardAsk.BACK)
        for (e in w["rowTitle"]!!.jsonArray) { val c = e.jsonObject; assertEquals(c.s("want"), BoardAsk.rowTitle(c.s("line") ?: "", c.b("isTrain"), c.s("headsign") ?: "")) }
        for (e in w["rowDetail"]!!.jsonArray) { val c = e.jsonObject; assertEquals(c.s("want"), BoardAsk.rowDetail(c.dn("metres"), c.b("yours"))) }
        for (e in w["cardDetail"]!!.jsonArray) { val c = e.jsonObject; assertEquals(c.s("want"), BoardAsk.cardDetail(c.dn("metres"), c.s("nextStop") ?: "")) }
    }

    private fun key(s: BoardAsk.CardStart) = when (s) {
        BoardAsk.CardStart.Docked -> "docked"
        is BoardAsk.CardStart.Next -> "next:${s.index}"
        BoardAsk.CardStart.OnBoard -> "onBoard"
        BoardAsk.CardStart.DockedPick -> "dockedPick"
        BoardAsk.CardStart.None -> "none"
    }

    @Test fun card() {
        for (e in v["card"]!!.jsonArray) {
            val c = e.jsonObject
            val s = BoardAsk.cardStart(c.s("tripId") ?: "", c.b("isTrain"), c.b("idle"), c.dn("metres"), c.s("dockedTrip"), c.b("dockedTrain"),
                c["next"]!!.jsonArray.map { it.jsonPrimitive.content }, c.b("canPlanOnBoard"))
            assertEquals(c.s("name"), c.s("want"), key(s))
        }
    }

    private fun dock(fast: Boolean, seen: Boolean, ownMetres: Double?, others: List<BoardAsk.Vehicle> = emptyList()): BoardAsk.Input {
        val own = BoardAsk.Vehicle("T1-0001", "1", false)
        return BoardAsk.Input(docked = true, own = own, departure = 1000.0, now = 0.0, stopMetres = 200.0, seen = seen, fast = fast,
            vehicles = listOfNotNull(ownMetres?.let { own.copy(metres = it) }) + others)
    }

    /** (travel S2b rule 7, dock-11) At vehicle speed with no boarding vehicle: the pick ask, never "On the 1 now?". */
    @Test fun speedAloneAsksBusOrTrain() {
        val i = dock(fast = true, seen = false, ownMetres = null)
        assertEquals(BoardAsk.Prompt.PICK, BoardAsk.prompt(i))
        assertEquals(BoardAsk.MOVING_TITLE, BoardAsk.pickTitle(i))
        assertEquals("Are you on a bus or train?", BoardAsk.MOVING_TITLE)
        // the gate's boarding vehicle: the question for your own trip
        val seen = dock(fast = true, seen = true, ownMetres = null)
        assertEquals(BoardAsk.Prompt.CONFIRM, BoardAsk.prompt(seen))
        assertEquals(BoardAsk.PICK_TITLE, BoardAsk.pickTitle(seen))
        // your own bus next to you: the question, whatever the speed
        assertEquals(BoardAsk.Prompt.CONFIRM, BoardAsk.prompt(dock(fast = true, seen = false, ownMetres = 80.0)))
        // standing still with nothing near: nothing new, as before
        assertEquals(BoardAsk.Prompt.NONE, BoardAsk.prompt(dock(fast = false, seen = false, ownMetres = null)))
        // another bus near you at speed: the list
        val other = BoardAsk.Vehicle("T2-0002", "2", false, metres = 150.0)
        assertEquals(BoardAsk.Prompt.PICK, BoardAsk.prompt(dock(fast = true, seen = false, ownMetres = null, others = listOf(other))))
    }

    /** (travel S2b rule 8, dock-12) A row counts as a vehicle known near you only when it is near: else the far-start ask. */
    @Test fun rowNear() {
        fun row(m: Double?, yours: Boolean, train: Boolean = false) = BoardAsk.Row(BoardAsk.Vehicle("T1-0001", "1", train, metres = m), yours)
        assertTrue(BoardAsk.rowNear(row(150.0, yours = true)))
        assertFalse(BoardAsk.rowNear(row(250.0, yours = true)))
        assertTrue(BoardAsk.rowNear(row(350.0, yours = true, train = true)))
        assertFalse(BoardAsk.rowNear(row(450.0, yours = true, train = true)))
        assertTrue(BoardAsk.rowNear(row(550.0, yours = false)))
        assertFalse(BoardAsk.rowNear(row(650.0, yours = false)))
        assertFalse(BoardAsk.rowNear(row(null, yours = true)))
        assertFalse(BoardAsk.rowNear(row(Double.NaN, yours = false)))
    }

    /**
     * (travel S2b, carried over from S2a) The start gate's "Which one?" on the dock: its rows in its order (each once, at
     * most three), the list whatever else holds, a row marked as the gate's (a tap is its pick); one row is no ask.
     */
    @Test fun gateAskRows() {
        val own = BoardAsk.Vehicle("T305a", "305", false, "Eindhoven")
        val other = BoardAsk.Vehicle("T157a", "157", false)
        val near = BoardAsk.Vehicle("T157a", "157", false, "Boxtel", metres = 40.0)
        val base = BoardAsk.Input(docked = true, own = own, departure = 1000.0, now = 0.0, stopMetres = 30.0,
            vehicles = listOf(near), asked = listOf(other, own, other))
        assertTrue(BoardAsk.asking(base))
        assertEquals(BoardAsk.Prompt.PICK, BoardAsk.prompt(base))
        val rows = BoardAsk.rows(base)
        assertEquals(listOf("T157a", "T305a"), rows.map { it.id })
        assertTrue(rows.all { it.asked })
        assertEquals(listOf(false, true), rows.map { it.yours })
        assertEquals(40.0, rows[0].vehicle.metres!!, 0.0)
        assertEquals("Boxtel", rows[0].vehicle.headsign)
        assertEquals("Eindhoven", rows[1].vehicle.headsign)
        assertEquals(BoardAsk.PICK_TITLE, BoardAsk.pickTitle(base.copy(fast = true)))
        // one row, or none: no ask, as before
        val one = base.copy(asked = listOf(other))
        assertFalse(BoardAsk.asking(one))
        assertEquals(BoardAsk.Prompt.NONE, BoardAsk.prompt(one.copy(vehicles = emptyList())))
        assertTrue(BoardAsk.rows(one).none { it.asked })
        // riding or standing: nothing
        assertEquals(BoardAsk.Prompt.NONE, BoardAsk.prompt(base.copy(riding = true)))
        assertEquals(BoardAsk.Prompt.NONE, BoardAsk.prompt(base.copy(standing = true)))
        // at most three rows
        val four = (1..4).map { BoardAsk.Vehicle("T$it", "$it", false) }
        assertEquals(3, BoardAsk.rows(base.copy(asked = four)).size)
    }

    /**
     * (S2b review, dock-11, the F18 shape) Docked to the 305; a live bus 2 (no position near you) is the gate's boarding
     * vehicle while the status reads "On the 2? Checking…": the dock asks which one with the 2 first, never "On the 305
     * now? Yes, I'm on it", also with the 305 itself next to you. The boarding vehicle that is your own trip: the question.
     */
    @Test fun boardingAnotherLineAsksWhichOne() {
        val own = BoardAsk.Vehicle("T305-0001", "305", false, "Uden")
        val two = BoardAsk.Vehicle("T2-0002", "2", false)
        val base = BoardAsk.Input(docked = true, own = own, departure = 1000.0, now = 900.0, stopMetres = 120.0, atStop = true,
            seen = true, boarding = two)
        assertEquals(BoardAsk.Prompt.PICK, BoardAsk.prompt(base))
        assertEquals(BoardAsk.PICK_TITLE, BoardAsk.pickTitle(base))
        val rows = BoardAsk.rows(base)
        assertEquals(listOf("T2-0002", "T305-0001"), rows.map { it.id })
        assertEquals(listOf(false, true), rows.map { it.yours })
        assertEquals("Bus 2", BoardAsk.rowTitle(rows[0].vehicle.line, rows[0].vehicle.isTrain, rows[0].vehicle.headsign))
        // the 305 next to you as well: still which one, the 2 first
        val near = base.copy(vehicles = listOf(own.copy(metres = 60.0), two.copy(metres = 250.0)))
        assertEquals(BoardAsk.Prompt.PICK, BoardAsk.prompt(near))
        assertEquals(listOf("T2-0002", "T305-0001"), BoardAsk.rows(near).map { it.id })
        assertEquals(250.0, BoardAsk.rows(near)[0].vehicle.metres!!, 0.0)
        // never more than three rows, the 2 and your own among them
        val crowd = base.copy(vehicles = (3..6).map { BoardAsk.Vehicle("T$it", "$it", false, metres = 50.0 * it) })
        assertEquals(listOf("T2-0002", "T3", "T305-0001"), BoardAsk.rows(crowd).map { it.id })
        // the gate boards your own trip: the question, as before
        assertEquals(BoardAsk.Prompt.CONFIRM, BoardAsk.prompt(base.copy(boarding = own)))
        // no boarding vehicle given (the chosen page): as before S2b review
        assertEquals(BoardAsk.Prompt.CONFIRM, BoardAsk.prompt(base.copy(boarding = null)))
        // not seen (the gate dropped it): the vehicle alone changes nothing
        assertEquals(BoardAsk.Prompt.CONFIRM, BoardAsk.prompt(base.copy(seen = false, vehicles = listOf(own.copy(metres = 60.0)))))
    }
}
