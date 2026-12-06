package nl.haltewekker

import android.app.Application
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.util.TypedValue
import android.util.Xml
import android.view.View
import android.widget.FrameLayout
import android.widget.RemoteViews
import nl.haltewekker.widget.StopBoardCore
import nl.haltewekker.widget.StopWidgetStore
import nl.haltewekker.widget.WidgetSafe
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.xmlpull.v1.XmlPullParser
import java.io.File

/**
 * (0.21.7) Field bug: the What to wear widget showed the launcher's "Can't load widget" (a plain `<View>` spacer in
 * widget_wear.xml: not a class RemoteViews may inflate). Every widget the manifest declares, and every widget_* layout,
 * is inflated here through RemoteViews.apply (the launcher's own path, with its class filter) and laid out at every
 * declared size, in light and dark, on API 26, 31, 34 and 35. Any RemoteViews error fails the test.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [26, 31, 34, 35], application = Application::class)
class WidgetLayoutsTest {
    private val ctx: Context get() = RuntimeEnvironment.getApplication()

    data class Provider(val name: String, val layout: Int, val sizes: List<Pair<Int, Int>>)

    /** The widgets the manifest declares (APPWIDGET_UPDATE receivers) and their appwidget-provider XML. */
    private fun providers(): List<Provider> {
        val pm = ctx.packageManager
        @Suppress("DEPRECATION")
        val rs = pm.queryBroadcastReceivers(Intent(AppWidgetManager.ACTION_APPWIDGET_UPDATE).setPackage(ctx.packageName),
            PackageManager.GET_META_DATA)
        return rs.map { r ->
            val name = r.activityInfo.name
            val xml = r.activityInfo.metaData?.getInt(AppWidgetManager.META_DATA_APPWIDGET_PROVIDER) ?: 0
            assertTrue("$name has no appwidget-provider XML", xml != 0)
            val p = ctx.resources.getXml(xml)
            while (p.next() != XmlPullParser.START_TAG) {}
            val ns = "http://schemas.android.com/apk/res/android"
            val layout = p.getAttributeResourceValue(ns, "initialLayout", 0)
            assertTrue("$name has no initialLayout", layout != 0)
            fun dp(attr: String): Int? = p.getAttributeValue(ns, attr)?.let { v ->
                // compiled as "110.0dip"
                v.removeSuffix("dip").removeSuffix("dp").toFloat().toInt()
            }
            fun cells(attr: String): Int? = p.getAttributeValue(ns, attr)?.toIntOrNull()
            val minW = dp("minWidth") ?: 40; val minH = dp("minHeight") ?: 40
            val rw = dp("minResizeWidth") ?: minW; val rh = dp("minResizeHeight") ?: minH
            val tw = cells("targetCellWidth"); val th = cells("targetCellHeight")
            p.close()
            // Launcher3's cell rule before API 31: 70 × n − 30 dp; then the largest a 4-column phone gives
            val cell = { n: Int -> 70 * n - 30 }
            val sizes = buildList {
                add(minW to minH); add(rw to rh)
                if (tw != null && th != null) add(cell(tw) to cell(th))
                add(cell(2) to cell(1)); add(cell(2) to cell(2)); add(cell(4) to cell(2)); add(cell(4) to cell(4))
            }.filter { it.first >= rw && it.second >= rh }.distinct()
            Provider(name, layout, sizes)
        }
    }

    /** RemoteViews.apply as the launcher does it, then a measure and layout at w × h dp. */
    private fun inflate(v: RemoteViews, wDp: Int, hDp: Int, what: String): View {
        val px = { d: Int -> TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, d.toFloat(), ctx.resources.displayMetrics).toInt() }
        val host = FrameLayout(ctx)
        val view = try { v.apply(ctx, host) } catch (e: Throwable) {
            fail("$what at ${wDp}x${hDp}dp: RemoteViews failed: $e"); throw e
        }
        host.addView(view)
        host.measure(View.MeasureSpec.makeMeasureSpec(px(wDp), View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(px(hDp), View.MeasureSpec.EXACTLY))
        host.layout(0, 0, px(wDp), px(hDp))
        return view
    }

    private fun bothModes(block: () -> Unit) {
        RuntimeEnvironment.setQualifiers("+notnight"); block()
        RuntimeEnvironment.setQualifiers("+night"); block()
    }

    @Test fun everyDeclaredWidgetInflatesAtEverySize() {
        val ps = providers()
        assertEquals("the widgets the manifest declares", setOf("nl.haltewekker.widget.StopWidget",
            "nl.haltewekker.widget.NextLeaveWidget", "nl.haltewekker.widget.WearWidget"), ps.map { it.name }.toSet())
        bothModes {
            for (p in ps) for ((w, h) in p.sizes) inflate(RemoteViews(ctx.packageName, p.layout), w, h, p.name)
        }
    }

    @Test fun everyWidgetLayoutInflates() {
        val layouts = R.layout::class.java.fields.filter { it.name.startsWith("widget_") }
        assertTrue(layouts.size >= 4)
        bothModes { for (f in layouts) inflate(RemoteViews(ctx.packageName, f.getInt(null)), 110, 110, f.name) }
    }

    @Test fun filledWearWidgetInflates() {
        val icons = R.drawable::class.java.fields.filter { it.name.startsWith("ic_wear_") }.map { it.getInt(null) }
        bothModes {
            icons.chunked(4).forEach { four ->
                val v = RemoteViews(ctx.packageName, R.layout.widget_wear)
                v.setTextViewText(R.id.wear_lead, "Leave 07:42"); v.setTextViewText(R.id.wear_temp, "4°")
                v.setTextViewText(R.id.wear_feels, "feels 1°"); v.setTextColor(R.id.wear_feels, ctx.getColor(R.color.widget_cold))
                v.setImageViewResource(R.id.wear_sky, four[0])
                listOf(R.id.wear_i0, R.id.wear_i1, R.id.wear_i2, R.id.wear_i3).forEachIndexed { i, id ->
                    v.setViewVisibility(id, View.VISIBLE); v.setImageViewResource(id, four.getOrElse(i) { four[0] })
                }
                v.setContentDescription(R.id.wear_root, "Leave 07:42. 4°")
                inflate(v, 110, 110, "wear filled"); inflate(v, 250, 250, "wear filled")
            }
        }
    }

    @Test fun stopBoardViewsInflate() {
        val now = 1_800_000_000.0
        val stop = StopBoardCore.Stop("stop:1", "Plein", "Dorp", 51.6, 5.4)
        val deps = (0 until 5).map { StopBoardCore.Departure("158", "Den Bosch", now + 300 + it * 600, now + 240 + it * 600, it % 2 == 0, it == 3, false) }
        val boards = listOf(StopWidgetStore.Board(stop, deps))
        bothModes {
            for (v in listOf(StopWidgetStore.views(ctx, 1, boards, now, false, false, null),
                StopWidgetStore.views(ctx, 1, boards + boards, now, true, false, "not refreshed"),
                StopWidgetStore.views(ctx, 1, emptyList(), now, true, true, null)))
                for ((w, h) in listOf(110 to 40, 180 to 110, 250 to 110)) inflate(v, w, h, "stop board")
        }
    }

    @Test fun fallbackSaysOpenHaltewekker() {
        bothModes {
            val view = inflate(WidgetSafe.fallback(ctx), 110, 40, "fallback")
            assertEquals("Open Haltewekker", (view.findViewById<android.widget.TextView>(R.id.fallback_text)).text.toString())
        }
    }

    @Test fun fallbackLogLineHasNoMessage() {
        val line = WidgetSafe.line("Wear", IllegalStateException("Plein 1969 at 51.6,5.4"))
        assertTrue(line.startsWith("Wear failed: IllegalStateException"))
        assertTrue(!line.contains("Plein") && !line.contains("51.6") && !line.contains('\n'))
    }

    /** Custom fonts are not allowed in RemoteViews before API 31, and only RemoteViews classes may appear. */
    @Test fun widgetLayoutsUseNoFontsAndOnlyRemoteViewsClasses() {
        val dir = listOf(File("src/main/res/layout"), File("app/src/main/res/layout")).first { it.isDirectory }
        val allowed = setOf("FrameLayout", "LinearLayout", "RelativeLayout", "GridLayout", "TextView", "ImageView",
            "ImageButton", "Button", "ProgressBar", "Chronometer", "AnalogClock", "ViewFlipper", "ListView", "GridView",
            "StackView", "AdapterViewFlipper", "ViewStub")
        val files = dir.listFiles { f -> f.name.startsWith("widget_") }!!.toList()
        assertTrue(files.size >= 4)
        for (f in files) {
            val text = f.readText()
            assertTrue("${f.name} uses a font", !text.contains("fontFamily") && !text.contains("@font/"))
            val p = Xml.newPullParser(); p.setInput(f.reader())
            while (p.next() != XmlPullParser.END_DOCUMENT) if (p.eventType == XmlPullParser.START_TAG)
                assertTrue("${f.name}: <${p.name}> is not allowed in RemoteViews", p.name in allowed)
        }
    }
}
