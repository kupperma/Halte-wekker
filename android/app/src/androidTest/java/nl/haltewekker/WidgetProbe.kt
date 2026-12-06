package nl.haltewekker

import android.appwidget.AppWidgetHost
import android.appwidget.AppWidgetHostView
import android.appwidget.AppWidgetManager
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.util.TypedValue
import android.view.View
import android.widget.RemoteViews
import android.widget.TextView
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.concurrent.CountDownLatch

/** Probe only: binds every Haltewekker widget to a real AppWidgetHost (the launcher's path), sends it an update, and
 *  draws what the launcher would show at each size into files/shots. Needs `appwidget grantbind` first. */
@RunWith(AndroidJUnit4::class)
class WidgetProbe {
    private val ins = InstrumentationRegistry.getInstrumentation()
    private val ctx = ins.targetContext
    private val mode = InstrumentationRegistry.getArguments().getString("mode") ?: "light"

    private fun main(block: () -> Unit) {
        val l = CountDownLatch(1); var err: Throwable? = null
        Handler(Looper.getMainLooper()).post { try { block() } catch (e: Throwable) { err = e } finally { l.countDown() } }
        l.await(); err?.let { throw it }
    }

    private fun describe(hv: AppWidgetHostView): String {
        val c = hv.getChildAt(0) ?: return "EMPTY"
        val id = if (c.id == View.NO_ID) "no-id" else ctx.resources.getResourceEntryName(c.id)
        val txt = (c as? TextView)?.text?.toString() ?: ""
        return "${c.javaClass.simpleName}/$id $txt"
    }

    private fun shot(hv: AppWidgetHostView, name: String, wDp: Int, hDp: Int) {
        val px = { d: Int -> TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, d.toFloat(), ctx.resources.displayMetrics).toInt() }
        hv.measure(View.MeasureSpec.makeMeasureSpec(px(wDp), View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(px(hDp), View.MeasureSpec.EXACTLY))
        hv.layout(0, 0, px(wDp), px(hDp))
        val b = Bitmap.createBitmap(px(wDp), px(hDp), Bitmap.Config.ARGB_8888)
        b.eraseColor(if (mode == "dark") Color.rgb(40, 40, 60) else Color.rgb(120, 160, 200))
        hv.draw(Canvas(b))
        val dir = File(ctx.filesDir, "shots").apply { mkdirs() }
        File(dir, "api${Build.VERSION.SDK_INT}-$mode-$name-${wDp}x${hDp}.png").outputStream().use { b.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    @Test fun everyWidget() {
        val m = AppWidgetManager.getInstance(ctx)
        val host = AppWidgetHost(ctx, 4242)
        main { host.startListening() }
        val providers = m.getInstalledProvidersForPackage(ctx.packageName, null)
        Log.i("WidgetProbe", "providers: ${providers.map { it.provider.className }}")
        assertTrue(providers.size == 3)
        val bad = mutableListOf<String>()
        for (info in providers) {
            val id = host.allocateAppWidgetId()
            val ok = m.bindAppWidgetIdIfAllowed(id, info.provider)
            assertTrue("bind ${info.provider.className}", ok)
            lateinit var hv: AppWidgetHostView
            main { hv = host.createView(ctx, id, info) }
            val name = info.provider.className.substringAfterLast('.')
            main { Log.i("WidgetProbe", "$name initial: ${describe(hv)}"); if (hv.getChildAt(0)?.id == View.NO_ID) bad += "$name initial" }
            main { shot(hv, "$name-initial", 180, 180) }
            // the provider's own update (real code: no Home/School, no stop picked)
            ctx.sendBroadcast(Intent(AppWidgetManager.ACTION_APPWIDGET_UPDATE).setComponent(info.provider)
                .putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, intArrayOf(id)))
            Thread.sleep(6000)
            ins.waitForIdleSync()
            main {
                Log.i("WidgetProbe", "$name updated: ${describe(hv)}")
                if (hv.getChildAt(0)?.id == View.NO_ID) bad += "$name updated"
                for ((w, h) in listOf(110 to 40, 110 to 110, 180 to 110, 250 to 110, 250 to 250)) shot(hv, name, w, h)
            }
            host.deleteAppWidgetId(id)
        }
        // the old wear layout's mistake, to show the "Can't load widget" path on this API level
        val info = providers.first()
        val id = host.allocateAppWidgetId(); m.bindAppWidgetIdIfAllowed(id, info.provider)
        main {
            val hv = host.createView(ctx, id, info)
            hv.updateAppWidget(RemoteViews(ctx.packageName, ctx.resources.getIdentifier("probe_bad", "layout", ctx.packageName)))
            Log.i("WidgetProbe", "plain View: ${describe(hv)}")
            shot(hv, "PlainView-before-fix", 180, 180)
        }
        host.deleteAppWidgetId(id)
        main { host.stopListening() }
        assertTrue("not loaded: $bad", bad.isEmpty())
    }
}
