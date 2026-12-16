package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.school.CalLinkRules
import nl.haltewekker.school.CalendarGroups
import nl.haltewekker.school.Ics
import nl.haltewekker.school.IcsExpand
import nl.haltewekker.school.PhoneCalendar
import nl.haltewekker.school.Timetable
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.Instant
import java.time.ZoneId

/** (0.21.5, iOS 0.54.5 IcsTests) Calendar links: the ICS parser, the repeats and the link rules, against docs/ics-vectors.json. */
class IcsTest {
    private fun file(vararg names: String) = names.map(::File).first { it.exists() }
    private val v: JsonObject by lazy {
        Json.parseToJsonElement(file("../../docs/ics-vectors.json", "../docs/ics-vectors.json", "docs/ics-vectors.json").readText()).jsonObject
    }
    private fun JsonObject.s(k: String): String? = (this[k] as? JsonPrimitive)?.takeIf { it !is JsonNull && it.isString }?.content
    private fun t(iso: String) = Instant.parse(iso).epochSecond.toDouble()
    private fun iso(s: Double) = Instant.ofEpochSecond(s.toLong()).toString()

    @Test fun expand() {
        val zone = ZoneId.of(v.s("fallbackZone")!!)
        val cases = v["expand"]!!.jsonObject["cases"]!!.jsonArray
        assertTrue(cases.size >= 12)
        for (el in cases) {
            val c = el.jsonObject
            val name = c.s("name")!!
            val cal = Ics.parse(c.s("ics")!!, zone)
            assertEquals(name, c.s("calName"), cal.name)
            assertEquals(name, c["isCalendar"]!!.jsonPrimitive.boolean, cal.isCalendar)
            val got = IcsExpand.occurrences(cal, t(c.s("from")!!), t(c.s("to")!!), zone)
            val want = c["expect"]!!.jsonArray.map { it.jsonObject }
            assertEquals("$name: ${got.map { iso(it.start) + " " + it.title }}", want.size, got.size)
            for ((w, g) in want.zip(got)) {
                assertEquals(name, w.s("title"), g.title)
                assertEquals(name, w.s("location"), g.location)
                assertEquals(name, w.s("start"), iso(g.start))
                assertEquals(name, w.s("end"), iso(g.end))
                assertEquals(name, w["allDay"]!!.jsonPrimitive.boolean, g.allDay)
                assertEquals(name, w["cancelled"]!!.jsonPrimitive.boolean, g.cancelled)
            }
        }
    }

    @Test fun links() {
        val l = v["links"]!!.jsonObject
        for (el in l["normalize"]!!.jsonArray) { val c = el.jsonObject; assertEquals(c.s("in"), c.s("out"), CalLinkRules.normalize(c.s("in")!!)) }
        for (el in l["name"]!!.jsonArray) { val c = el.jsonObject; assertEquals(c.s("out"), CalLinkRules.name(c.s("calName"), c.s("url")!!)) }
        for (el in l["due"]!!.jsonArray) {
            val c = el.jsonObject
            val last = (c["lastTry"] as? JsonPrimitive)?.takeIf { it !is JsonNull }?.double
            assertEquals(c.toString(), c["out"]!!.jsonPrimitive.boolean,
                CalLinkRules.due(last, c["now"]!!.jsonPrimitive.double, c["failed"]!!.jsonPrimitive.boolean, c["retry"]!!.jsonPrimitive.boolean))
        }
        for (el in l["error"]!!.jsonArray) {
            val c = el.jsonObject
            val st = (c["status"] as? JsonPrimitive)?.takeIf { it !is JsonNull }?.content?.toInt()
            assertEquals(c.toString(), c.s("out"), CalLinkRules.error(st, c["isCalendar"]!!.jsonPrimitive.boolean))
        }
    }

    @Test fun parts() {
        assertEquals(5400L, Ics.duration("PT1H30M"))
        assertEquals(86400L, Ics.duration("P1D"))
        assertEquals(-900L, Ics.duration("-PT15M"))
        assertEquals(ZoneId.of("Europe/Amsterdam"), Ics.zone("/mozilla.org/20050126_1/Europe/Amsterdam", Timetable.amsterdam))
        assertEquals(ZoneId.of("Europe/Amsterdam"), Ics.zone("Nowhere/Special", Timetable.amsterdam))
        assertEquals("a,b;c\nd", Ics.text("a\\,b\\;c\\nd"))
        // garbage and a huge text don't crash
        assertTrue(IcsExpand.occurrences(Ics.parse("BEGIN:VEVENT\nDTSTART:nonsense\nEND:VEVENT"), 0.0, 4e9).isEmpty())
        // a rule with no end is cut at the window
        val cal = Ics.parse("BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:x\nDTSTART:20000103T080000Z\nDTEND:20000103T090000Z\nRRULE:FREQ=DAILY\nEND:VEVENT\nEND:VCALENDAR")
        assertEquals(7, IcsExpand.occurrences(cal, t("2026-12-07T00:00:00Z"), t("2026-12-14T00:00:00Z")).size)
    }

    @Test fun groups() {
        assertEquals("Google", CalendarGroups.kind("com.google"))
        assertEquals("On this phone", CalendarGroups.kind("LOCAL"))
        assertEquals("Samsung", CalendarGroups.kind("com.osp.app.signin"))
        assertEquals("Exchange", CalendarGroups.kind("com.google.android.gm.exchange"))
        val g = CalendarGroups.group(listOf(
            PhoneCalendar(1, "Phone", "My calendar", 0, true, "LOCAL"),
            PhoneCalendar(2, "School", "student@example.com", 0, true, "com.google"),
            PhoneCalendar(3, "Birthdays", "student@example.com", 0, true, "com.google"),
            PhoneCalendar(4, "Work", "a@example.org", 0, true, "com.google.android.gm.exchange"),
        ))
        assertEquals(listOf("a@example.org", "student@example.com", "My calendar"), g.map { it.account })
        assertEquals(listOf("Birthdays", "School"), g[1].calendars.map { it.name })
    }

    /**
     * (0.23.1, power P2 ios-net-L12, second review; iOS PowerSaveTests.test_calendarConditionalFetch, the same cases) A
     * calendar link is asked "changed?" with the validators its server gave, only while their text is on the phone; a
     * 304 is "unchanged" only when they were sent. The validators are kept only with their text saved, so a 304 can never
     * leave the school alarm on old classes.
     */
    @Test fun calendarConditionalFetch() {
        val v = CalLinkRules.validators("\"abc\"", "Mon, 01 Jan 2001 00:00:00 GMT")
        assertEquals(mapOf("If-None-Match" to "\"abc\"", "If-Modified-Since" to "Mon, 01 Jan 2001 00:00:00 GMT"), CalLinkRules.conditional(v, haveText = true))
        assertEquals(emptyMap<String, String>(), CalLinkRules.conditional(v, haveText = false))      // no text on the phone: all of it
        assertEquals(emptyMap<String, String>(), CalLinkRules.conditional(null, haveText = true))
        assertEquals(null, CalLinkRules.validators(null, ""))
        assertEquals(CalLinkRules.Validators("w", null), CalLinkRules.validators("w", null))
        assertTrue(CalLinkRules.unchanged(304, sent = true))
        assertTrue(!CalLinkRules.unchanged(304, sent = false))         // never asked: not "unchanged"
        assertTrue(!CalLinkRules.unchanged(200, sent = true))
        assertEquals("server", CalLinkRules.error(304, false))          // a stray 304 stays an error, as before
        assertEquals(v, CalLinkRules.keep(v, saved = true))
        assertEquals(null, CalLinkRules.keep(v, saved = false))
        assertEquals(emptyMap<String, String>(), CalLinkRules.conditional(CalLinkRules.keep(v, saved = false), haveText = true))
        // the store: the old text's validators are dropped (on disk at once) before a new text is written, and kept only after
        val store = SourceScan.code(File(nl.haltewekker.travelcore.TravelFiles.root, "android/app/src/main/java/nl/haltewekker/school/CalLinkStore.kt").readText())
        val refresh = store.substringAfter("suspend fun refresh(").substringBefore("// MARK")
        val drop = refresh.indexOf("setValidators(c, l.id, null, now = true)")
        val write = refresh.indexOf("f.writeText(text)")
        val keep = refresh.indexOf("CalLinkRules.keep(got.validators")
        assertTrue(drop in 0 until write && write < keep)
        assertTrue(refresh.contains("CalLinkRules.conditional(validators(c)[l.id], haveText)"))
    }
}
