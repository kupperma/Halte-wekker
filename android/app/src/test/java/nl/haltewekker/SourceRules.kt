package nl.haltewekker

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import nl.haltewekker.travelcore.TravelFiles

/** (travel S5) A host-grep rule written in a test (the same check as host-greps.json's, `HostGrepTest.problems`). */
object SourceRules {
    fun source(path: String): String = TravelFiles.repo(path).readText()

    /** The failed rules: `within` a declaration's body (null: the whole text), comments left out, strings kept. */
    fun problems(text: String, within: String?, mustContain: List<String>, mustNotContain: List<String> = emptyList()): List<String> {
        val e = buildJsonObject {
            if (within != null) put("within", JsonPrimitive(within))
            put("mustContain", JsonArray(mustContain.map(::JsonPrimitive)))
            put("mustNotContain", JsonArray(mustNotContain.map(::JsonPrimitive)))
        }
        return HostGrepTest().problems(e, text)
    }
}
