package nl.haltewekker.ui.screens

import nl.haltewekker.ui.ds.Symbol

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.foundation.layout.Column
import kotlinx.coroutines.delay
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import nl.haltewekker.App
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.core.Iso
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.data.PlaceHit
import nl.haltewekker.data.Transit
import nl.haltewekker.data.TransitParse
import nl.haltewekker.data.VehicleKind
import nl.haltewekker.map.MapLine
import nl.haltewekker.map.MapPin
import nl.haltewekker.profile.SavedPlace
import nl.haltewekker.ui.BigButton
import nl.haltewekker.ui.Locator
import nl.haltewekker.ui.Note
import nl.haltewekker.ui.QuietButton
import nl.haltewekker.ui.TripRow
import nl.haltewekker.ui.theme.DS
import nl.haltewekker.ui.theme.Tokens

/**
 * (A8.1, iOS 0.40.0 `HomeSearch`) search as a half sheet over the home map: your places, recent ones, places and stops
 * found by name (the stops also as pins on the same map; tap one), then the ways there in the sheet with Go and the
 * route drawn on the map (it moves only when the route isn't in view, and goes back when the search closes).
 * "Another time or more options" opens the full Plan.
 */
class SearchState {
    var q by mutableStateOf("")
    var hits by mutableStateOf<List<PlaceHit>>(emptyList())
    var place by mutableStateOf<SavedPlace?>(null)
    var trips by mutableStateOf<List<DoorTrip>>(emptyList())
    var loading by mutableStateOf(false)
    var asked by mutableStateOf(false)
    var selected by mutableStateOf<String?>(null)
    var now by mutableDoubleStateOf(Iso.now())

    fun pick(p: SavedPlace) { place = p; trips = emptyList(); asked = false; selected = null }

    /** The stops found (pins), the chosen way's route and where you go. */
    fun pins(): List<MapPin> {
        val p = place
        if (p != null) return listOf(MapPin("dest", p.point, p.name.take(28), Tokens.light.accent.toArgb(), person = false))
        return hits.filter { it.kind == "stop" }.take(12).map { MapPin("hit:${it.id}", GeoPoint(it.lat, it.lon), it.name.take(28), 0xFF5B636B.toInt(), person = false) }
    }

    fun shown(): DoorTrip? = trips.firstOrNull { it.id == selected } ?: trips.firstOrNull()

    fun lines(): List<MapLine> {
        val t = shown() ?: return emptyList()
        val shapes = TransitParse.routes[t.id]
        if (shapes != null) return shapes.map { s ->
            MapLine(s.points, if (s.walk) 0xFF5B636B.toInt() else Tokens.light.kind(VehicleKind.of(s.mode, s.line, false)).toArgb(), s.walk)
        }
        // no shape kept: stop to stop
        return t.rides.mapNotNull { r -> val a = r.from; val b = r.to; if (a != null && b != null) MapLine(listOf(a, b), Tokens.light.kind(r.kind).toArgb()) else null }
    }

    fun frame(): List<GeoPoint> = lines().flatMap { it.points }.ifEmpty { pins().map { it.p } }
}

private val recentJson = Json { ignoreUnknownKeys = true }
private const val RECENT = "search.recent"

/** (0.19.5) the places you searched, newest first (search's Recent). */
internal fun searchRecents(app: App): List<SavedPlace> = try {
    app.store.prefs.getString(RECENT, null)?.let { recentJson.decodeFromString(ListSerializer(SavedPlace.serializer()), it) } ?: emptyList()
} catch (_: Exception) { emptyList() }

internal fun noteRecent(app: App, p: SavedPlace) {
    val list = (listOf(p) + searchRecents(app).filter { it.name != p.name }).take(6)
    app.store.prefs.edit().putString(RECENT, recentJson.encodeToString(ListSerializer(SavedPlace.serializer()), list)).apply()
}
