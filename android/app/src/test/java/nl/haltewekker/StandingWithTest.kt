package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.ride.BackgroundLook
import nl.haltewekker.ride.StandingWith
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.10.26) iOS `StandingWithTests` (0.43.5): the bus standing with you (the 1 December replay), the background look. */
class StandingWithTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/standing-with-vectors.json", "../docs/standing-with-vectors.json", "docs/standing-with-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun num(e: JsonElement?): Double? = if (e == null || e is JsonNull) null else e.jsonPrimitive.doubleOrNull
    private fun str(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.contentOrNull
    private fun point(e: JsonElement?): GeoPoint? = (e as? JsonArray)?.let { GeoPoint(it[0].jsonPrimitive.double, it[1].jsonPrimitive.double) }
    private fun flag(o: JsonObject, k: String) = o[k]?.jsonPrimitive?.boolean ?: false

    private fun play(c: JsonObject, name: String) {
        val r = c["ride"]!!.jsonObject
        val ride = StandingWith.Ride(str(r["id"])!!, str(r["line"])!!, num(r["departure"])!!, point(r["stop"]))
        var s = StandingWith.State(declined = (c["declined"] as? JsonArray)?.map { it.jsonPrimitive.content }?.toSet() ?: emptySet())
        c["looks"]!!.jsonArray.forEachIndexed { i, e ->
            val l = e.jsonObject
            val (st, call) = StandingWith.step(s, ride, StandingWith.Look(num(l["now"])!!, point(l["you"])!!, point(l["bus"]), num(l["busAt"]), flag(l, "moving")))
            s = st
            assertEquals("$name look $i", str(l["want"]), call.key)
        }
    }

    @Test fun vectors_replay() {
        val r = v["replay"]!!.jsonObject
        assertTrue(r["looks"]!!.jsonArray.size > 20)
        play(r, str(r["name"])!!)
    }

    @Test fun vectors_cases() { v["cases"]!!.jsonArray.forEach { play(it.jsonObject, str(it.jsonObject["name"])!!) } }

    @Test fun vectors_fetchDue() {
        for (e in v["fetchDue"]!!.jsonArray) {
            val c = e.jsonObject
            assertEquals(str(c["name"]), c["want"]!!.jsonPrimitive.boolean,
                StandingWith.fetchDue(c["departures"]!!.jsonArray.map { it.jsonPrimitive.double }, num(c["now"])!!, num(c["last"])))
        }
    }

    @Test fun vectors_question() {
        for (e in v["question"]!!.jsonArray) { val c = e.jsonObject; assertEquals(str(c["want"]), StandingWith.question(str(c["line"])!!, str(c["leaves"])!!)) }
    }

    @Test fun vectors_backgroundLook() {
        for (e in v["backgroundLook"]!!.jsonArray) {
            val c = e.jsonObject
            assertEquals(str(c["name"]), str(c["want"]), BackgroundLook.outcome(num(c["since"])!!, num(c["now"])!!, flag(c, "riding"), flag(c, "stop"), flag(c, "watching")).key)
        }
        for (e in v["offers"]!!.jsonArray) {
            val c = e.jsonObject
            assertEquals(c["want"]!!.jsonPrimitive.boolean, BackgroundLook.offers(flag(c, "watching"), flag(c, "riding"), flag(c, "looking")))
        }
    }
}
