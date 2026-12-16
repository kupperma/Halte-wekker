package nl.haltewekker

import nl.haltewekker.travelcore.TravelFiles
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * (0.23.1, power P2 and-net-L11 / and-ui-L6) No screen loop runs behind the screen: every `while (true)` in the screens
 * (`ui/`) sits in a `WhileShown` (or a `repeatOnLifecycle(STARTED)`), which stops with the app behind and starts again
 * at once when it is back. Two keep going behind on purpose, and only those: the dock's look (`DockFeed.send`, the core
 * dock's only clock for a docked trip that isn't watched) and the planned dock's clock (`TripDockStore.due`, which starts
 * its watch 20 minutes before you leave; not a `while (true)`).
 */
class UiLoopsTest {
    private val ui = File(TravelFiles.root, "android/app/src/main/java/nl/haltewekker/ui")
    private val openers = listOf("LaunchedEffect(", "WhileShown(", "repeatOnLifecycle(")

    /** Each loop's file and line, with the effect it runs in (the last opener before it). */
    private fun loops(): List<Triple<String, Int, String>> = ui.walkTopDown().filter { it.name.endsWith(".kt") }.flatMap { f ->
        val code = SourceScan.code(f.readText())
        Regex("""while \(true\)""").findAll(code).map { m ->
            val before = code.substring(0, m.range.first)
            val opener = openers.maxByOrNull { before.lastIndexOf(it) }!!.takeIf { before.lastIndexOf(it) >= 0 } ?: "none"
            Triple(f.relativeTo(ui).path, before.count { it == '\n' } + 1, opener)
        }.toList()
    }.toList()

    @Test fun noScreenLoopRunsBehind() {
        val all = loops()
        assertTrue("found the screens' loops", all.size >= 15)
        val behind = all.filter { it.third == "LaunchedEffect(" }
        // the dock's look only (TripDockBar: `DockFeed.send` every 15 s)
        assertEquals(behind.toString(), 1, behind.size)
        val f = File(ui, behind[0].first).readLines()[behind[0].second - 1]
        assertTrue(f, f.contains("DockFeed.send"))
    }

    /** The planned dock's clock stays a plain effect (it starts the watch with the app behind). */
    @Test fun plannedDockClockKeepsGoing() {
        val main = File(ui, "MainActivity.kt").readText()
        assertTrue(Regex("""LaunchedEffect\(dock\?\.planned\) \{\s*while \(TripDockStore\.docked\.value\?\.planned == true\)""").containsMatchIn(main))
    }
}
