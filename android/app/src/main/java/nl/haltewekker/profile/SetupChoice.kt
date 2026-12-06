package nl.haltewekker.profile

/**
 * (0.21.7) The school the setup has now, from whichever way it was chosen, and what Done still needs.
 *
 * 0.21.4 let a school come from the map (a place found by name, or a pin) besides the bundled list, but the summary
 * and Done still only looked at a school from the list: a school picked on the map, or one kept from before that isn't
 * in the list (or whose campus isn't any more), showed "Keep <name>" on step 1 and then "Your school · Not set" with
 * Done greyed out. Everything the setup shows and saves about the school now comes from [school]. Plain values, tested.
 */
object SetupChoice {
    /** The school Done saves: the list's id and campus (when it came from the list, or was kept), and the place. */
    data class Pick(val schoolId: String?, val campus: String?, val place: SavedPlace)

    /**
     * The school, best first:
     * 1. a school and campus from the list ([listed], [campus]): its place is that campus ("BUas Breda");
     * 2. a place picked on the map or found by name ([picked]);
     * 3. the school saved before ([stored]), with its saved list id and campus ([storedId], [storedCampus]) kept as
     *    they were, even if this version's list doesn't have them (nothing else changes for an older setup);
     * 4. a school from the list whose saved campus isn't there any more, with no place saved: its first campus.
     * Null when there's none.
     */
    fun school(listed: School?, campus: School.Campus?, picked: SavedPlace?,
               stored: SavedPlace?, storedId: String?, storedCampus: String?): Pick? {
        if (listed != null && campus != null)
            return Pick(listed.id, campus.label, SavedPlace("${listed.short} ${campus.label}".trim(), campus.lat, campus.lon))
        if (picked != null) return Pick(null, null, picked)
        if (stored != null) return Pick(storedId, storedCampus, stored)
        val first = listed?.campuses?.firstOrNull() ?: return null
        return school(listed, first, null, null, null, null)
    }

    /** The list's school and campus a saved profile names (either can be gone from this version's list: null). */
    fun listed(p: Profile, list: List<School>): Pair<School?, School.Campus?> {
        val s = p.schoolId?.let { id -> list.firstOrNull { it.id == id } }
        return s to s?.campuses?.firstOrNull { it.label == p.campus }
    }

    /** The school a saved profile has when the setup opens again (step 1's "Keep"). */
    fun saved(p: Profile, list: List<School>): Pick? {
        val (s, c) = listed(p, list)
        return school(s, c, null, p.school, p.schoolId, p.campus)
    }

    /** "Keep <name>" ("Keep this school" for an unnamed pin) on the school step, or null when there's nothing to keep. */
    fun keepWords(p: Pick?): String? = p?.let { pk -> name(pk.place)?.let { "Keep $it" } ?: "Keep this school" }

    /** The summary's school line: the school's name, "Set" for an unnamed pin, or "Not set". */
    fun schoolWords(p: Pick?): String = p?.let { name(it.place) ?: "Set" } ?: "Not set"

    /** What Done still needs, or null when it can go on: names only what's missing. */
    fun missingWords(hasSchool: Boolean, hasHome: Boolean): String? = when {
        !hasSchool && !hasHome -> "Your school and home are needed."
        !hasSchool -> "Your school is needed."
        !hasHome -> "Your home is needed."
        else -> null
    }

    /**
     * A place a trip can be planned to: real coordinates (finite, on the globe, not 0,0 where nothing was filled in).
     * Plan to School says "Set your school" for one that isn't.
     */
    fun usable(p: SavedPlace?): Boolean {
        if (p == null || !p.lat.isFinite() || !p.lon.isFinite()) return false
        if (p.lat !in -90.0..90.0 || p.lon !in -180.0..180.0) return false
        return !(kotlin.math.abs(p.lat) < 1e-6 && kotlin.math.abs(p.lon) < 1e-6)
    }

    /** Done can save: a school and a home, from any way of choosing them. */
    fun canFinish(hasSchool: Boolean, hasHome: Boolean): Boolean = hasSchool && hasHome

    /** A place's own name, or null for a pin's "School" (or no name). */
    private fun name(p: SavedPlace): String? = p.name.trim().takeUnless { it.isEmpty() || it == "School" }
}
