package nl.haltewekker

/**
 * Source reading for the travel harness tests (SPEC A.2-A.5): function bodies, code without comments and strings,
 * forbidden reads, tagged call sites. The iOS twins (LegacyReaderTests, LegacyDeciderTests, HostGrepTests) follow the
 * same rules, which the `about` texts of docs/travel/legacy-readers.json, decider-allow.json and host-greps.json state.
 */
object SourceScan {
    /**
     * The text with comments and string or character literal contents replaced by spaces, line breaks kept, so line
     * numbers and columns stay. Handles `//`, nested `/* */`, `"…"` with escapes, `"""…"""`, and Kotlin `'…'` (`kotlin`).
     * Interpolations stay code, because a read inside one is a read: Kotlin `${ … }` (to its matching brace) and
     * `$name`, Swift `\( … )` (to its matching parenthesis), with strings and comments inside them handled the same way.
     * The `$` or `\` that opens one is blanked (kept with `keepStrings`); its brackets stay, so brace counts stay right.
     */
    fun code(text: String, kotlin: Boolean = true, keepStrings: Boolean = false): String =
        Blanker(text, kotlin, keepStrings).run()

    private class Blanker(val text: String, val kotlin: Boolean, val keepStrings: Boolean) {
        private val out = StringBuilder(text.length)
        private var i = 0
        private val n = text.length

        fun run(): String { code(null); return out.toString() }

        private fun blank(c: Char) { out.append(if (c == '\n') '\n' else ' ') }
        private fun inString(c: Char) { if (keepStrings) out.append(c) else blank(c) }

        /** Code up to the `close` bracket that matches (appended), or to the end when `close` is null. */
        private fun code(close: Char?) {
            val open = when (close) { '}' -> '{'; ')' -> '('; else -> null }
            var depth = 0
            while (i < n) {
                val c = text[i]
                when {
                    c == '/' && i + 1 < n && text[i + 1] == '/' -> while (i < n && text[i] != '\n') { blank(text[i]); i++ }
                    c == '/' && i + 1 < n && text[i + 1] == '*' -> blockComment()
                    c == '"' && text.startsWith("\"\"\"", i) -> string(raw = true)
                    c == '"' -> string(raw = false)
                    kotlin && c == '\'' -> char()
                    else -> {
                        out.append(c); i++
                        if (c == open) depth++
                        if (c == close) { if (depth == 0) return; depth-- }
                    }
                }
            }
        }

        private fun blockComment() {
            var depth = 0
            while (i < n) {
                if (text.startsWith("/*", i)) { depth++; blank(text[i]); blank(text[i + 1]); i += 2; continue }
                if (text.startsWith("*/", i)) { depth--; blank(text[i]); blank(text[i + 1]); i += 2; if (depth == 0) return; continue }
                blank(text[i]); i++
            }
        }

        /** A `"…"` (to the quote or the line end) or `"""…"""` string, its interpolations as code. */
        private fun string(raw: Boolean) {
            val quote = if (raw) "\"\"\"" else "\""
            out.append(quote); i += quote.length
            while (i < n && !text.startsWith(quote, i) && (raw || text[i] != '\n')) {
                val c = text[i]
                when {
                    kotlin && c == '$' && i + 1 < n && text[i + 1] == '{' -> {
                        inString(c); i++
                        out.append('{'); i++
                        code('}')
                    }
                    kotlin && c == '$' && i + 1 < n && (text[i + 1].isLetter() || text[i + 1] == '_') -> {
                        inString(c); i++
                        while (i < n && (text[i].isLetterOrDigit() || text[i] == '_')) { out.append(text[i]); i++ }
                    }
                    !kotlin && c == '\\' && i + 1 < n && text[i + 1] == '(' -> {
                        inString(c); i++
                        out.append('('); i++
                        code(')')
                    }
                    c == '\\' && i + 1 < n && !(kotlin && raw) -> { inString(c); inString(text[i + 1]); i += 2 }
                    else -> { inString(c); i++ }
                }
            }
            if (text.startsWith(quote, i)) { out.append(quote); i += quote.length }
        }

        /** A Kotlin character literal: no interpolation. */
        private fun char() {
            out.append('\''); i++
            while (i < n && text[i] != '\'' && text[i] != '\n') {
                if (text[i] == '\\' && i + 1 < n) { inString(text[i]); i++ }
                inString(text[i]); i++
            }
            if (i < n && text[i] == '\'') { out.append('\''); i++ }
        }
    }

    /**
     * Where the body of the first declaration whose line matches `decl` (a regex on code, for example `fun setVehicle\b`)
     * lies: from the start of that line to the brace that closes the first `{` after it. Braces are counted on code
     * (comments and strings blanked), so the range is the same in the raw text. Null if not found or not closed.
     */
    fun bodyRange(text: String, decl: String, kotlin: Boolean = true): IntRange? {
        val c = code(text, kotlin)
        val rx = Regex(decl)
        var lineStart = 0
        for (line in c.split('\n')) {
            if (rx.containsMatchIn(line)) return braced(c, lineStart)
            lineStart += line.length + 1
        }
        return null
    }

    /** The body (as [bodyRange]) with comments and strings blanked. */
    fun body(text: String, decl: String, kotlin: Boolean = true): String? =
        bodyRange(text, decl, kotlin)?.let { code(text, kotlin).substring(it) }

    private fun braced(c: String, from: Int): IntRange? {
        var depth = 0
        var opened = false
        for (i in from until c.length) {
            when (c[i]) {
                '{' -> { depth++; opened = true }
                '}' -> { depth--; if (opened && depth == 0) return from..i }
            }
        }
        return null
    }

    /**
     * Forbidden reads (SPEC A.2, as tightened in docs/travel/legacy-readers.json): every use of `name` as a whole
     * identifier in code (not a comment or string) unless the member chain it ends is rooted at one of `roots`.
     * `frame.ride.nextStop` passes with roots {frame}; `nextStop`, `self.nextStop`, `trip.shownArrival`, `s?.eta` fail.
     * A name written with a leading dot (`.eta`) counts only as a member read: `s?.eta` fails, a bare `eta` (a local, a
     * named argument `eta =`) passes. Returns "line N: <line>" per hit, 1-based.
     */
    fun reads(text: String, names: Collection<String>, roots: Collection<String> = listOf("frame"), kotlin: Boolean = true): List<String> {
        val c = code(text, kotlin)
        val lines = c.split('\n')
        val raw = text.split('\n')
        val hits = mutableListOf<String>()
        for ((ln, line) in lines.withIndex()) {
            for (entry in names) {
                val member = entry.startsWith(".")
                val name = entry.removePrefix(".")
                for (m in Regex("(?<![A-Za-z0-9_\$])" + Regex.escape(name) + "(?![A-Za-z0-9_])").findAll(line)) {
                    val r = root(line, m.range.first)
                    if (member && r == null) continue
                    if (r !in roots) hits += "line ${ln + 1}: ${raw.getOrElse(ln) { "" }.trim()}"
                }
            }
        }
        return hits.distinct()
    }

    /** The first identifier of the member chain that ends just before `at` (`a.b?.c!!.` gives a), or null for a bare name. */
    fun root(line: String, at: Int): String? {
        var i = at
        var root: String? = null
        while (true) {
            var j = i
            if (j >= 1 && line[j - 1] == '.') j-- else return root
            while (j >= 1 && (line[j - 1] == '?' || line[j - 1] == '!')) j--
            while (j >= 1 && line[j - 1] == ' ') j--
            val end = j
            while (j >= 1 && (line[j - 1].isLetterOrDigit() || line[j - 1] == '_' || line[j - 1] == '$')) j--
            if (j == end) return "?"           // a call or subscript result: no named root
            root = line.substring(j, end)
            i = j
        }
    }

    /** Lines matching `pattern` in code, leaving out definition lines (func/fun) and whole-line comments (A.3 count). */
    fun sites(text: String, pattern: String, kotlin: Boolean = true): List<Int> {
        val rx = Regex(pattern)
        val def = Regex("^\\s*(?:(?:public|private|internal|fileprivate|protected|override|open|static|final|inline|suspend|@\\w+(?:\\([^)]*\\))?)\\s+)*(?:func|fun)\\s")
        val comment = Regex("^\\s*(//|\\*|/\\*)")
        return text.split('\n').withIndex().filter { (_, l) -> !comment.containsMatchIn(l) && !def.containsMatchIn(l) && rx.containsMatchIn(l) }
            .map { it.index + 1 }
    }

    /** The A.3 tag of a site line: `// TC: <tag>` on that line or the line above it (1-based `line`). */
    fun tagOf(text: String, line: Int): String? {
        val lines = text.split('\n')
        val rx = Regex("//\\s*TC:\\s*(.+?)\\s*$")
        for (l in listOf(line, line - 1)) {
            val m = lines.getOrNull(l - 1)?.let { rx.find(it) } ?: continue
            return m.groupValues[1]
        }
        return null
    }
}
