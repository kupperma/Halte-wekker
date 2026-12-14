package nl.haltewekker.widget

import android.content.Context
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import nl.haltewekker.travel.TripKeys
import nl.haltewekker.travelcore.Frame
import nl.haltewekker.travelcore.Project
import nl.haltewekker.ui.TripDockStore

/**
 * (travel S6b, SPEC 3.6, 4.12, INV-27) The Next leave widget's docked-trip entry: while a trip is docked, the core's
 * frame (`Project.widget`: its TripKey, its one leave clock `leaveAt`, its departure) goes into the widget's store with
 * the docked trip's name and line (the host's own words), and the widget draws that trip instead of planning one of its
 * own (`NextLeaveStore.docked`). Its home/school plan stays for when nothing is docked (R6). Written, and the widget
 * redrawn from what it keeps, only when the entry changes: no new ask, no new alarm. The iOS twin is the docked part of
 * `LeaveWidget.swift`.
 */
object DockWidget {
    const val KEY = "leave.dock"

    /** One docked trip as the widget draws it (epoch seconds). */
    @Serializable
    data class Entry(val key: String, val leaveAt: Double, val departure: Double, val scheduled: Double? = null, val live: Boolean = false,
                     val delay: Int? = null, val arrival: Double, val title: String, val what: String)

    private val json = Json { ignoreUnknownKeys = true }
    private var last: Entry? = null
    private var kept = false

    /** The entry of `f` for the docked trip `d` (the same TripKey); null: nothing docked with a leave clock. Plain values. */
    fun entry(f: Frame, d: TripDockStore.Docked?): Entry? {
        val w = Project.widget(f) ?: return null
        val t = d?.trip?.takeIf { TripKeys.of(it) == w.tripKey } ?: return null
        val r = t.first
        val dep = w.departure
        return Entry(w.tripKey, w.leaveAt.toDouble(), dep?.at?.toDouble() ?: r.departure, dep?.scheduled?.toDouble(), dep?.live == true,
            // (travel S8b, INV-34) the door end as the core says it (`frame.fed`), as the dock bar shows it
            dep?.delayMin, nl.haltewekker.travel.DockLooks.end(t, f.dock, f.fed), if (d.to.equals("home", ignoreCase = true)) "Home" else "To ${d.to}",
            if (r.isTrain) r.line else "Bus ${r.line}")
    }

    /** After each core step (`TravelHost.send`): the entry to the widget's store when it changed, and the widget redrawn. */
    fun keep(c: Context, f: Frame) {
        val e = entry(f, TripDockStore.docked.value)
        synchronized(this) {
            if (kept && e == last) return
            last = e
            kept = true
        }
        val p = c.getSharedPreferences("widgets", Context.MODE_PRIVATE).edit()
        if (e == null) p.remove(KEY) else p.putString(KEY, json.encodeToString(Entry.serializer(), e))
        p.apply()
        NextLeaveWidget.redraw(c)
    }

    /** The docked entry kept, while its departure hasn't gone; null: none (the widget plans as before). */
    fun read(c: Context, now: Double): Entry? {
        val s = c.getSharedPreferences("widgets", Context.MODE_PRIVATE).getString(KEY, null) ?: return null
        val e = try { json.decodeFromString(Entry.serializer(), s) } catch (_: Exception) { null } ?: return null
        return e.takeIf { now < it.departure }
    }
}
