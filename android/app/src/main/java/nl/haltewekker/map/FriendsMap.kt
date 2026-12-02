package nl.haltewekker.map

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Shader
import android.graphics.Typeface
import android.view.Gravity
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLifecycleOwner
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.friends.FriendNames
import nl.haltewekker.friends.MapFrame
import org.maplibre.android.MapLibre
import org.maplibre.android.camera.CameraPosition
import org.maplibre.android.camera.CameraUpdateFactory
import org.maplibre.android.geometry.LatLng
import org.maplibre.android.geometry.LatLngBounds
import org.maplibre.android.maps.MapLibreMap
import org.maplibre.android.maps.MapView
import org.maplibre.android.maps.Style
import org.maplibre.android.style.expressions.Expression
import org.maplibre.android.style.layers.CircleLayer
import org.maplibre.android.style.layers.LineLayer
import org.maplibre.android.style.layers.Property
import org.maplibre.android.style.layers.PropertyFactory
import org.maplibre.android.style.layers.SymbolLayer
import org.maplibre.android.style.sources.GeoJsonSource
import org.maplibre.geojson.Feature
import org.maplibre.geojson.FeatureCollection
import org.maplibre.geojson.LineString
import org.maplibre.geojson.Point

// Friends (A5, iOS 0.31 `FriendsMapViews.swift`): the map behind Friends and a friend's page: friends' faces where
// they are, ringed in their vehicle's colour, their routes drawn, and where one friend got on and gets off. The camera
// is always the region `MapFrame.fit` works out (never the map's own default), set again whenever the points, the
// map's size or the sheet's share of it change.

/** A face on the map: a travelling friend (ringed in their vehicle's colour) or one on campus (the accent). ARGB colours. */
data class FriendMapPin(val id: String, val name: String, val point: GeoPoint, val ring: Int, val label: String, val stale: Boolean,
                        val route: List<GeoPoint>)

/** Where a friend got on ("from") or gets off ("to"). */
data class MapStop(val id: String, val name: String, val point: GeoPoint)

/** A face for the map: the picture (or the initials) in a white circle with a ring in the vehicle's colour. */
object FaceBitmap {
    fun make(name: String, jpeg: ByteArray?, ring: Int, px: Int, density: Float, dark: Boolean): Bitmap {
        val b = Bitmap.createBitmap(px, px, Bitmap.Config.ARGB_8888)
        val c = Canvas(b)
        val r = px / 2f
        val ringW = 3 * density
        val gap = 2.5f * density
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        // the ring, the white (or dark) surface, then the face
        paint.color = ring
        c.drawCircle(r, r, r, paint)
        paint.color = if (dark) 0xFF1C1F23.toInt() else android.graphics.Color.WHITE
        c.drawCircle(r, r, r - ringW, paint)
        val inner = r - ringW - gap
        val pic = jpeg?.let { try { BitmapFactory.decodeByteArray(it, 0, it.size) } catch (_: Exception) { null } }
        if (pic != null) {
            val shader = BitmapShader(pic, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
            val scale = (inner * 2) / minOf(pic.width, pic.height)
            shader.setLocalMatrix(Matrix().apply {
                postScale(scale, scale)
                postTranslate(r - pic.width * scale / 2, r - pic.height * scale / 2)
            })
            c.drawCircle(r, r, inner, Paint(Paint.ANTI_ALIAS_FLAG).apply { this.shader = shader })
        } else {
            paint.color = if (dark) 0xFF163A2C.toInt() else 0xFFE3F3EC.toInt()
            c.drawCircle(r, r, inner, paint)
            val t = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = if (dark) 0xFF8FE0BB.toInt() else 0xFF0A5C40.toInt()
                textSize = inner * 0.9f
                typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
                textAlign = Paint.Align.CENTER
            }
            c.drawText(FriendNames.initials(name), r, r - (t.descent() + t.ascent()) / 2, t)
        }
        return b
    }
}
