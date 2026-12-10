package nl.haltewekker.travelcore

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.io.File

/** The travel tests' file access (SPEC 3.2): the shared files under docs/travel and the repository root. */
object TravelFiles {
    /** The repository root, seen from the test's working directory (android/app under Gradle). */
    val root: File by lazy {
        listOf("../..", "..", ".").map { File(it).canonicalFile }.first { File(it, "docs/travel").isDirectory }
    }

    fun docs(name: String): File =
        listOf("../../docs/travel/$name", "../docs/travel/$name", "docs/travel/$name").map(::File).first { it.exists() }

    fun json(name: String): JsonObject = Json.parseToJsonElement(docs(name).readText()).jsonObject

    /** A source file by its repository path, for example `android/app/src/main/java/nl/haltewekker/ride/RideService.kt`. */
    fun repo(path: String): File = File(root, path)
}

/** Small readers for the vector files: null and absent read alike. */
object J {
    fun isNull(e: JsonElement?): Boolean = e == null || e is JsonNull
    fun num(e: JsonElement?): Double? = if (isNull(e)) null else e!!.jsonPrimitive.doubleOrNull
    fun long(e: JsonElement?): Long? = num(e)?.let { Num.round(it) }
    fun int(e: JsonElement?): Int? = long(e)?.toInt()
    fun str(e: JsonElement?): String? = if (isNull(e)) null else e!!.jsonPrimitive.contentOrNull
    fun bool(e: JsonElement?): Boolean? = if (isNull(e)) null else e!!.jsonPrimitive.booleanOrNull
    fun obj(e: JsonElement?): JsonObject? = if (isNull(e)) null else e!!.jsonObject
    fun arr(e: JsonElement?): JsonArray = if (isNull(e)) JsonArray(emptyList()) else e!!.jsonArray
    fun strings(e: JsonElement?): List<String> = arr(e).map { (it as JsonPrimitive).content }

    /** The cases of one section of a unit vector file (VECTORS-PLAN 3: name, in, want, why). */
    fun cases(file: JsonObject, section: String): List<JsonObject> = file[section]!!.jsonArray.map { it.jsonObject }

    /** The function sections of a unit vector file: every array member (the envelope keys are not arrays). */
    fun sections(file: JsonObject): Set<String> = file.filterValues { it is JsonArray }.keys
}

/** The steps in order and the step being built (docs/travel/tc-claims.json `order`, `current`). d1 is never shipped. */
object TravelSteps {
    private val claims: JsonObject by lazy { TravelFiles.json("tc-claims.json") }
    val order: List<String> by lazy { J.strings(claims["order"]) }
    val current: String by lazy { J.str(claims["current"])!! }

    fun known(step: String): Boolean = step == "d1" || step in order
    fun shipped(step: String): Boolean = step in order && order.indexOf(step) <= order.indexOf(current)
}

/**
 * The canonical frame JSON (VECTORS-PLAN 4.2 rule 5, 7.1): sorted keys, nulls left out, integers for times and metres.
 * Expectations read their paths here, and the runner writes it to build/travel-out for `tools/travel/compare.mjs`.
 */
object TravelCanon {
    fun frame(f: Frame): JsonObject = obj(
        "t" to JsonPrimitive(f.t),
        "watch" to f.watch?.let { w ->
            obj(
                "watching" to JsonPrimitive(w.watching), "idle" to JsonPrimitive(w.idle), "dockedKey" to w.dockedKey?.let(::JsonPrimitive),
                "anchor" to w.anchor?.let(::JsonPrimitive), "verdict" to JsonPrimitive(w.verdict.key), "hold" to JsonPrimitive(w.hold.key),
                "moved" to JsonPrimitive(w.moved), "deadline" to w.deadline?.let(::JsonPrimitive), "mayStop" to JsonPrimitive(w.mayStop),
            )
        },
    )

    /** An object with its keys sorted bytewise (`Num.compareKeys`) and null members left out. */
    fun obj(vararg members: Pair<String, JsonElement?>): JsonObject =
        JsonObject(members.filter { it.second != null && it.second !is JsonNull }.sortedWith { a, b -> Num.compareKeys(a.first, b.first) }
            .associate { it.first to it.second!! })

    /** One line of the output file: compact, in key order. */
    fun line(o: JsonObject): String = Json.encodeToString(JsonObject.serializer(), o)

    /** The member at a dotted path (`watch.anchor`), null when absent. */
    fun at(o: JsonObject, path: String): JsonElement? {
        var x: JsonElement? = o
        for (p in path.split('.')) x = (x as? JsonObject)?.get(p) ?: return null
        return x
    }
}
