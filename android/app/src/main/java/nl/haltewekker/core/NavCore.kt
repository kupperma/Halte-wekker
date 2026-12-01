package nl.haltewekker.core

/**
 * (0.13.0, iOS 0.46.0 `NavCore`, overhaul 3.0) The three tabs, Trips, Friends and You, and where you are in them: each
 * tab keeps its own pages (at most two deep), one sheet at a time over them. Back closes the sheet, then the page, then
 * goes to Trips; it never touches the trip dock. Tapping the tab you are on goes back to its top. docs/nav-vectors.json.
 */
object NavCore {
    enum class Tab(val key: String) {
        TRIPS("trips"), FRIENDS("friends"), YOU("you");
        companion object { fun of(k: String): Tab = values().first { it.key == k } }
    }

    const val MAX_DEPTH = 2

    data class State(val tab: Tab = Tab.TRIPS, val stacks: Map<Tab, List<String>> = emptyMap(), val sheet: String? = null) {
        fun stack(t: Tab): List<String> = stacks[t] ?: emptyList()
        val pages: List<String> get() = stack(tab)
        val page: String? get() = pages.lastOrNull()
    }

    sealed class Action {
        data class Select(val tab: Tab) : Action()
        data class Push(val page: String) : Action()
        data class Open(val tab: Tab, val page: String?) : Action()
        data class Sheet(val key: String) : Action()
        object Close : Action()
        object Back : Action()
    }

    data class Result(val state: State, val handled: Boolean)

    fun reduce(s: State, a: Action): Result = when (a) {
        is Action.Select -> Result(if (a.tab == s.tab) s.copy(sheet = null, stacks = s.stacks + (a.tab to emptyList()))
            else s.copy(sheet = null, tab = a.tab), true)
        is Action.Push -> {
            val st = s.stack(s.tab)
            if (st.lastOrNull() == a.page) Result(s.copy(sheet = null), true)
            else {
                val base = if (st.size >= MAX_DEPTH) st.dropLast(1) else st
                Result(s.copy(sheet = null, stacks = s.stacks + (s.tab to base + a.page)), true)
            }
        }
        is Action.Open -> Result(s.copy(sheet = null, tab = a.tab, stacks = s.stacks + (a.tab to listOfNotNull(a.page))), true)
        is Action.Sheet -> Result(s.copy(sheet = a.key), true)
        Action.Close -> Result(s.copy(sheet = null), true)
        Action.Back -> when {
            s.sheet != null -> Result(s.copy(sheet = null), true)
            s.pages.isNotEmpty() -> Result(s.copy(stacks = s.stacks + (s.tab to s.pages.dropLast(1))), true)
            s.tab != Tab.TRIPS -> Result(s.copy(tab = Tab.TRIPS), true)
            else -> Result(s, false)
        }
    }
}
