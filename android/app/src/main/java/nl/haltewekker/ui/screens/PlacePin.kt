package nl.haltewekker.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLifecycleOwner
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.ui.BigButton
import nl.haltewekker.ui.ds.Symbol
import nl.haltewekker.ui.theme.DS
import nl.haltewekker.ui.theme.DSType
import org.maplibre.android.MapLibre
import org.maplibre.android.camera.CameraPosition
import org.maplibre.android.geometry.LatLng
import org.maplibre.android.maps.MapLibreMap
import org.maplibre.android.maps.MapView
import org.maplibre.android.maps.Style

/**
 * (0.21.4, iOS `PlacePinSheet` 0.54.4) "Can't find it? Pick it on the map": move the map until the pin is on the place.
 * The pin stays in the middle; "Use this spot" takes the map's centre. No location needed.
 */
@Composable
fun PlacePinDialog(title: String, what: String, start: GeoPoint?, onDismiss: () -> Unit, startZoom: Double? = null, onPick: (GeoPoint) -> Unit) {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var map by remember { mutableStateOf<MapLibreMap?>(null) }
    val dark = DS.t.isDark
    val view = remember {
        MapLibre.getInstance(context)
        MapView(context).apply {
            onCreate(null)
            setMaximumFps(nl.haltewekker.core.CalmMotion.MAP_FPS)     // (0.23.2, power P3 2.8) a glide at 30 fps
            getMapAsync { m ->
                m.uiSettings.isLogoEnabled = false
                m.uiSettings.isAttributionEnabled = true
                m.uiSettings.isRotateGesturesEnabled = false
                m.uiSettings.isTiltGesturesEnabled = false
                // (no spot known: the middle of the Netherlands, the whole country)
                val c = start ?: GeoPoint(52.1, 5.3)
                m.cameraPosition = CameraPosition.Builder().target(LatLng(c.lat, c.lon)).zoom(startZoom ?: if (start == null) 6.5 else 15.5).build()
                m.setStyle(Style.Builder().fromUri(nl.haltewekker.map.MapLook.url(dark)))
                map = m
            }
        }
    }
    DisposableEffect(lifecycle) {
        val obs = LifecycleEventObserver { _, e ->
            when (e) {
                Lifecycle.Event.ON_START -> view.onStart()
                Lifecycle.Event.ON_RESUME -> view.onResume()
                Lifecycle.Event.ON_PAUSE -> view.onPause()
                Lifecycle.Event.ON_STOP -> view.onStop()
                else -> {}
            }
        }
        lifecycle.addObserver(obs)
        if (lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) { view.onStart(); if (lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) view.onResume() }
        onDispose { lifecycle.removeObserver(obs); view.onPause(); view.onStop(); view.onDestroy() }
    }
    Dialog(onDismiss, DialogProperties(usePlatformDefaultWidth = false)) {
        Column(Modifier.fillMaxSize().background(DS.t.page).safeDrawingPadding()) {
            Row(Modifier.fillMaxWidth().heightIn(min = DS.hit).padding(horizontal = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                nl.haltewekker.ui.ds.DSTextButton(onClick = onDismiss) { Text("Cancel") }
                Text(title, style = DSType.headline, color = DS.t.text, modifier = Modifier.weight(1f).padding(end = 72.dp),
                    textAlign = androidx.compose.ui.text.style.TextAlign.Center)
            }
            Box(Modifier.fillMaxWidth().weight(1f)) {
                AndroidView({ view }, Modifier.fillMaxSize().semantics { contentDescription = "Map. Move it so the pin is on $what." })
                // the pin's point is the map's centre
                DS.Symbol("mappin", Modifier.align(Alignment.Center).offset(y = (-18).dp), size = 40.dp, tint = DS.t.accent, fill = true)
            }
            Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text("Move the map until the pin is on $what. Zoom in to put it on the entrance.", style = DSType.sub, color = DS.t.text)
                BigButton("Use this spot", Modifier.fillMaxWidth()) {
                    map?.cameraPosition?.target?.let { onPick(GeoPoint(it.latitude, it.longitude)) }
                    onDismiss()
                }
            }
        }
    }
}
