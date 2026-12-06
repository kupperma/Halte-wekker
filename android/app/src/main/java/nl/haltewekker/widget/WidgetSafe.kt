package nl.haltewekker.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.util.Log
import android.widget.RemoteViews
import kotlinx.coroutines.CancellationException
import nl.haltewekker.R
import nl.haltewekker.ui.MainActivity

/**
 * (0.21.6) Every widget's safety net: when building its content throws, the widget shows "Open Haltewekker" (tap: the
 * app) in place of the launcher's "Can't load widget", and one line goes to the log: which widget and the exception's
 * class and place, never its message (it could hold a stop, a place or a time).
 */
object WidgetSafe {
    const val TAG = "HWWidget"

    fun fallback(c: Context): RemoteViews = RemoteViews(c.packageName, R.layout.widget_fallback).apply {
        setOnClickPendingIntent(R.id.fallback_root, PendingIntent.getActivity(c, 5990,
            Intent(c, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
    }

    /** One log line with no personal data: the widget, the exception's class, and where it was thrown. */
    fun line(widget: String, e: Throwable): String {
        val at = e.stackTrace.firstOrNull()?.let { " at ${it.className.substringAfterLast('.')}.${it.methodName}:${it.lineNumber}" } ?: ""
        return "$widget failed: ${e.javaClass.simpleName}$at"
    }

    /** Runs [build]; if it throws, logs one line and puts the fallback on [ids] (all of them when null). */
    suspend fun guard(c: Context, widget: String, ids: () -> IntArray, build: suspend () -> Unit) {
        try {
            build()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            try { Log.w(TAG, line(widget, e)) } catch (_: Throwable) {}
            try {
                val m = AppWidgetManager.getInstance(c)
                val v = fallback(c)
                ids().forEach { m.updateAppWidget(it, v) }
            } catch (_: Throwable) {}
        }
    }
}
