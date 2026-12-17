package nl.haltewekker

import nl.haltewekker.core.CalmMotion
import nl.haltewekker.travelcore.TravelFiles
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (power P3 2.8, D3) The lively bits calm down: nothing on screen loops forever (`CalmMotion`). */
class CalmMotionTest {
    private val ui = File(TravelFiles.root, "android/app/src/main/java/nl/haltewekker/ui")
    private val map = File(TravelFiles.root, "android/app/src/main/java/nl/haltewekker/map")

    @Test fun movesOnlyForItsRun() {
        assertTrue(CalmMotion.moves(false, 0.0, CalmMotion.MUSIC_FOR))
        assertTrue(CalmMotion.moves(false, 5.9, CalmMotion.MUSIC_FOR))
        assertFalse(CalmMotion.moves(false, 6.0, CalmMotion.MUSIC_FOR))
        assertFalse(CalmMotion.moves(true, 0.0, CalmMotion.MUSIC_FOR))           // animations off: never
        assertFalse(CalmMotion.moves(false, -1.0, CalmMotion.MUSIC_FOR))
        assertFalse(CalmMotion.moves(false, Double.NaN, CalmMotion.MUSIC_FOR))
    }

    @Test fun runsAreAFewSeconds() {
        assertTrue(CalmMotion.BOB_STEPS * 0.6 <= 5)
        assertTrue(CalmMotion.BREATHS * 1.6 <= 5)
        assertTrue(CalmMotion.HERE_BOBS * 1.2 <= 5)
        assertTrue(CalmMotion.SKELETON_PULSES * 1.8 <= 6)
        assertTrue(CalmMotion.MUSIC_FOR <= 6)
        assertEquals(30, CalmMotion.MAP_FPS)
    }

    @Test fun homeMapStillAsksEvery30s() {
        // a step every 5 s, the vehicles asked on every 6th: every 30 s, as before (P2: every 10th of 3 s)
        assertEquals(listOf(0, 6, 12), (0 until 18).filter { CalmMotion.asks(it) })
        assertEquals(CalmMotion.ASK_EVERY, (CalmMotion.ASK_EVERY / CalmMotion.MOVE_ON_EVERY).toInt() * CalmMotion.MOVE_ON_EVERY, 0.0)
    }

    /** No screen animation repeats forever: an infinite transition or an `infiniteRepeatable` spec (D3). */
    @Test fun noScreenAnimationLoopsForever() {
        val found = (ui.walkTopDown() + map.walkTopDown()).filter { it.name.endsWith(".kt") }.flatMap { f ->
            val code = SourceScan.code(f.readText())
            Regex("""\b(rememberInfiniteTransition|infiniteRepeatable)\s*\(""").findAll(code)
                .map { "${f.name}:${code.substring(0, it.range.first).count { c -> c == '\n' } + 1} ${it.groupValues[1]}" }
        }.toList()
        assertTrue("animations that loop forever (bound them, `CalmMotion`):\n" + found.joinToString("\n"), found.isEmpty())
    }

    /** Every map view draws at most 30 frames a second. */
    @Test fun mapsCapTheirFrames() {
        val views = (ui.walkTopDown() + map.walkTopDown()).filter { it.name.endsWith(".kt") }.mapNotNull { f ->
            val code = SourceScan.code(f.readText())
            val made = Regex("""\bMapView\(context\)\.apply\s*\{""").findAll(code).count()
            if (made == 0) null else Triple(f.name, made, Regex("""setMaximumFps\(""").findAll(code).count())
        }.toList()
        assertTrue("map views found: $views", views.size >= 4)
        assertTrue("a map view without a frame cap: $views", views.all { it.second == it.third })
    }
}
