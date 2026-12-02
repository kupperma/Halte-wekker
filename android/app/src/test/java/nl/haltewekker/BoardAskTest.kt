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
import org.junit.Test
import java.io.File

/** (0.19.4, iOS 0.52.2 `BoardAskVectorTests`) "I'm on this bus", one tap, against docs/board-ask-vectors.json. */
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
}
