package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.travel.Nearby
import nl.haltewekker.travel.NearbyMapFit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * (0.10.16) iOS `NearbyMapFitTests` (0.42.20): every row of the list has its marker, and the map shows you and all of
 * them (fitted when the rows change, unless moved by hand; again when it settled without them); against
 * docs/nearby-mapfit-vectors.json.
 */
class NearbyMapFitTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/nearby-mapfit-vectors.json", "../docs/nearby-mapfit-vectors.json", "docs/nearby-mapfit-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private val you: GeoPoint get() = v["you"]!!.jsonArray.let { GeoPoint(it[0].jsonPrimitive.double, it[1].jsonPrimitive.double) }

    private fun num(o: JsonObject, k: String): Double? = o[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.doubleOrNull
    private fun row(o: JsonObject) = NearbyMapFit.Row(o["id"]!!.jsonPrimitive.content, o["name"]!!.jsonPrimitive.content, num(o, "lat"), num(o, "lon"))
    private fun screenshotRows() = v["markers"]!!.jsonArray[0].jsonObject["rows"]!!.jsonArray.map { row(it.jsonObject) }

    @Test fun vectors_rowsToMarkers() {
        val cases = v["markers"]!!.jsonArray
        assertTrue(cases.isNotEmpty())
        for (c0 in cases) {
            val c = c0.jsonObject
            val name = c["name"]!!.jsonPrimitive.content
            val rows = c["rows"]!!.jsonArray.map { row(it.jsonObject) }
            val table = c["lookup"]!!.jsonArray.associate { l -> val o = l.jsonObject; o["key"]!!.jsonPrimitive.content to GeoPoint(num(o, "lat")!!, num(o, "lon")!!) }
            val got = NearbyMapFit.markers(rows) { id, n -> table[id] ?: table[n] }
            val want = c["want"]!!.jsonArray.map { it.jsonObject }
            assertEquals(name, want.map { it["id"]!!.jsonPrimitive.content }, got.map { it.id })
            for ((g, w) in got.zip(want)) {
                assertEquals(name, num(w, "lat")!!, g.lat, 1e-9)
                assertEquals(name, num(w, "lon")!!, g.lon, 1e-9)
            }
        }
    }

    @Test fun vectors_shouldFit() {
        for (c0 in v["shouldFit"]!!.jsonArray) {
            val c = c0.jsonObject
            val last = c["last"]?.takeIf { it !is JsonNull }?.jsonPrimitive?.content
            assertEquals(c["name"]!!.jsonPrimitive.content, c["want"]!!.jsonPrimitive.boolean,
                NearbyMapFit.shouldFit(last, c["key"]!!.jsonPrimitive.content, c["byHand"]!!.jsonPrimitive.boolean))
        }
    }

    @Test fun vectors_heal_whenTheMapMissesAStop() {
        val pts = NearbyMapFit.markers(screenshotRows()) { _, _ -> null }.map { it.point } + you
        assertEquals(3, pts.size)
        for (c0 in v["heal"]!!.jsonArray) {
            val c = c0.jsonObject
            val f = c["view"]!!.jsonArray.map { it.jsonPrimitive.double }
            val view = Nearby.Frame(f[0], f[1], f[2], f[3])
            assertEquals(c["name"]!!.jsonPrimitive.content, c["want"]!!.jsonPrimitive.boolean,
                NearbyMapFit.needsHeal(view, pts, c["byHand"]!!.jsonPrimitive.boolean, c["heals"]!!.jsonPrimitive.int))
        }
    }

    @Test fun frame_showsYouAndEveryMarker_laterOnesToo() {
        val ms = NearbyMapFit.markers(screenshotRows()) { _, _ -> null }
        val f = NearbyMapFit.frame(you, ms, radius = 1600.0)!!
        assertTrue(NearbyMapFit.covers(f, ms.map { it.point } + you))
        assertFalse(NearbyMapFit.needsHeal(f, ms.map { it.point } + you, false, 0))
    }

    @Test fun frame_withoutRows_isTheStopsAround_orTheRadius() {
        val around = GeoPoint(51.62, 5.55)
        val a = NearbyMapFit.frame(you, emptyList(), listOf(around), 1600.0)!!
        assertTrue(NearbyMapFit.covers(a, listOf(around, you)))
        val b = NearbyMapFit.frame(you, emptyList(), radius = 1600.0)!!
        assertEquals(3200 / 111_320.0, b.latDelta, 1e-9)
        assertNull(NearbyMapFit.frame(null, emptyList(), radius = 1600.0))
    }

    @Test fun key_ignoresOrder_butNotPlaces() {
        val a = NearbyMapFit.Marker("a", 51.61, 5.54)
        val b = NearbyMapFit.Marker("b", 51.62, 5.55)
        val moved = NearbyMapFit.Marker("b", 51.63, 5.55)
        assertEquals(NearbyMapFit.key(listOf(a, b)), NearbyMapFit.key(listOf(b, a)))
        assertNotEquals(NearbyMapFit.key(listOf(a, b)), NearbyMapFit.key(listOf(a, moved)))
    }

    @Test fun valid_rejectsNoPlace() {
        assertNull(NearbyMapFit.valid(null, 5.0))
        assertNull(NearbyMapFit.valid(0.0, 0.0))
        assertNull(NearbyMapFit.valid(Double.NaN, 5.0))
        assertNull(NearbyMapFit.valid(95.0, 5.0))
        assertNotNull(NearbyMapFit.valid(51.6, 5.5))
    }
}
