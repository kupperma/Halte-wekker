package nl.haltewekker.travel

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import nl.haltewekker.App
import nl.haltewekker.R
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.data.Ride
import nl.haltewekker.logs.FieldLog
import nl.haltewekker.ride.Notifications
import nl.haltewekker.ui.Fmt
import java.time.Instant
import java.time.ZoneId

/**
 * (0.10.14, iOS 0.42.18 `BusyStore`) your "Was it full?" answers after a bus ride, on this phone only, and what they
 * say about a ride you'd take ("Often full", "Less busy: 07:41"). The rules are `BusyBus`'s.
 */
object BusyStore {
    const val KEY = "busy.reports"
    const val ACTION = "nl.haltewekker.travel.BUSY"
    const val TAG = "busy-ask"
    private const val ID = Notifications.NEWS_ID + 6
    private val json = Json { ignoreUnknownKeys = true }
    private val ser = ListSerializer(BusyBus.Report.serializer())
    @Volatile private var cache: List<BusyBus.Report>? = null

    private fun prefs(c: Context) = (c.applicationContext as App).store

    fun reports(c: Context): List<BusyBus.Report> = cache ?: (prefs(c).getString(KEY)?.let {
        try { json.decodeFromString(ser, it) } catch (_: Exception) { null }
    } ?: emptyList()).also { cache = it }

    fun add(c: Context, r: BusyBus.Report) {
        val now = System.currentTimeMillis() / 1000.0
        val list = BusyBus.add(reports(c), r, now)
        cache = list
        prefs(c).putString(KEY, json.encodeToString(ser, list))
        FieldLog.init(c)
        FieldLog.ride("busy · ${r.line}: ${BusyBus.level(r).word.lowercase()}")
    }

    private fun weekday(t: Double): Int = Instant.ofEpochMilli((t * 1000).toLong()).atZone(ZoneId.systemDefault()).dayOfWeek.value
    private fun minute(t: Double): Int = Instant.ofEpochMilli((t * 1000).toLong()).atZone(ZoneId.systemDefault()).let { it.hour * 60 + it.minute }

    /** How full a ride usually is: a bus by your answers, a train by its crowd forecast (`crowd`: 0 not known; iOS
     *  `BusyStore.level`). The stops around you pass none (as iOS): trains there are not known. */
    fun level(c: Context, r: Ride, crowd: (Ride) -> Int = { 0 }): BusyBus.Level? {
        if (r.isTrain) return BusyBus.fromCrowd(crowd(r))
        val list = reports(c)
        if (list.isEmpty()) return null
        return BusyBus.predict(list, r.line, BusyBus.stopKey(r.fromStop), weekday(r.scheduledDeparture), minute(r.scheduledDeparture),
            System.currentTimeMillis() / 1000.0)
    }

    /** A way's level: its fullest ride that's known. */
    fun level(c: Context, t: DoorTrip, crowd: (Ride) -> Int = { 0 }): BusyBus.Level? = t.rides.mapNotNull { level(c, it, crowd) }.maxByOrNull { it.ordinal }

    /** Often full, and the less busy one in time ("07:41"). */
    fun note(c: Context, t: DoorTrip, among: List<DoorTrip>, beThere: Double?, crowd: (Ride) -> Int = { 0 }): Pair<Boolean, String?> {
        if (level(c, t, crowd) != BusyBus.Level.FULL) return false to null
        val full = BusyBus.Choice(t.id, t.first.departure, t.end, BusyBus.Level.FULL)
        val others = among.map { BusyBus.Choice(it.id, it.first.departure, it.end, level(c, it, crowd)) }
        val less = BusyBus.lessBusy(full, others, BusyBus.deadline(beThere, t.end), System.currentTimeMillis() / 1000.0)
        return true to less?.let { Fmt.time(it.departure) }
    }

    /** After a bus ride: the quiet question (no sound, no buzz), with Full, Busy, Fine on it. */
    fun ask(c: Context, line: String, stop: String, scheduled: Double) {
        val (title, body) = BusyBus.ask(line)
        val b = NotificationCompat.Builder(c, Notifications.NEWS)
            .setSmallIcon(R.drawable.ic_stat_ride)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setTimeoutAfter(3 * 3600_000L)
            .setAutoCancel(true)
            // (0.10.26, iOS 0.43.5) a tap on its body: the question in the app, over whatever is open (the ride too)
            .setContentIntent(android.app.PendingIntent.getActivity(c, 79,
                Intent(c, nl.haltewekker.ui.MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                    .putExtra(EXTRA_ASK, true).putExtra("line", line).putExtra("stop", BusyBus.stopKey(stop))
                    .putExtra("weekday", weekday(scheduled)).putExtra("minute", minute(scheduled)),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
        for (lv in BusyBus.Level.values().reversed()) {
            val i = Intent(c, BusyReceiver::class.java).setAction(ACTION)
                .putExtra("level", lv.ordinal).putExtra("line", line).putExtra("stop", BusyBus.stopKey(stop))
                .putExtra("weekday", weekday(scheduled)).putExtra("minute", minute(scheduled))
            b.addAction(0, lv.word, PendingIntent.getBroadcast(c, 70 + lv.ordinal, i, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
        }
        Notifications.post(c, ID, b.build(), TAG)
    }

    fun answered(c: Context) = Notifications.cancelTag(c, TAG, ID)

    const val EXTRA_ASK = "busyAsk"
    /** (0.10.26) The question on screen: line, stop key, weekday, minute (from its notification's body). */
    data class Prompt(val line: String, val stop: String, val weekday: Int, val minute: Int)
    val prompt = kotlinx.coroutines.flow.MutableStateFlow<Prompt?>(null)

    fun show(p: Prompt) { prompt.value = p; FieldLog.ride("busy ask · shown") }

    /** An answer from the question on screen (null: not now). */
    fun answer(c: Context, level: BusyBus.Level?) {
        val p = prompt.value ?: return
        prompt.value = null
        if (level == null) { FieldLog.ride("busy ask · not now"); return }
        add(c, BusyBus.Report(p.line, p.stop, p.weekday, p.minute, level.ordinal, System.currentTimeMillis() / 1000.0))
        FieldLog.ride("busy ask · answered ${level.word.lowercase()} (in the app)")
        answered(c)
    }
}

/** A tap on Full, Busy or Fine: kept, and the question goes. */
class BusyReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != BusyStore.ACTION) return
        val line = intent.getStringExtra("line") ?: return
        val stop = intent.getStringExtra("stop") ?: return
        val r = BusyBus.Report(line, stop, intent.getIntExtra("weekday", 1), intent.getIntExtra("minute", 0),
            intent.getIntExtra("level", 0), System.currentTimeMillis() / 1000.0)
        BusyStore.add(context, r)
        FieldLog.ride("busy ask · answered ${BusyBus.level(r).word.lowercase()} (from the notification)")
        BusyStore.answered(context)
    }
}
