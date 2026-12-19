package nl.haltewekker.ride

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import nl.haltewekker.R
import nl.haltewekker.travelcore.Project
import nl.haltewekker.travelcore.RideFrame
import nl.haltewekker.ui.MainActivity
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * The ride's notifications. The ongoing one is the Live Activity's equivalent (the line, what's left, the arrival);
 * the alarm one has a full-screen intent, so the alarm screen comes up over the lock screen.
 */
object Notifications {
    const val RIDE = "ride"
    const val ALARM = "alarm"
    const val ARRIVAL = "arrival"
    const val ARRIVE_SOON = "arrive-soon"
    const val SCHOOL = "school"
    const val WAKE = "wake"
    const val NEWS = "news"
    /** (0.10.1) A train's platform changed, or it's cancelled. */
    const val TRAINS = "trains"
    /** (0.10.1) A message from someone with your live link. */
    const val LIVE_MSG = "live_messages"
    /** (0.19.1) A train of your trip ends early (`TrainNoticeStore`): normal priority. */
    const val NOTICES = "train_notices"
    const val RIDE_ID = 1
    const val ALARM_ID = 2
    const val ARRIVAL_ID = 3
    const val WAKE_ID = 4
    const val NEWS_ID = 5

    fun channels(context: Context) {
        val nm = context.getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel(RIDE, "Ride in progress", NotificationManager.IMPORTANCE_LOW).apply {
            description = "What's left of your ride, and when you get there."
            setShowBadge(false)
        })
        nm.createNotificationChannel(NotificationChannel(ALARM, "Wake-up alarm", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "Rings before your stop."
            setSound(null, null)            // the app plays the alarm itself (headphones or out loud)
            enableVibration(false)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        })
        // (0.21.23, iOS 0.54.21 `ArrivalAlert`) the wake-up while you're on your phone: its normal sound and vibration
        nm.createNotificationChannel(NotificationChannel(ARRIVE_SOON, "Wake-up while on your phone", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "Your stop is close and your phone is on: a notification instead of the alarm."
            enableVibration(true)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        })
        nm.createNotificationChannel(NotificationChannel(ARRIVAL, "At your stop", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "You're at your stop: get off here."
            setSound(null, null)
        })
        nm.createNotificationChannel(NotificationChannel(WAKE, "School alarm", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "Wakes you before you have to leave for your first class."
            setSound(null, null)            // the app plays the alarm itself
            enableVibration(false)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            setBypassDnd(true)
        })
        nm.createNotificationChannel(NotificationChannel(SCHOOL, "School alarm news", NotificationManager.IMPORTANCE_DEFAULT).apply {
            description = "When the school alarm is set or moves with the buses."
        })
        nm.createNotificationChannel(NotificationChannel(NEWS, "Trips by themselves", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "A trip started by itself when you left a home stop or school; looking for your bus or train."
        })
        nm.createNotificationChannel(NotificationChannel(TRAINS, "Platform changes", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "Your train's platform changed, or it's cancelled (every train of the trip that runs)."
        })
        nm.createNotificationChannel(NotificationChannel(NOTICES, "Train notices", NotificationManager.IMPORTANCE_DEFAULT).apply {
            description = "NS says a train of your trip ends before your stop (once per train per day)."
        })
        nm.createNotificationChannel(NotificationChannel(LIVE_MSG, "Live link messages", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "A message from someone you sent your live link to."
        })
    }

    private val hm = SimpleDateFormat("HH:mm", Locale.ROOT)
    fun time(t: Double): String = hm.format(Date((t * 1000).toLong()))

    fun openApp(context: Context, screen: String? = null): PendingIntent = PendingIntent.getActivity(context, if (screen == null) 0 else 30 + screen.length,
        Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            .apply { screen?.let { putExtra(MainActivity.EXTRA_SCREEN, it) } },
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    fun action(context: Context, action: String, code: Int): PendingIntent = PendingIntent.getService(context, code,
        Intent(context, RideService::class.java).setAction(action), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    /**
     * "Intercity to Zwolle · get off at Tilburg", "Next: Breda · 4.2 km to go · there HH:MM". (travel S1b, SPEC 3.6)
     * The leg's part comes from the core's frame `f` (`Project.notification`): its title, "Next:", the delay, "last known", the distance,
     * "there", the progress and the time the chronometer counts to, one arrival with the dock; nothing counts to a stop
     * the vehicle doesn't call at. This keeps its own parts around them (door side, no GPS, rings before, leg n of m,
     * offline) and the titles while it rings, after and at the end. Without a frame (a ride just restored, or ended) the
     * leg's part is left out.
     */
    fun ride(context: Context, s: RideState?, f: RideFrame?, now: Double = nl.haltewekker.core.Iso.now(), nextLeg: Boolean = false): Notification {
        val b = NotificationCompat.Builder(context, RIDE)
            .setSmallIcon(R.drawable.ic_stat_ride)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(NotificationCompat.CATEGORY_NAVIGATION)
            .setContentIntent(openApp(context))
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
        val leg = s?.leg
        if (s == null || leg == null) return b.setContentTitle("Haltewekker").setContentText("Starting your ride…").build()
        // (S1b review) "Next:" only while asleep, as before; an error in the projection leaves the leg's part out
        val n = f?.let { TravelHost.guard("notification") { Project.notification(it, now, next = s.phase == Phase.SLEEPING) } }
        val title = when (s.phase) {
            Phase.ALARM -> "Wake up: ${leg.toStop}"
            Phase.AWAKE -> "Get ready: ${leg.toStop}"
            Phase.FINISHED -> "You're there"
            // (0.10.7, iOS 0.42.9) where it really goes, and where you get off ("Intercity to Zwolle · get off at Tilburg");
            // (0.21.30) "… · doesn’t stop at Eindhoven" when it doesn't
            else -> n?.title ?: RideBar.title(null, leg.toStop)
        }
        val parts = ArrayList<String>()
        // (A8, iOS 0.39) the next stop (not yours), how late at your stop, the distance and the time there: the frame's
        n?.let { parts.addAll(it.parts) }
        s.doorSide?.let { parts.add(it) }                 // (0.10.6) "Exit on the left · platform 4"
        if (s.reckoning) parts.add("no GPS here: following its route")
        if (s.phase == Phase.SLEEPING) {
            val w = (context.applicationContext as nl.haltewekker.App).store.settings.value.wake
            parts.add("rings ${WakeRule.says(w, leg.isTrain, s.wakeMetres).removeSuffix(" before your stop").replace(" before your stop", "")} before")
        }
        if (s.trip.rides.size > 1) parts.add("leg ${s.index + 1} of ${s.trip.rides.size}")
        if (s.offline) parts.add("no network: going by the saved stops and times")
        val text = parts.joinToString(" · ")
        // (A8) the change line (the miss first) under it
        // (travel S3a, SPEC 3.6, 4.8) by the frame's change (`TravelScreens.changeWords`, `Project.notificationS3a`'s rule):
        // the guide's line while the next ride is pending, the core's words once it is missed, none while the change isn't
        // shown (the ride doesn't call there)
        val words = TravelScreens.changeWords(TravelHost.frame.value, s.changeMiss, s.changeLine)
        val change = listOfNotNull(s.platformNote, words.miss, words.line).firstOrNull()
        // (0.10.25, iOS 0.43.4) no headphones with the wake-up armed: it says it'll only buzz, first
        val st = (context.applicationContext as nl.haltewekker.App).store.settings.value
        val buzz = s.buzzOnly(st.headphonesOnly, st.outLoudLater)
        if (buzz) {
            b.setContentTitle(title).setContentText(RingRule.BUZZ_ONLY_TEXT)
            b.setStyle(NotificationCompat.BigTextStyle().bigText(listOfNotNull(RingRule.BUZZ_ONLY_TEXT, text, change).joinToString("\n")))
            b.addAction(0, RingRule.LOUD_THIS_RIDE_TITLE, action(context, RideService.ACTION_LOUD_RIDE, 21))
        } else {
            b.setContentTitle(title).setContentText(text)
            if (change != null) b.setStyle(NotificationCompat.BigTextStyle().bigText("$text\n$change"))
        }
        if (s.changeSwitch != null) b.addAction(0, "Switch", action(context, RideService.ACTION_SWITCH_CHANGE, 17))
        // (S1b review) no bar while the frame has no progress (no road, no start distance, no arrival), never a stuck 0
        if (n != null && f?.progress != null) b.setProgress(100, (n.progress * 100).toInt().coerceIn(0, 100), false)
        else if (s.phase == Phase.FINISHED) b.setProgress(100, 100, false)
        n?.chronometer?.let { b.setWhen(it * 1000).setShowWhen(true).setUsesChronometer(true).setChronometerCountDown(true) }
        // (A7) while it rings: Stop alarm, without unlocking (a broadcast, as the alarm's own notification)
        if (s.phase == Phase.ALARM) b.addAction(0, WristNotice.STOP_TITLE, StopReceiver.intent(context, WristNotice.ALARM_ID, 10))
        // (Improve wave 1, A3 review) while the next-leg question is open (awake at an underground German change, asked
        // already): its "Start next leg" here too, so swiping that notification away never loses the only way on
        if (nextLeg && s.phase == Phase.AWAKE) b.addAction(0, NextLegNudge.ACTION, nextLegIntent(context, s.index, s.startedAt))
        b.setGroup(group(s))
        b.addAction(0, "End trip", action(context, RideService.ACTION_END, 11))
        return b.build()
    }

    /** Auto-start's look, after you left a home stop or School: GPS on for a few minutes. */
    fun looking(context: Context): Notification = NotificationCompat.Builder(context, RIDE)
        .setSmallIcon(R.drawable.ic_stat_ride)
        .setOngoing(true)
        .setContentTitle("Looking for your bus or train")
        .setContentText("You left a stop: if you're on a bus or train, the trip starts by itself.")
        .setContentIntent(openApp(context))
        .addAction(0, "Stop looking", action(context, RideService.ACTION_END, 13))
        .build()

    /** (0.10.3, iOS 0.42.4) Fastest trip watches: the look at what you get on runs whatever is on screen, and locked. */
    fun watching(context: Context, dest: String?): Notification = NotificationCompat.Builder(context, RIDE)
        .setSmallIcon(R.drawable.ic_stat_ride)
        .setOngoing(true)
        .setContentTitle(if (dest.isNullOrBlank()) "Watching your way" else "Watching your way to $dest")
        .setContentText("Get on wherever you get on: the trip starts by itself once you're on board.")
        .setContentIntent(openApp(context))
        .addAction(0, "Stop watching", action(context, RideService.ACTION_UNWATCH, 18))
        .build()

    /** The trip's group (iOS `WristNotice.thread`): one per trip in the shade and on a watch. */
    fun group(s: RideState?) = WristNotice.thread(s?.startedAt)

    /**
     * The ringing alarm (iOS 0.37.1 `WristNotice`): short, the stop first ("Get off at Breda · 2 min"), high priority,
     * over the lock screen by its full-screen intent, its title public even with previews hidden, and a Stop alarm action
     * that goes to a broadcast receiver (no unlocking, the app doesn't open; a Wear OS watch shows it too). `again`: the
     * one repeat 30 s later while it still rings ("Still ringing: …"). `backup`: rung by the backup alarm by time.
     */
    fun alarm(context: Context, s: RideState, again: Boolean = false, backup: Boolean = false): Notification {
        val leg = s.leg
        val full = PendingIntent.getActivity(context, 1, Intent(context, AlarmActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_USER_ACTION),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val soon = s.ringMinutes?.let { "$it min" } ?: WakeRules.distanceText(s.distance ?: s.wakeMetres)
        val lines = if (backup && !again) WristNotice.backup(leg?.toStop) else WristNotice.ring(true, leg?.toStop, soon, again = again)
        val id = if (again) WristNotice.AGAIN_ID else WristNotice.ALARM_ID
        val pub = NotificationCompat.Builder(context, ALARM).setSmallIcon(R.drawable.ic_stat_ride).setContentTitle(lines.title).build()
        val b = NotificationCompat.Builder(context, ALARM)
            .setSmallIcon(R.drawable.ic_stat_ride)
            .setContentTitle(lines.title)
            .setContentText(DoorSide.withLine(lines.body, s.doorSide))
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setPublicVersion(pub)
            .setGroup(group(s))
            .setContentIntent(full)
            .setDeleteIntent(StopReceiver.intent(context, id, if (again) 15 else 14, AlarmStop.Action.DISMISS))
            .addAction(0, WristNotice.STOP_TITLE, StopReceiver.intent(context, id, if (again) 13 else 12))
        if (!again) b.setFullScreenIntent(full, true).setOngoing(true)
        return b.build()
    }

    /**
     * (0.21.23, iOS 0.54.21 `ArrivalAlert`) The wake-up while the phone is on and unlocked with the app behind: "Get off
     * at … · next stop", its normal sound and vibration, no alarm. Opening it opens the ride (the card's Got it); Got it,
     * or swiping it away, acknowledges it. Not acknowledged within a minute, the alarm rings as usual.
     */
    fun gentle(context: Context, s: RideState): Notification {
        val stop = s.leg?.toStop ?: "your stop"
        return NotificationCompat.Builder(context, ARRIVE_SOON)
            .setSmallIcon(R.drawable.ic_stat_ride)
            .setContentTitle(ArrivalAlert.cardTitle(stop))
            .setContentText(DoorSide.withLine("Get ready to get off.", s.doorSide))
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setGroup(group(s))
            .setContentIntent(openApp(context))
            .setDeleteIntent(StopReceiver.intent(context, WristNotice.ALARM_ID, 19, AlarmStop.Action.DISMISS))
            .addAction(0, ArrivalAlert.GOT_IT, StopReceiver.intent(context, WristNotice.ALARM_ID, 18))
            .build()
    }

    /** The school alarm's news: set, moved (old after 12 hours). */
    fun school(context: Context, tag: String, title: String, text: String) {
        val n = NotificationCompat.Builder(context, SCHOOL)
            .setSmallIcon(R.drawable.ic_stat_ride)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setContentIntent(openApp(context, MainActivity.SCREEN_DAY))
            .setAutoCancel(true)
        post(context, NEWS_ID, n, tag)
    }

    /**
     * A trip that started by itself, the look for your bus, "Continue your trip": high, short-lived. `silent`: shown
     * without a sound or buzz (good news such as "on time again").
     */
    fun news(context: Context, tag: String, title: String, text: String, screen: String? = null, silent: Boolean = false) {
        val n = NotificationCompat.Builder(context, NEWS)
            .setSmallIcon(R.drawable.ic_stat_ride)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setSilent(silent)
            .setContentIntent(openApp(context, screen))
            .setAutoCancel(true)
        post(context, NEWS_ID + 1, n, tag)
    }

    /** (0.10.1) A platform change or a cancelled train, at once: quiet (no sound) while the ride sleeps. */
    fun platform(context: Context, tag: String, title: String, text: String, quiet: Boolean) {
        val n = NotificationCompat.Builder(context, TRAINS)
            .setSmallIcon(R.drawable.ic_stat_ride)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_STATUS)
            .setSilent(quiet)
            .setContentIntent(openApp(context))
            .setAutoCancel(true)
        post(context, NEWS_ID + 3, n, tag)
    }

    /** (0.19.1) A train of your trip ends before your stop: once, at normal priority (`TrainNoticeStore`). */
    fun trainNotice(context: Context, tag: String, title: String, text: String) {
        val n = NotificationCompat.Builder(context, NOTICES)
            .setSmallIcon(R.drawable.ic_stat_ride)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setCategory(NotificationCompat.CATEGORY_STATUS)
            .setContentIntent(openApp(context))
            .setAutoCancel(true)
        post(context, NEWS_ID + 6, n, tag)
    }

    /** (0.10.1) "💬 Kim: On my way" from someone with your live link (`livemsg-<seq>`); tapping opens Friends. */
    fun liveMessage(context: Context, seq: Int, title: String, text: String) {
        val n = NotificationCompat.Builder(context, LIVE_MSG)
            .setSmallIcon(R.drawable.ic_stat_ride)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setContentIntent(openApp(context, "friends"))
            .setAutoCancel(true)
        post(context, NEWS_ID + 4, n, "livemsg-$seq")
    }

    /** (A6) a note whose tap opens a web page (NS's claim page). */
    fun link(context: Context, tag: String, title: String, text: String, url: String) {
        val open = PendingIntent.getActivity(context, 40, Intent(Intent.ACTION_VIEW, android.net.Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val n = NotificationCompat.Builder(context, NEWS)
            .setSmallIcon(R.drawable.ic_stat_ride)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setContentIntent(open)
            .setAutoCancel(true)
        post(context, NEWS_ID + 2, n, tag)
    }

    /** "You’re at Breda" (iOS `WristNotice.arrived`), with Stop alarm for the chime and the announcement. */
    fun arrived(context: Context, place: String, then: String?, finished: Boolean = then == null, s: RideState? = null) {
        val l = WristNotice.arrived(place, then, finished)
        val n = NotificationCompat.Builder(context, ARRIVAL)
            .setSmallIcon(R.drawable.ic_stat_ride)
            .setContentTitle(l.title)
            .setContentText(l.body)
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setGroup(group(s))
            .setContentIntent(openApp(context))
            .addAction(0, WristNotice.STOP_TITLE, StopReceiver.intent(context, "arrived-$place", 16))
            .setAutoCancel(true)
        post(context, ARRIVAL_ID, n, "arrived-$place")
    }

    /** (A7) Two buttons on one question ("305 or 306?"): each answers to the ride's service. */
    fun ask(context: Context, title: String, body: String, answers: List<String>, ids: List<String>) {
        val b = NotificationCompat.Builder(context, NEWS)
            .setSmallIcon(R.drawable.ic_stat_ride)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setContentIntent(openApp(context))
            .setAutoCancel(true)
        for ((k, id) in ids.withIndex()) {
            val pi = PendingIntent.getService(context, 50 + k, Intent(context, RideService::class.java).setAction(RideService.ACTION_ANSWER)
                .putExtra(RideService.EXTRA_TRIP, id), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            b.addAction(0, answers.getOrElse(k) { "This one" }, pi)
        }
        post(context, NEWS_ID + 3, b.build(), ASK_TAG)
    }

    const val ASK_TAG = "which"

    /** (travel S2a) The start gate's loud "Which one?" (SPEC 4.6 rule 5.3) in the slot `news` gave it. */
    const val GATE_TAG = "gate-ask"

    /**
     * (travel S2a) The start gate's loud "Which one?" (SPEC 4.6 rule 5.3): a heads-up with one button per row (at most
     * three) that picks it (`RideService.ACTION_GATE_PICK`). Posted again (at most once a minute, by the gate) it alerts
     * only when it was not still shown; never the alarm.
     */
    fun gateAsk(context: Context, title: String, body: String, answers: List<String>, ids: List<String>) {
        val b = NotificationCompat.Builder(context, NEWS)
            .setSmallIcon(R.drawable.ic_stat_ride)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setOnlyAlertOnce(true)
            .setContentIntent(openApp(context))
            .setAutoCancel(true)
        for ((k, id) in ids.take(StartLook.MAX_BUTTONS).withIndex()) {
            val pi = PendingIntent.getService(context, 60 + k, Intent(context, RideService::class.java).setAction(RideService.ACTION_GATE_PICK)
                .putExtra(RideService.EXTRA_TRIP, id), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            b.addAction(0, answers.getOrElse(k) { "This one" }, pi)
        }
        post(context, NEWS_ID + 1, b.build(), GATE_TAG)
    }

    /** The gate's "Which one?" answered or gone (a start, a pick, the watching or the look over). */
    fun cancelGateAsk(context: Context) = cancelTag(context, GATE_TAG, NEWS_ID + 1)

    /** (A8, iOS 0.39 `GetReady`) a quiet note (no sound, no buzz), gone by its kind's time. */
    fun quiet(context: Context, tag: String, title: String, text: String, s: RideState?) {
        val b = NotificationCompat.Builder(context, NEWS)
            .setSmallIcon(R.drawable.ic_stat_ride)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setSilent(true)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setGroup(group(s))
            .setContentIntent(openApp(context))
            .setAutoCancel(true)
        post(context, NEWS_ID + 5, b, tag)
    }

    /** (A7) A time-sensitive note of the ride ("You’re on the 154…", "That’s the 154 — not yours"), timed out by its kind. */
    fun rideNote(context: Context, tag: String, title: String, text: String, silent: Boolean = false) {
        val b = NotificationCompat.Builder(context, NEWS)
            .setSilent(silent)
            .setSmallIcon(R.drawable.ic_stat_ride)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setContentIntent(openApp(context))
            .setAutoCancel(true)
        post(context, NEWS_ID + 4, b, tag)
    }

    /** (Improve wave 1, A3) The next-leg notification at an underground German change: its own tag, one at a time. */
    const val NEXT_LEG_TAG = "next-leg-nudge"
    const val NEXT_LEG_ID = NEWS_ID + 7

    /** (Improve wave 1, A3) "Start next leg" to the ride's service, with the leg and the trip's start it is for. */
    fun nextLegIntent(context: Context, leg: Int, startedAt: Double): PendingIntent = PendingIntent.getService(context, 88,
        Intent(context, RideService::class.java).setAction(RideService.ACTION_NEXT_LEG)
            .putExtra(RideService.EXTRA_LEG, leg).putExtra(RideService.EXTRA_STARTED_AT, startedAt),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    /**
     * (Improve wave 1, A3, `NextLegNudge.words`) "On your next ride?" with one action, "Start next leg", to the ride's
     * service (`RideService.ACTION_NEXT_LEG`, with the leg and the trip's start it was posted for). The ride's news
     * channel: the normal notification sound, never the alarm's. (review) It stays until the leg ends, the trip ends or
     * its action is tapped: opening the app from it keeps it, and it has no time-out. The ride's own notification carries
     * the same action meanwhile (`ride(..., nextLeg = true)`), so a swipe never loses it. Said once (`setOnlyAlertOnce`).
     */
    fun nextLeg(context: Context, title: String, body: String, action: String, leg: Int, startedAt: Double) {
        val b = NotificationCompat.Builder(context, NEWS)
            .setSmallIcon(R.drawable.ic_stat_ride)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOnlyAlertOnce(true)
            .setContentIntent(openApp(context))
            .setAutoCancel(false)
            .addAction(0, action, nextLegIntent(context, leg, startedAt))
        post(context, NEXT_LEG_ID, b.build(), NEXT_LEG_TAG)
    }

    fun cancelNextLeg(context: Context) = cancelTag(context, NEXT_LEG_TAG, NEXT_LEG_ID)

    fun cancelTag(context: Context, tag: String, id: Int) = try { context.getSystemService(NotificationManager::class.java).cancel(tag, id) } catch (_: Exception) {}

    fun post(context: Context, id: Int, n: Notification, tag: String? = null) {
        val nm = context.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 33 && !nm.areNotificationsEnabled()) return
        try { nm.notify(tag, id, n) } catch (_: SecurityException) {}
    }

    /** Posted with its tag, and timed out by its kind (`NoticeExpiry`): old ones go by themselves. */
    fun post(context: Context, id: Int, b: NotificationCompat.Builder, tag: String) {
        NoticeExpiry.minutes(tag)?.let { b.setTimeoutAfter((it * 60_000).toLong()) }
        post(context, id, b.build(), tag)
    }

    /** Takes off the notifications older than their kind's time (`NoticeExpiry`), whenever the app is awake. */
    fun sweep(context: Context) {
        val nm = context.getSystemService(NotificationManager::class.java)
        val active = try { nm.activeNotifications.toList() } catch (_: Exception) { return }
        val due = NoticeExpiry.due(active.map { it.tag to it.postTime / 1000.0 }, nl.haltewekker.core.Iso.now()).toSet()
        for (a in active) if (a.tag != null && a.tag in due) nm.cancel(a.tag, a.id)
    }

    /** (0.10.20, iOS 0.42.25) A moment of the ride: its notices that no longer apply go now (only those posted before it). */
    fun drop(context: Context, m: NoticeExpiry.Moment) {
        val nm = context.getSystemService(NotificationManager::class.java)
        val at = System.currentTimeMillis()
        val active = try { nm.activeNotifications.toList() } catch (_: Exception) { return }
        val gone = NoticeExpiry.dueOn(active.filter { it.postTime < at }.map { it.tag }, m).toSet()
        for (a in active) if (a.tag != null && a.tag in gone && a.postTime < at) try { nm.cancel(a.tag, a.id) } catch (_: Exception) {}
    }

    fun cancel(context: Context, id: Int) = context.getSystemService(NotificationManager::class.java).cancel(id)
}
