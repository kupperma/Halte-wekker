package nl.haltewekker

import nl.haltewekker.profile.SchoolCatalog
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** The iOS app's own Schools.json (the Android build copies it in), read and searched as iOS `SchoolCatalog` does. */
class SchoolCatalogTest {
    private val list = SchoolCatalog.decode(File("../../ios/App/Schools.json").readText())

    @Test fun readsTheSharedList() {
        assertTrue(list.size >= 50)
        assertTrue(list.all { it.campuses.isNotEmpty() })
        assertTrue(list.flatMap { it.campuses }.all { it.lat in 50.7..53.6 && it.lon in 3.3..7.25 })
    }

    @Test fun searches() {
        assertEquals("uva", SchoolCatalog.search("uva", list).first().school.id)
        val vu = SchoolCatalog.search("Universiteit van Amsterdam", list).first()
        assertEquals("uva", vu.school.id)
        val sci = SchoolCatalog.search("uva science", list).first()
        assertEquals(listOf("Science Park"), sci.campuses.map { it.name })
        assertTrue(SchoolCatalog.search("", list).isEmpty())
        assertTrue(SchoolCatalog.search("zzzqqq", list).isEmpty())
    }

    /** (0.21.3) Field case: KW1C in Veghel was missing (only the 's-Hertogenbosch campus was in the list). */
    @Test fun kw1cHasItsVeghelCampus() {
        val all = SchoolCatalog.search("Koning Willem I College", list).first()
        assertEquals("kw1c", all.school.id)
        assertTrue("Veghel" in all.campuses.map { it.city })
        assertTrue("’s-Hertogenbosch" in all.campuses.map { it.city })
        assertEquals(listOf("Veghel"), SchoolCatalog.search("KW1C Veghel", list).first().campuses.map { it.city })
        assertEquals("Veghel", SchoolCatalog.search("kw1c", list, near = nl.haltewekker.core.GeoPoint(51.6155, 5.5440)).first().campuses.first().city)
    }

    @Test fun wordsFoldAccentsAndKeepTheSlash() {
        assertEquals(listOf("tu/e", "eindhoven"), SchoolCatalog.words("TU/e, Eindhoven"))
        assertEquals(listOf("s", "hertogenbosch"), SchoolCatalog.words("’s-Hertogenbosch"))
        assertEquals(listOf("cafe"), SchoolCatalog.words("Café"))
        assertTrue(SchoolCatalog.decode("not json").isEmpty())
        assertTrue(SchoolCatalog.decode("""[{"id":"x","name":"No campus","campuses":[]}, {"id":"y"}]""").isEmpty())
    }
}
