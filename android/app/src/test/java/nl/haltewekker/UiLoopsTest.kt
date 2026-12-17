package nl.haltewekker

import nl.haltewekker.travelcore.TravelFiles
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * (0.23.1, power P2 and-net-L11 / and-ui-L6) No screen loop runs behind the screen: every waiting loop in the screens
 * (`ui/`: a `while` whose body waits with `delay(`, and any `while (true)` or `while (isActive)`) runs inside a
 * `WhileShown` (or a `repeatOnLifecycle(STARTED)`), which stops with the app behind and starts again at once when it is
 * back. (Second review) The block a loop runs in is found by counting braces out from the loop (not the nearest opener
 * written before it), and a loop in a `launch` into another scope (`scope.launch {`) counts as behind: only a bare
 * `launch {` (a child of the block's own scope) goes on outward. Kept going behind on purpose, and only those
 * ([ALLOWED]): the dock's look (`DockFeed.send`, the core dock's only clock for a docked trip that isn't watched), the
 * planned dock's clock (`TripDockStore.due`, which starts its watch 20 minutes before you leave) and the map's wait of at
 * most 2 s for its size. (0.23.2, power P3) Also no refresh written as a function that calls itself after a delay
 * (`fun tick() { scope.launch { delay(…); tick() } }`, `postDelayed(this, …)`, `postDelayed(::tick, …)`): such a loop has no
 * `while` to find, and nothing stops it with the screen ([selfRefreshes]).
 */
class UiLoopsTest {
    private val ui = File(TravelFiles.root, "android/app/src/main/java/nl/haltewekker/ui")

    /** A loop: its file, line, its own text (condition and body) and the block it runs in. */
    data class Loop(val file: String, val line: Int, val text: String, val runsIn: String)

    /** The loops that keep going behind on purpose: file and a piece of the loop's own text. */
    private val allowedLoops = listOf(
        "TripDockUi.kt" to "DockFeed.send(",
        "MainActivity.kt" to "TripDockStore.due(",
        "screens/NearbyScreen.kt" to "waited < 40",
    )

    private val shownOpeners = setOf("WhileShown", "repeatOnLifecycle")
    private val behindOpeners = setOf("LaunchedEffect", "DisposableEffect", "LifecycleResumeEffect", "produceState", "SideEffect")

    /** The index of the bracket that closes the one opened at `open` (`(`/`)` or `{`/`}`), in code with no strings or comments. */
    private fun close(code: String, open: Int): Int {
        val o = code[open]; val c = if (o == '(') ')' else '}'
        var depth = 0
        for (i in open until code.length) {
            if (code[i] == o) depth++ else if (code[i] == c) { depth--; if (depth == 0) return i }
        }
        return code.length - 1
    }

    /** The callee written just before the `{` at `brace`: `LaunchedEffect`, `nl.haltewekker.ui.WhileShown`, `scope.launch`,
     *  `if`…; with whether it is a function's own declaration (`fun Name(…) {`), where the search stops. */
    private fun head(code: String, brace: Int): Pair<String, Boolean> {
        var i = brace - 1
        while (i >= 0 && code[i].isWhitespace()) i--
        if (i >= 0 && code[i] == ')') {                   // skip the call's arguments back to their `(`
            var depth = 0
            while (i >= 0) {
                if (code[i] == ')') depth++ else if (code[i] == '(') { depth--; if (depth == 0) break }
                i--
            }
            i--
            while (i >= 0 && code[i].isWhitespace()) i--
        }
        if (i >= 0 && code[i] == '>') return "->" to false     // a lambda's parameters (`{ a -> …`): not a head
        val end = i + 1
        while (i >= 0 && (code[i].isLetterOrDigit() || code[i] == '_' || code[i] == '.' || code[i] == '?')) i--
        val name = code.substring(i + 1, end)
        var j = i
        while (j >= 0 && code[j].isWhitespace()) j--
        val k = j
        while (j >= 0 && code[j].isLetter()) j--
        val before = code.substring(j + 1, k + 1)
        return name to (before == "fun")
    }

    /** Where a loop at `at` runs: the first enclosing block that decides it, counting braces outward. */
    private fun runsIn(code: String, at: Int): String {
        var depth = 0
        var i = at - 1
        while (i >= 0) {
            val ch = code[i]
            if (ch == '}') depth++
            else if (ch == '{') {
                if (depth > 0) depth-- else {
                    val (name, isFun) = head(code, i)
                    if (isFun) return "none"
                    val last = name.substringAfterLast('.')
                    if (last in shownOpeners) return "shown"
                    if (last in behindOpeners) return "behind:$last"
                    if ((last == "launch" || last == "async") && name != last) return "behind:$name"   // into another scope
                }
            }
            i--
        }
        return "none"
    }

    private val waiting = Regex("""\bwhile\s*\(""")
    private val forever = Regex("""^\(\s*(true|isActive|coroutineContext\.isActive|currentCoroutineContext\(\)\.isActive)\s*\)""")

    /** Every waiting loop in the screens, with the block it runs in. */
    private fun loops(): List<Loop> = ui.walkTopDown().filter { it.name.endsWith(".kt") }.flatMap { f ->
        val code = SourceScan.code(f.readText())
        waiting.findAll(code).mapNotNull { m ->
            val condOpen = code.indexOf('(', m.range.first)
            val condClose = close(code, condOpen)
            var b = condClose + 1
            while (b < code.length && code[b].isWhitespace()) b++
            val body = if (b < code.length && code[b] == '{') code.substring(b, close(code, b) + 1)
                       else code.substring(b, code.indexOf('\n', b).let { if (it < 0) code.length else it })
            val cond = code.substring(condOpen, condClose + 1)
            if (!forever.containsMatchIn(cond) && !body.contains("delay(")) null
            else Loop(f.relativeTo(ui).path, code.substring(0, m.range.first).count { it == '\n' } + 1, cond + body, runsIn(code, m.range.first))
        }.toList()
    }.toList()

    @Test fun noScreenLoopRunsBehind() {
        val all = loops()
        assertTrue("found the screens' loops: ${all.size}", all.size >= 20)
        val allowed = all.filter { l -> allowedLoops.any { (f, piece) -> l.file == f && l.text.contains(piece) } }
        // each allowed one is there, once, and runs behind as it should
        assertEquals(allowed.joinToString("\n"), allowedLoops.size, allowed.size)
        assertTrue(allowed.joinToString("\n"), allowed.all { it.runsIn.startsWith("behind") })
        val wrong = (all - allowed.toSet()).filter { it.runsIn != "shown" }
        assertTrue("loops that run behind the screen:\n" + wrong.joinToString("\n") { "${it.file}:${it.line} runs in ${it.runsIn}" }, wrong.isEmpty())
    }

    private val funDecl = Regex("""\bfun\s+(?:<[^>]*>\s*)?(?:[A-Za-z_][\w.]*\.)?([A-Za-z_]\w*)\s*\(""")
    private val between = Regex("""^\s*(:\s*[\w.<>?, ]+)?\s*(=\s*[\w.]+\s*(\([^()]*\))?\s*)?$""")
    private val waits = listOf("delay(", "postDelayed(", "sleep(")

    /** Functions that call themselves after a wait (their name, line), and Runnables that post themselves again. */
    private fun selfRefreshes(code: String): List<Pair<String, Int>> {
        val out = ArrayList<Pair<String, Int>>()
        for (m in funDecl.findAll(code)) {
            val name = m.groupValues[1]
            val paramsClose = close(code, m.range.last)
            val brace = code.indexOf('{', paramsClose)
            if (brace < 0 || !between.matches(code.substring(paramsClose + 1, brace))) continue
            val body = code.substring(brace, close(code, brace) + 1)
            val wait = waits.map { body.indexOf(it) }.filter { it >= 0 }.minOrNull() ?: continue
            val again = Regex("""(?<![\w.])$name\s*\(|::$name\b""")
            if (again.findAll(body).any { it.range.first > wait }) out.add(name to code.substring(0, m.range.first).count { it == '\n' } + 1)
        }
        Regex("""postDelayed\(\s*this\b""").findAll(code).forEach { out.add("this" to code.substring(0, it.range.first).count { c -> c == '\n' } + 1) }
        return out
    }

    @Test fun noScreenRefreshCallsItselfAfterADelay() {
        val found = ui.walkTopDown().filter { it.name.endsWith(".kt") }.flatMap { f ->
            selfRefreshes(SourceScan.code(f.readText())).map { (n, line) -> "${f.relativeTo(ui).path}:$line $n" }
        }.toList()
        assertTrue("refreshes that call themselves after a delay (use a loop in WhileShown):\n" + found.joinToString("\n"), found.isEmpty())
    }

    @Test fun findsARefreshThatCallsItself() {
        fun names(src: String) = selfRefreshes(SourceScan.code(src)).map { it.first }
        assertEquals(listOf("tick"), names("fun tick() { scope.launch { delay(1000); tick() } }"))
        assertEquals(listOf("tick"), names("fun tick() = scope.launch { delay(1000); tick() }"))
        assertEquals(listOf("tick"), names("private fun tick(x: Int): Job = scope.launch {\n kotlinx.coroutines.delay(5)\n tick(x + 1)\n}"))
        assertEquals(listOf("tick"), names("fun tick() { handler.postDelayed(::tick, 1000) }"))
        assertEquals(listOf("this"), names("val r = object : Runnable { override fun run() { draw(); h.postDelayed(this, 1000) } }"))
        assertEquals(emptyList<String>(), names("fun a() { delay(1); b() }"))
        assertEquals(emptyList<String>(), names("fun a() { a2(); x.a(); delay(1) }"))
        assertEquals(emptyList<String>(), names("fun a(): Int = 5\nfun b() { delay(1); a() }"))
    }

    /** The search itself: a loop after a closed `WhileShown` block, in another scope's `launch`, or in a plain effect, is behind. */
    @Test fun findsTheBlockALoopRunsIn() {
        fun one(src: String): String {
            val code = SourceScan.code(src)
            return runsIn(code, waiting.find(code)!!.range.first)
        }
        assertEquals("shown", one("fun A() { WhileShown(Unit) { while (true) { delay(1) } } }"))
        assertEquals("shown", one("fun A() { WhileShown(k) { launch { while (true) { delay(1) } } } }"))
        assertEquals("shown", one("fun A() { LaunchedEffect(Unit) { lifecycle.repeatOnLifecycle(STARTED) { while (true) { delay(1) } } } }"))
        assertEquals("behind:LaunchedEffect", one("fun A() { WhileShown(Unit) { tick() }\n LaunchedEffect(Unit) { while (true) { delay(1) } } }"))
        assertEquals("behind:scope.launch", one("fun A() { WhileShown(Unit) { scope.launch { while (true) { delay(1) } } } }"))
        assertEquals("behind:LaunchedEffect", one("fun A() { LaunchedEffect(Unit) { if (x) { while (isActive) { delay(1) } } } }"))
        assertEquals("none", one("fun A() { while (true) { delay(1) } }"))
        assertEquals("shown", one("fun A() { WhileShown(Unit) { list.forEach { x -> while (x.go) { delay(1) } } } }"))
    }

    /** The planned dock's clock stays a plain effect (it starts the watch with the app behind). */
    @Test fun plannedDockClockKeepsGoing() {
        val main = File(ui, "MainActivity.kt").readText()
        assertTrue(Regex("""LaunchedEffect\(dock\?\.planned\) \{\s*while \(TripDockStore\.docked\.value\?\.planned == true\)""").containsMatchIn(main))
    }
}
