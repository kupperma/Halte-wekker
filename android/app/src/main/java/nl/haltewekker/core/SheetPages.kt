package nl.haltewekker.core

/**
 * (0.16.0, iOS 0.49.0 `SheetPages`, overhaul 3.3) The pages inside one sheet. A sheet never opens a sheet: it pushes
 * inside itself, at most two deep (`page › detail`). The open trip's: the stops around you and a stop in them. A page
 * can live inside another one's page (`PARENTS`: a stop is drawn in the stops' page, under their map); it opens on its
 * parent. Back pops one page; at the sheet's own top, back is the sheet's (it closes, the trip goes to the dock).
 * docs/sheet-pages-vectors.json. Nothing here decides the watching, GPS or the alarm.
 */
object SheetPages {
    const val MAX_DEPTH = 2

    /** A page drawn inside another page: a stop inside the stops around you. */
    val PARENTS: Map<String, String> = mapOf("stop" to "stops")

    fun inline(p: String): Boolean = PARENTS.containsKey(p)

    /** The pages with a screen of their own: the inline ones are drawn in their parent. */
    fun screens(s: List<String>): List<String> = s.filter { !inline(it) }

    /** Open `p`. Open already: back to it. A page with a parent opens on it. At the deepest, the top page makes way. */
    fun push(s: List<String>, p: String): List<String> {
        val i = s.indexOf(p)
        if (i >= 0) return s.take(i + 1)
        var n = s
        val parent = PARENTS[p]
        if (parent != null) {
            val j = n.indexOf(parent)
            n = if (j >= 0) n.take(j + 1) else push(n, parent)
            if (n.size >= MAX_DEPTH) n = n.takeLast(MAX_DEPTH - 1)
        } else if (n.size >= MAX_DEPTH) {
            n = n.dropLast(1)
        }
        return n + p
    }

    /** Back: one page off. False: none is open (it's the sheet's own back: it closes). */
    fun back(s: List<String>): Pair<List<String>, Boolean> = if (s.isEmpty()) s to false else s.dropLast(1) to true

    /** A page that can't stay (the stops around you at bus speed): it goes, and the pages over it. */
    fun drop(s: List<String>, p: String): List<String> {
        val i = s.indexOf(p)
        return if (i < 0) s else s.take(i)
    }
}
