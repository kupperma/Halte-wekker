package nl.haltewekker

import kotlinx.serialization.json.Json
import nl.haltewekker.profile.Profile
import nl.haltewekker.profile.SavedPlace
import nl.haltewekker.profile.SchoolCatalog
import nl.haltewekker.profile.SetupChoice
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * (0.21.7) The setup's school from every way of choosing it, and what Done needs. 0.21.4–0.21.6 showed "Keep Sint
 * Lucas" on step 1 (a school picked on the map) and then "Your school · Not set" with Done greyed out.
 */
class SetupChoiceTest {
    private val list = SchoolCatalog.decode(File("../../ios/App/Schools.json").readText())
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    private val buas = list.first { it.id == "buas" }
    private val kw1c = list.first { it.id == "kw1c" }
    private val sintLucas = SavedPlace("Sint Lucas", 51.4416, 5.4697)

    /** What the setup shows and saves for a profile saved by any version, if you keep everything. */
    private fun keep(saved: String): SetupChoice.Pick? = SetupChoice.saved(json.decodeFromString<Profile>(saved), list)

    @Test fun schoolFromTheList() {
        val p = SetupChoice.school(buas, buas.campuses[0], null, null, null, null)!!
        assertEquals("buas", p.schoolId); assertEquals("Breda", p.campus); assertEquals("BUas Breda", p.place.name)
        assertEquals(buas.campuses[0].lat, p.place.lat, 0.0)
        assertEquals("Keep BUas Breda", SetupChoice.keepWords(p)); assertEquals("BUas Breda", SetupChoice.schoolWords(p))
    }

    @Test fun aKw1cCampusFromTheList() {
        val veghel = kw1c.campuses.first { it.city == "Veghel" }
        val p = SetupChoice.school(kw1c, veghel, null, null, null, null)!!
        assertEquals("kw1c", p.schoolId); assertEquals("Veghel", p.campus); assertEquals("KW1C Veghel", p.place.name)
        assertEquals(veghel.lat, p.place.lat, 0.0); assertEquals(veghel.lon, p.place.lon, 0.0)
    }

    @Test fun aPlaceFoundOnTheMapUnderSchoolsCounts() {
        // the field bug: Sint Lucas wasn't in the list (0.21.6); picked from "On the map"
        val p = SetupChoice.school(null, null, sintLucas, null, null, null)!!
        assertNull(p.schoolId); assertNull(p.campus); assertEquals(sintLucas, p.place)
        assertEquals("Keep Sint Lucas", SetupChoice.keepWords(p))
        assertEquals("Sint Lucas", SetupChoice.schoolWords(p))
        assertTrue(SetupChoice.canFinish(true, true)); assertNull(SetupChoice.missingWords(true, true))
    }

    @Test fun sintLucasIsInTheListNow() {
        val sl = list.first { it.id == "sintlucas" }
        val ehv = sl.campuses.first { it.label == "Eindhoven" }
        assertEquals(51.4469, ehv.lat, 0.001); assertEquals(5.4547, ehv.lon, 0.001)
        assertTrue(sl.campuses.any { it.label == "Boxtel" })
        val hits = SchoolCatalog.search("Sint Lucas", list)
        assertEquals("sintlucas", hits.first().school.id)
        assertEquals("sintlucas", SchoolCatalog.search("sint-lucas eindhoven", list).first().school.id)
        val p = SetupChoice.school(sl, ehv, null, null, null, null)!!
        assertEquals("Sint Lucas Eindhoven", p.place.name); assertEquals("Keep Sint Lucas Eindhoven", SetupChoice.keepWords(p))
    }

    @Test fun aPinOnTheMapCounts() {
        val pin = SavedPlace("School", 51.5, 4.8)
        val p = SetupChoice.school(null, null, pin, null, null, null)!!
        assertEquals(pin, p.place)
        assertEquals("Keep this school", SetupChoice.keepWords(p)); assertEquals("Set", SetupChoice.schoolWords(p))
    }

    @Test fun aNewPickBeatsTheSavedOne() {
        // saved BUas, now a place on the map: the place, with no list id
        val p = SetupChoice.school(null, null, sintLucas, SavedPlace("BUas Breda", 51.58, 4.79), "buas", "Breda")!!
        assertEquals(sintLucas, p.place); assertNull(p.schoolId); assertNull(p.campus)
        // saved a map place, now one from the list
        val q = SetupChoice.school(buas, buas.campuses[0], null, sintLucas, null, null)!!
        assertEquals("buas", q.schoolId); assertEquals("BUas Breda", q.place.name)
    }

    @Test fun nothingChosen() {
        assertNull(SetupChoice.school(null, null, null, null, null, null))
        assertNull(SetupChoice.keepWords(null)); assertEquals("Not set", SetupChoice.schoolWords(null))
    }

    @Test fun doneNamesOnlyWhatIsMissing() {
        assertEquals("Your school and home are needed.", SetupChoice.missingWords(false, false))
        assertEquals("Your school is needed.", SetupChoice.missingWords(false, true))
        assertEquals("Your home is needed.", SetupChoice.missingWords(true, false))
        assertNull(SetupChoice.missingWords(true, true))
        assertFalse(SetupChoice.canFinish(false, true)); assertFalse(SetupChoice.canFinish(true, false))
        assertFalse(SetupChoice.canFinish(false, false)); assertTrue(SetupChoice.canFinish(true, true))
    }

    // Kept from a saved profile (setting up again), as older versions saved it.

    @Test fun keepAListSchoolSavedBefore0214() {
        val c = buas.campuses[0]
        val p = keep("""{"setupDone":true,"schoolId":"buas","campus":"Breda","school":{"name":"BUas Breda","lat":${c.lat},"lon":${c.lon}},"home":{"name":"Home","lat":51.5,"lon":4.7}}""")!!
        assertEquals("buas", p.schoolId); assertEquals("Breda", p.campus); assertEquals("BUas Breda", p.place.name)
        assertEquals("Keep BUas Breda", SetupChoice.keepWords(p))
    }

    @Test fun keepAMapSchoolSavedBy0214() {
        // the friend's phone: setting up again keeps Sint Lucas, and Done goes on
        val p = keep("""{"version":1,"setupDone":true,"schoolId":null,"campus":null,"school":{"name":"Sint Lucas","lat":51.4416,"lon":5.4697,"stopIds":[]},"home":{"name":"Home","lat":51.45,"lon":5.48,"stopIds":["x"]}}""")!!
        assertNull(p.schoolId); assertEquals("Sint Lucas", p.place.name)
        assertEquals("Keep Sint Lucas", SetupChoice.keepWords(p)); assertEquals("Sint Lucas", SetupChoice.schoolWords(p))
    }

    @Test fun keepASchoolTheListNoLongerHas() {
        // an id this list doesn't have: the saved place, the id kept as it was
        val p = keep("""{"setupDone":true,"schoolId":"gone-school","campus":"Old town","school":{"name":"Old School","lat":52.0,"lon":5.0}}""")!!
        assertEquals("gone-school", p.schoolId); assertEquals("Old town", p.campus); assertEquals("Old School", p.place.name)
        assertEquals("Keep Old School", SetupChoice.keepWords(p))
    }

    @Test fun keepACampusTheListNamesDifferentlyNow() {
        // the school is in the list but its saved campus label isn't: the saved place, not "Not set"
        val p = keep("""{"setupDone":true,"schoolId":"kw1c","campus":"Den Bosch","school":{"name":"KW1C Den Bosch","lat":51.69,"lon":5.29}}""")!!
        assertEquals("kw1c", p.schoolId); assertEquals("Den Bosch", p.campus); assertEquals("KW1C Den Bosch", p.place.name)
        assertEquals(51.69, p.place.lat, 0.0)
    }

    @Test fun aListSchoolWithNeitherItsCampusNorAPlace() {
        // only the id was left: the school's first campus
        val p = keep("""{"setupDone":true,"schoolId":"kw1c","campus":"Den Bosch"}""")!!
        assertEquals("kw1c", p.schoolId); assertEquals(kw1c.campuses[0].label, p.campus)
        assertEquals(kw1c.campuses[0].lat, p.place.lat, 0.0)
    }

    @Test fun aNewStudentOrATestSetupHasNoSchool() {
        assertNull(keep("""{}"""))
        assertNull(SetupChoice.saved(Profile(), list))
        assertNull(keep("""{"setupDone":false,"home":{"name":"Home","lat":51.5,"lon":4.7}}"""))
    }

    @Test fun listedReadsTheSavedIdAndCampus() {
        val (s, c) = SetupChoice.listed(Profile(schoolId = "kw1c", campus = "Tiel"), list)
        assertEquals("kw1c", s?.id); assertEquals("Tiel", c?.label)
        val (s2, c2) = SetupChoice.listed(Profile(schoolId = "nope", campus = "Tiel"), list)
        assertNull(s2); assertNull(c2)
    }

    @Test fun aSpotATripCanBePlannedTo() {
        assertTrue(SetupChoice.usable(sintLucas))
        assertTrue(SetupChoice.usable(SavedPlace("School", 51.5, 4.8)))
        assertFalse(SetupChoice.usable(null))
        assertFalse(SetupChoice.usable(SavedPlace("Sint Lucas", 0.0, 0.0)))
        assertFalse(SetupChoice.usable(SavedPlace("x", Double.NaN, 5.0)))
        assertFalse(SetupChoice.usable(SavedPlace("x", 51.0, Double.POSITIVE_INFINITY)))
        assertFalse(SetupChoice.usable(SavedPlace("x", 95.0, 5.0)))
        assertFalse(SetupChoice.usable(SavedPlace("x", 51.0, 200.0)))
        // every campus in the list can be planned to
        for (s in list) for (c in s.campuses) assertTrue("${s.id} ${c.label}", SetupChoice.usable(SavedPlace(c.label, c.lat, c.lon)))
    }
}
