package nl.haltewekker.ride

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
import nl.haltewekker.travelcore.ItinLeg
import nl.haltewekker.travelcore.ItinOffer
import nl.haltewekker.travelcore.Memo
import nl.haltewekker.travelcore.SnapRide
import nl.haltewekker.travelcore.Snapshot

/**
 * (travel S5, SPEC 3.8) The travel core's Memo as JSON: the shared files' form (null members left out, lists kept), the
 * text the host stores (`RideState.travelMemo` with a ride, else the dock's prefs; `TravelHost`) and reads back for the
 * `restore` event on launch. Only the host writes it, only from the core's `memo` effect.
 */
object TravelMemo {
    fun toJson(m: Memo): JsonObject = obj(
        "tripKey" to m.tripKey?.let(::JsonPrimitive),
        "snap" to m.snap?.let(::snap),
        "planned" to JsonPrimitive(m.planned),
        "remind" to m.remind?.let(::JsonPrimitive),
        "version" to JsonPrimitive(m.version),
        "plannedBy" to JsonArray(m.plannedBy.map(::JsonPrimitive)),
        "told" to JsonArray(m.told.map(::JsonPrimitive)),
        "once" to JsonArray(m.once.map(::JsonPrimitive)),
        // (travel S7) the itinerary, once an edit was applied
        "legs" to m.legs?.let { l -> JsonArray(l.map(::leg)) },
        "userLegs" to m.userLegs?.let { l -> JsonArray(l.map(::leg)) },
        "userVersion" to m.userVersion?.let(::JsonPrimitive),
        "dest" to m.dest?.let(::JsonPrimitive),
        "offer" to m.offer?.let { o -> obj("kind" to JsonPrimitive(o.kind), "to" to JsonPrimitive(o.to), "version" to JsonPrimitive(o.version)) },
    )

    private fun leg(l: ItinLeg): JsonObject = obj("by" to JsonPrimitive(l.by), "line" to JsonPrimitive(l.line), "no" to JsonPrimitive(l.no),
        "ride" to JsonPrimitive(l.ride), "to" to JsonPrimitive(l.to))

    private fun legOf(e: JsonElement): ItinLeg? = (e as? JsonObject)?.let { o ->
        ItinLeg(num(o["no"])?.toInt() ?: return null, str(o["ride"]) ?: return null, str(o["line"]) ?: "", str(o["to"]) ?: return null, str(o["by"]) ?: return null)
    }

    private fun legs(e: JsonElement?): List<ItinLeg>? = if (e == null || e is JsonNull) null else e.jsonArray.mapNotNull(::legOf)

    private fun snap(s: Snapshot): JsonObject = obj(
        "key" to JsonPrimitive(s.key),
        "rides" to JsonArray(s.rides.map { r ->
            obj("trip" to JsonPrimitive(r.trip), "line" to JsonPrimitive(r.line), "from" to JsonPrimitive(r.from), "dep" to JsonPrimitive(r.dep),
                "at" to JsonPrimitive(r.at), "kind" to r.kind?.let(::JsonPrimitive), "arr" to r.arr?.let(::JsonPrimitive))
        }),
        "start" to JsonPrimitive(s.start),
        "end" to s.end?.let(::JsonPrimitive),
    )

    private fun obj(vararg members: Pair<String, JsonElement?>): JsonObject =
        JsonObject(members.filter { it.second != null }.sortedBy { it.first }.associate { it.first to it.second!! })

    private fun str(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.contentOrNull
    private fun num(e: JsonElement?): Double? = if (e == null || e is JsonNull) null else e.jsonPrimitive.doubleOrNull
    private fun strings(e: JsonElement?): List<String> = if (e == null || e is JsonNull) emptyList() else e.jsonArray.mapNotNull { str(it) }

    /** The memo of a stored object; an empty object is the empty memo (first launch). */
    fun fromJson(o: JsonObject): Memo {
        val sn = (o["snap"] as? JsonObject)?.let { s ->
            Snapshot(str(s["key"]) ?: "", s["rides"]?.jsonArray?.map { it.jsonObject }?.map { r ->
                SnapRide(str(r["trip"]) ?: "", str(r["line"]) ?: "", str(r["from"]) ?: "", num(r["dep"])?.toLong() ?: 0L,
                    num(r["at"])?.toLong() ?: 0L, str(r["kind"]), num(r["arr"])?.toLong())
            } ?: emptyList(), num(s["start"])?.toLong() ?: 0L, num(s["end"])?.toLong())
        }
        val key = str(o["tripKey"])
        return Memo(tripKey = key, snap = if (key != null && sn != null && sn.rides.isNotEmpty()) sn else null,
            planned = (o["planned"] as? JsonPrimitive)?.booleanOrNull ?: false, remind = str(o["remind"]),
            version = num(o["version"])?.toInt() ?: 0, plannedBy = strings(o["plannedBy"]), told = strings(o["told"]), once = strings(o["once"]),
            legs = legs(o["legs"]), userLegs = legs(o["userLegs"]), userVersion = num(o["userVersion"])?.toInt(), dest = str(o["dest"]),
            offer = (o["offer"] as? JsonObject)?.let { f ->
                val k = str(f["kind"]); val v = num(f["version"])?.toInt(); val to = str(f["to"])
                if (k != null && v != null && to != null) ItinOffer(k, v, to) else null
            })
            .let { if (it.snap == null) it.copy(tripKey = null) else it }
    }

    fun encode(m: Memo): String = Json.encodeToString(JsonObject.serializer(), toJson(m))

    /** The stored text read back; null when it is missing or not a memo (then the restore starts empty). */
    fun decode(text: String?): Memo? = try {
        text?.takeIf { it.isNotBlank() }?.let { fromJson(Json.parseToJsonElement(it).jsonObject) }
    } catch (_: Exception) { null }
}

/**
 * (travel S5, SPEC 3.2, 3.8) Where the Memo is kept: `RideState.travelMemo` while a ride runs (saved with the ride,
 * `RideStore`), and always in the dock's prefs (`trip_dock`, key [KEY]: Android's `WaitStore` keeps none of its own), so
 * it outlives the ride. Only `TravelHost` writes it, from the core's `memo` effect; it reads it back once per process for
 * the `restore` event. Kept nowhere (a first launch on this version): the trip planned for later in the dock, as the
 * core would hold it after its Take (SPEC 3.8 "else WaitStore's prefs").
 * Read back prefs first ([pick]): every save writes the prefs, while `RideService` may save an older copy of the ride
 * state over the newer `travelMemo` (a write that began before the memo came), so the ride's copy is only the fallback.
 */
object TravelMemoStore {
    const val PREFS = "trip_dock"
    const val KEY = "travel.memo.v1"

    fun save(c: android.content.Context, m: Memo) {
        val text = TravelMemo.encode(m)
        try { c.getSharedPreferences(PREFS, android.content.Context.MODE_PRIVATE).edit().putString(KEY, text).apply() } catch (_: Exception) {}
        val r = RideStore.state.value
        if (r != null && r.travelMemo != text) RideStore.update(c) { it.copy(travelMemo = text) }
    }

    fun load(c: android.content.Context): Memo? {
        val text = try { c.getSharedPreferences(PREFS, android.content.Context.MODE_PRIVATE).getString(KEY, null) } catch (_: Exception) { null }
        pick(text, RideStore.state.value?.travelMemo)?.let { return it }
        val d = nl.haltewekker.ui.TripDockStore.saved(c) ?: return null
        // (travel S6a) a watched trip is kept on the phone too: its Memo says it is not planned
        return planned(d.trip, nl.haltewekker.core.Iso.now())?.let { if (d.planned) it else it.copy(planned = false) }
    }

    /** The memo to restore: the prefs' (written on every save), else the ride's copy; null: neither readable. */
    fun pick(prefs: String?, ride: String?): Memo? = TravelMemo.decode(prefs) ?: TravelMemo.decode(ride)

    /** The Memo of a trip planned for later as its Take leaves it in the core (one version, every leg by you); null: gone. */
    fun planned(t: nl.haltewekker.data.DoorTrip, now: Double): Memo? {
        if (!nl.haltewekker.travel.ByTrain.shows(t.first.departure, now, false)) return null
        val p = nl.haltewekker.travel.TripKeys.trip(t)
        val snap = nl.haltewekker.travelcore.Keys.norm(p)
        return Memo(tripKey = snap.key, snap = snap, planned = true, version = 1, plannedBy = List(t.rides.size) { "user" })
    }
}
