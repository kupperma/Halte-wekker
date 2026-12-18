package nl.haltewekker.friends

import android.content.Context
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.FlowPreview
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.debounce
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import nl.haltewekker.ride.Notifications
import nl.haltewekker.ride.Phase
import nl.haltewekker.ride.RideState
import nl.haltewekker.ride.RideStore
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.File

/** The relay's live-link routes (relay/live.js): no account, JSON, one try each. */
class LiveRelay(private val base: String = LiveCrypto.RELAY, private val userAgent: String = "Haltewekker-Android") {
    sealed class Answer {
        data class Ok(val exp: Long?, val mseq: Int = 0, val seq: Int = 0) : Answer()
        data object Ended : Answer()
        data object Slow : Answer()
        data class Failed(val status: Int) : Answer()
    }

    data class Got(val data: String, val at: Long?, val exp: Long?, val seen: Int = 0, val replies: List<Triple<Int, Double, String>> = emptyList())

    private suspend fun call(path: String, body: JsonObject): Pair<Int, String> = withContext(Dispatchers.IO) {
        val req = Request.Builder().url(base + path).post(FriendJson.write(body).toByteArray().toRequestBody("application/json".toMediaType()))
            .header("User-Agent", userAgent).header("Cache-Control", "no-store").build()
        try { client.newCall(req).execute().use { r -> r.code to (r.body?.string() ?: "") } } catch (_: Exception) { -1 to "" }
    }

    private fun answer(st: Int, text: String): Answer = when (st) {
        200 -> (FriendJson.parse(text.toByteArray()) as? JsonObject).let { o ->
            fun n(k: String) = (o?.get(k) as? JsonPrimitive)?.content?.toDoubleOrNull()
            Answer.Ok(n("exp")?.toLong(), n("mseq")?.toInt() ?: 0, n("seq")?.toInt() ?: 0)
        }
        410 -> Answer.Ended
        429 -> Answer.Slow
        else -> Answer.Failed(st)
    }

    suspend fun put(keys: LiveKeys, data: ByteArray, until: Double): Answer {
        val (st, text) = call("/live/v1/put", buildJsonObject {
            put("secret", B64u.encode(keys.secretBytes)); put("data", B64u.encode(data)); put("until", until.toLong())
        })
        return answer(st, text)
    }

    /** (0.10.19, relay 2026-11-30) The trip is as last put: the page's "updated" moves on, `until` as a put's. */
    suspend fun beat(keys: LiveKeys, until: Double): Answer {
        val (st, text) = call("/live/v1/beat", buildJsonObject { put("secret", B64u.encode(keys.secretBytes)); put("until", until.toLong()) })
        return answer(st, text)
    }

    suspend fun end(keys: LiveKeys): Answer {
        val (st, text) = call("/live/v1/end", buildJsonObject { put("secret", B64u.encode(keys.secretBytes)) })
        return answer(st, text)
    }

    /** (relay 2026-11-27) The messages to this link after `after` (the sharer's phone, with its secret): status and answer. */
    suspend fun inbox(keys: LiveKeys, after: Int): Pair<Int, JsonObject?> {
        val (st, text) = call("/live/v1/inbox", buildJsonObject { put("secret", B64u.encode(keys.secretBytes)); put("after", after) })
        return st to (if (st == 200) FriendJson.parse(text.toByteArray()) as? JsonObject else null)
    }

    /** Seen up to `seq` (the pages say "Seen"). */
    suspend fun ack(keys: LiveKeys, seq: Int): Answer {
        val (st, text) = call("/live/v1/ack", buildJsonObject { put("secret", B64u.encode(keys.secretBytes)); put("seq", seq) })
        return answer(st, text)
    }

    /** The sharer's answer, locked (`LiveMessages.sealReply`). */
    suspend fun reply(keys: LiveKeys, data: ByteArray): Answer {
        val (st, text) = call("/live/v1/reply", buildJsonObject { put("secret", B64u.encode(keys.secretBytes)); put("data", B64u.encode(data)) })
        return answer(st, text)
    }

    /** A message to a link's sharer, from this app as a viewer (locked, `LiveMessages.seal`). */
    suspend fun msg(token: String, data: ByteArray): Answer {
        val (st, text) = call("/live/v1/msg?t=$token", buildJsonObject { put("data", B64u.encode(data)) })
        return answer(st, text)
    }

    /** (0.10.8) Your picture, locked (`LiveFace.seal`): the relay keeps it until the link ends. */
    suspend fun face(keys: LiveKeys, data: ByteArray): Answer {
        val (st, text) = call("/live/v1/face", buildJsonObject { put("secret", B64u.encode(keys.secretBytes)); put("data", B64u.encode(data)) })
        return answer(st, text)
    }

    /** What the page reads (`GET /live/v1/get?t=`): the locked data, or the status (404 gone, 410 ended). */
    suspend fun get(token: String): Pair<Int, Got?> = withContext(Dispatchers.IO) {
        val req = Request.Builder().url("$base/live/v1/get?t=$token").header("User-Agent", userAgent).get().build()
        try {
            client.newCall(req).execute().use { r ->
                val o = FriendJson.parse((r.body?.string() ?: "").toByteArray()) as? JsonObject
                fun s(k: String) = (o?.get(k) as? JsonPrimitive)?.content
                r.code to (if (r.code == 200) s("data")?.let {
                    Got(it, s("at")?.toDoubleOrNull()?.toLong(), s("exp")?.toDoubleOrNull()?.toLong(), s("seen")?.toDoubleOrNull()?.toInt() ?: 0,
                        LiveMessages.inbox(buildJsonObject { o?.get("replies")?.let { r -> put("msgs", r) } }))
                } else null)
            }
        } catch (_: Exception) { -1 to null }
    }

    companion object {
        /** (0.23.3, power P4 3.3) Its own limits, no retries (signed), the app's connections to the relay shared (`Net.shared`). */
        val client: OkHttpClient by lazy {
            nl.haltewekker.data.Net.shared(connect = 10, read = 15, call = 20, retry = false, sslRedirects = false,
                listener = nl.haltewekker.logs.BatteryLogStore.listener)
        }
    }
}

/**
 * Live link (0.30), the iOS `LiveLinkStore.swift`: a web page with your trip's live times for someone without the app,
 * made from the ride screen or Friends while a trip runs. Posted only on the ride's existing network tick (at once when
 * the leg, the stage, the vehicle, the platform or the delay changed, else every 45 s the whole state when anything in
 * it changed or a small heartbeat when nothing did, 0.10.19 `LiveBeat`), "Arrived" at the last stop (kept 15 min),
 * ended when the trip ends otherwise, when you stop it, or after 4 hours. No loop of its own; it never changes the ride.
 * Works without a friends account. The link (with its secret and key) is kept in `files/friends/live.json`, not backed up.
 */
object LiveLinkStore {
    @Serializable
    data class Link(
        val keys: LiveKeys,
        val created: Double,
        val name: String,
        val lastSent: Double? = null,
        val lastKey: String = "",
        /** (0.10.19) The last put's `LiveBeat.body` (empty: not known, the next goes whole). */
        val lastBody: String = "",
        val last: LiveState? = null,
        val arrived: Boolean = false,
        val exp: Double? = null,
        /** (relay 2026-11-27) Messages from the link's viewers (the newest 50), the newest one read, and seen up to. */
        val msgs: List<Msg> = emptyList(),
        val lastSeq: Int = 0,
        val seen: Int = 0,
        /** Your answers. */
        val replies: List<LiveReply> = emptyList(),
        /** (0.10.8) The picture the relay has (`LiveFace.stamp`) and its version (the state's `pic`; 0: none). */
        val picStamp: String = "",
        val pic: Int = 0,
    ) {
        val unread: Int get() = msgs.count { it.seq > seen }
    }

    @Serializable
    data class Msg(val seq: Int, val at: Double, val from: String, val fromKind: String = "web", val friendId: String? = null, val text: String)

    @Serializable private data class Saved(val link: Link? = null, val endPending: LiveKeys? = null)

    val link = MutableStateFlow<Link?>(null)
    val making = MutableStateFlow(false)
    val problem = MutableStateFlow<String?>(null)

    private lateinit var ctx: Context
    private var saved = Saved()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val lane = Mutex()
    private var putQueued = false
    private var attached = false
    private val relay = LiveRelay()
    private var asking = false
    private var faceTried: Double? = null
    private const val NAME_KEY = "live.name"

    private val file: File get() = File(FriendStore.folder(ctx), "live.json")
    private fun now() = System.currentTimeMillis() / 1000.0

    private fun save() {
        try {
            val tmp = File(file.parentFile, "live.json.tmp")
            tmp.writeText(FriendJson.encodeString(Saved.serializer(), saved))
            tmp.renameTo(file)
        } catch (_: Exception) {}
        link.value = saved.link
    }

    /** One at a time (a put, the arrival, the end), in order. */
    private fun enqueue(op: suspend () -> Unit) { scope.launch { lane.withLock { try { op() } catch (_: Exception) {} } } }

    @OptIn(FlowPreview::class)
    fun attach(c: Context) {
        if (attached) return
        attached = true
        ctx = c.applicationContext
        saved = (try { file.takeIf { it.exists() }?.readText() } catch (_: Exception) { null })?.let { FriendJson.decode(Saved.serializer(), it) } ?: Saved()
        link.value = saved.link
        scope.launch {
            RideStore.state.map { it?.let { s -> "${s.phase}|${s.index}|${s.vehicleTripId}|${FriendTravelShare.stage(s, now())}" } ?: "none" }
                .distinctUntilChanged().debounce(2000).collect { phaseChanged() }
        }
        // (0.10.19) a new delay or departure time: at once when it changes what the page says
        scope.launch {
            RideStore.state.map { it?.let { s -> "${s.delayMin}|${s.leg?.departure}|${s.leg?.delay}|${s.leg?.platform}" } ?: "none" }
                .distinctUntilChanged().debounce(2000).collect { tick() }
        }
        // (travel S1c) the leg's arrival as the page shows it is the frame's (`Project.liveLink`): at once when it moves
        scope.launch {
            nl.haltewekker.ride.TravelHost.frame.map { f -> f.ride?.let { r -> "${r.legNo}|${r.to.calls}|${r.arrival?.at}|${r.arrival?.source}|${r.arrival?.delayMin}" } ?: "none" }
                .distinctUntilChanged().debounce(2000).collect { tick() }
        }
        settle()
    }

    fun running(s: RideState?) = s != null && s.phase != Phase.FINISHED

    val canMake: Boolean get() = running(RideStore.state.value)

    /** The name the page says: your friends name, else the one you typed last time. */
    val defaultName: String
        get() = LiveNames.sender(FriendStore.book.value?.myName, ctx.getSharedPreferences("friends", Context.MODE_PRIVATE).getString(NAME_KEY, ""))

    private fun phaseChanged() {
        val s = RideStore.state.value
        val l = saved.link
        if (l == null || l.arrived) { settle(); return }
        when {
            s?.phase == Phase.FINISHED -> enqueue { arrive() }
            !running(s) -> enqueue { endNow() }
            else -> tick()
        }
    }

    private fun settle() {
        saved.endPending?.let { k -> enqueue { endOnRelay(k) } }
        val l = saved.link ?: return
        if (l.arrived) {
            if (now() >= (l.exp ?: (l.created + LiveRules.MAX_AGE))) { saved = saved.copy(link = null); save() }
            else enqueue { inbox() }
            return
        }
        if (!running(RideStore.state.value)) enqueue { endNow() }
    }

    /** The ride's network tick, or the leg changed: the next state when it's due. */
    fun tick() {
        if (!attached) return
        if (saved.endPending != null) settle()
        val l = saved.link
        val s = RideStore.state.value
        if (l == null || l.arrived || putQueued) { if (l?.arrived == true) settle(); return }
        if (!running(s) || s == null) return
        if (LiveRules.expired(l.created, now())) { enqueue { endNow() }; return }
        val st = state(s, l) ?: return
        val face = faceDue(l)
        if (!face && send(l, st) == LiveBeat.Send.NONE) return
        putQueued = true
        enqueue {
            putQueued = false
            if (face) sendFace()
            val cur = saved.link ?: return@enqueue
            val rs = RideStore.state.value ?: return@enqueue
            if (cur.arrived) return@enqueue
            val it = state(rs, cur) ?: return@enqueue
            when (if (face) LiveBeat.Send.PUT else send(cur, it)) {
                LiveBeat.Send.PUT -> put(it, arrived = false)
                LiveBeat.Send.BEAT -> beat()
                LiveBeat.Send.NONE -> {}
            }
        }
    }

    /** (0.10.19) What goes out for this state: the whole of it, a heartbeat, or nothing yet (`LiveBeat.decide`). */
    private fun send(l: Link, s: LiveState): LiveBeat.Send =
        LiveBeat.decide(true, l.lastSent, l.lastKey, LiveBeat.key(s), l.lastBody, LiveBeat.body(s), now())

    /** (0.10.19) The trip is as last put: the page's "updated" moves on, the link lives on as with a put. Not taken (an
     *  older relay, a slow answer): the next one goes whole. */
    private suspend fun beat() {
        val l = saved.link ?: return
        val now = now()
        val a = relay.beat(l.keys, LiveRules.until(l.created, now, false))
        val cur = saved.link ?: return
        if (cur.keys != l.keys) return
        when (a) {
            is LiveRelay.Answer.Ok -> {
                saved = saved.copy(link = cur.copy(lastSent = now, exp = a.exp?.toDouble() ?: cur.exp))
                problem.value = null
                save()
                if (a.mseq > cur.lastSeq) inbox()
            }
            LiveRelay.Answer.Ended -> { saved = saved.copy(link = null); save() }
            else -> { saved = saved.copy(link = cur.copy(lastBody = "")); save() }
        }
    }

    /** The trip as the page shows it: the state friends get (0.26), with how late and when the next ride leaves. */
    fun state(s: RideState, l: Link): LiveState? {
        val now = now()
        // (travel S1c, K12, INV-01, INV-06) the leg you're on from the frame (`Project.liveLink`): its one arrival, where
        // it ends instead of your stop when it doesn't call there, and how late as the page takes it
        val share = FriendTravelShare.current(s)
        val tr = FriendTravelShare.build(s, now, share) ?: return null
        val leg = s.leg ?: return null
        var dep: Double? = null
        var late: Int? = null
        // (travel S3a, INV-13) at a change the next ride's departure is the core's (`frame.change`), as the tabs show it;
        // without one (none yet, or missed) the leg's own, as the tabs fall back too
        val nd = nl.haltewekker.ride.TravelScreens.nextDep(nl.haltewekker.ride.TravelHost.frame.value)
        if (tr.stage != TravelState.Stage.RIDING) {
            val n = nd?.takeIf { it.leg == s.index }
            if (n != null) {
                // (S3a fix) a missed one: no departure (never the plan's); late as a page says it (0 only from a live time)
                dep = n.at
                late = n.late
            } else {
                dep = leg.departure
                if (leg.live) late = maxOf(0, leg.delay)
            }
        } else {
            // 1 or more as it is, 0 ("on time") only from a live time, else none: never "on time" from a timetable, a
            // physics estimate, or a last live or late time at 0 (`Project.pageLate`)
            late = share?.pageLate
        }
        val base = LiveRules.state(tr, l.name, dep, late, now)
        // (v2, relay 2026-11-27) the whole trip: its legs, the leg you're on (its stops and road), the vehicle's own GPS
        return try {
            val tripId = s.vehicleTripId ?: leg.tripId
            val saved = nl.haltewekker.ride.RideCacheStore.saved(tripId, s.startedAt, now)
            val num = leg.num.ifEmpty { FriendTravelShare.numbers[tripId] ?: "" }
            val fix = if (s.vehicleTripId == null) null else nl.haltewekker.live.RealPositions.usable(nl.haltewekker.live.LiveFeeds.buses.fixes, tripId, now)
                ?: num.toIntOrNull()?.let { nl.haltewekker.live.LiveFeeds.trains[it] }?.let { nl.haltewekker.live.RealPositions.usable(it, tripId, now, stops = nl.haltewekker.live.LiveNeed.stops(leg)) }
            val coach = FriendTravelShare.coachTrip.value?.let { id -> FriendTravelShare.coach.value?.let { id to it } }
            val f = nl.haltewekker.ride.TravelHost.frame.value
            // (travel S4) the leg's stops and the next one by where the vehicle is: the frame's rows of this leg (S4 review
            // fix: without rows, the frame's next stop)
            val frame = nl.haltewekker.ride.TravelScreens.ride(f, s.index)
            val cur = LiveTripV2.Current(share?.eta, share?.endsAt?.let(nl.haltewekker.ui.Fmt::place), share?.endPoint,
                doorEnd = nl.haltewekker.ride.TravelScreens.doorEnd(f, s.index), next = nd?.let { LiveTripV2.NextLeg(it.leg, it.at, it.late) },
                rows = frame?.stops, nextStop = frame?.nextStop?.name)
            val trip = LiveTripV2.fromRide(s.trip, s.index, s.destination, cur, saved, fix?.let { LiveTripV2.Vehicle(it.lat, it.lon, it.at) },
                coach, LiveTripV2.face(FriendStore.myAccount), now, MusicShareStore.forLink(running(s)),
                roads = { id -> nl.haltewekker.ride.RideCacheStore.saved(id, s.startedAt, now)?.shape }, pic = l.pic.takeIf { it > 0 },
                later = { id -> nl.haltewekker.ride.RideCacheStore.saved(id, s.startedAt, now) }, notes = { _, r -> notes(r) })
            LiveTripV2.build(base, trip, now)
        } catch (_: Exception) { base }
    }

    /** (relay 2026-12-07) What NS says about a train ride of the trip, for the page (`LiveNote`): cancelled, where it ends
     *  early (and whether before your stop), shorter, busy. Asks for the station's board (`TrainNoticeStore` keeps it). */
    private fun notes(r: nl.haltewekker.data.Ride): List<LiveNote> {
        if (!r.isTrain || !::ctx.isInitialized) return emptyList()
        val code = nl.haltewekker.ride.TrainNoticeStore.code(ctx, r) ?: return emptyList()
        scope.launch { try { nl.haltewekker.ride.TrainNoticeStore.board(code) } catch (_: Exception) {} }
        val list = nl.haltewekker.ride.TrainNoticeStore.notices(nl.haltewekker.ride.TrainNoticeStore.rows.value, code, r.num, r.scheduledDeparture)
        return list.mapNotNull { n ->
            when (n.kind) {
                nl.haltewekker.ride.TrainNotice.Kind.CANCELLED, nl.haltewekker.ride.TrainNotice.Kind.SHORTER,
                nl.haltewekker.ride.TrainNotice.Kind.BUSY -> LiveNote(n.kind.key)
                nl.haltewekker.ride.TrainNotice.Kind.ENDS_EARLY -> n.station?.let { st ->
                    val stops = nl.haltewekker.ride.TrainNoticeStore.stops.value[r.tripId]
                    if (stops == null) scope.launch { try { nl.haltewekker.ride.TrainNoticeStore.stopsOf(r.tripId) } catch (_: Exception) {} }
                    LiveNote("endsEarly", st, n.reason, nl.haltewekker.ride.TrainNotice.cut(st, r.toStop, stops, r.fromStop).key)
                }
                else -> null
            }
        }
    }

    /** Makes a link for this trip and posts its first state; null: no trip runs, or the relay couldn't be reached. */
    suspend fun make(name: String): String? {
        val n = FriendNames.clean(name)
        val s = RideStore.state.value
        if (!canMake || s == null || n.isEmpty() || making.value) return null
        if (FriendStore.book.value?.myName.isNullOrEmpty()) ctx.getSharedPreferences("friends", Context.MODE_PRIVATE).edit().putString(NAME_KEY, n).apply()
        making.value = true
        problem.value = null
        try {
            return lane.withLock {
                saved.link?.takeIf { !it.arrived }?.let { endOnRelay(it.keys) }
                val l = Link(LiveKeys.make(), now(), n)
                saved = saved.copy(link = l)
                save()
                val st = state(s, l)
                if (st == null || !put(st, arrived = false)) {
                    saved = saved.copy(link = null)
                    save()
                    problem.value = "Couldn’t make the link. Check your connection and try again."
                    null
                } else {
                    // (your picture, then a state that says so; the relay takes one every 5 s)
                    if (faceDue(l)) enqueue {
                        sendFace()
                        delay(5200)
                        val cur = saved.link?.takeIf { it.keys == l.keys && !it.arrived } ?: return@enqueue
                        RideStore.state.value?.let { rs -> state(rs, cur)?.let { put(it, arrived = false) } }
                    }
                    l.keys.link
                }
            }
        } finally { making.value = false }
    }

    /** "Stop sharing": the page says the link has ended, at once. */
    fun stop() {
        val l = saved.link ?: return
        saved = saved.copy(link = null)
        save()
        enqueue { endOnRelay(l.keys) }
    }

    private suspend fun arrive() {
        val l = saved.link ?: return
        if (l.arrived) return
        val stop = RideStore.state.value?.trip?.last?.toStop
        val st = LiveRules.arrived(l.last, l.name, stop, now())
        var ok = put(st, arrived = true)
        if (!ok) { delay(6000); ok = put(st, arrived = true) }
        val cur = saved.link ?: return
        if (cur.keys != l.keys) return
        if (ok) { saved = saved.copy(link = cur.copy(arrived = true)); save() } else endNow()
    }

    private suspend fun endNow() {
        val l = saved.link ?: return
        saved = saved.copy(link = null)
        save()
        endOnRelay(l.keys)
    }

    private suspend fun endOnRelay(k: LiveKeys) {
        val a = relay.end(k)
        saved = if (a is LiveRelay.Answer.Failed && a.status <= 0) saved.copy(endPending = k)
        else if (saved.endPending == k) saved.copy(endPending = null) else saved
        save()
    }

    // MARK: messages (relay 2026-11-27): read with the link's secret, opened with its key; never logged, only counted

    /** The new messages: each one a notification ("💬 Kim: On my way"), kept on the link card. */
    private suspend fun inbox() {
        if (asking) return
        val l = saved.link ?: return
        asking = true
        try {
            val (st, o) = relay.inbox(l.keys, l.lastSeq)
            if (st != 200) return
            val got = LiveMessages.inbox(o).mapNotNull { (seq, at, data) ->
                val d = B64u.decode(data) ?: return@mapNotNull null
                LiveMessages.open(d, l.keys.keyBytes, l.keys.token)?.let { m -> Msg(seq, at.takeIf { it > 0 } ?: m.at, m.from, m.fromKind, m.friendId, m.text) }
            }
            val top = LiveMessages.inbox(o).maxOfOrNull { it.first } ?: l.lastSeq
            val cur = saved.link ?: return
            if (cur.keys != l.keys) return
            saved = saved.copy(link = cur.copy(msgs = (cur.msgs + got).distinctBy { it.seq }.takeLast(50), lastSeq = maxOf(cur.lastSeq, top)))
            save()
            for (m in got) {
                val lm = LiveMessage(m.from, m.fromKind, m.friendId, m.text, m.at)
                Notifications.liveMessage(ctx, m.seq, "💬 " + LiveMessages.sender(lm, ::friendName), m.text)
            }
            if (got.isNotEmpty()) nl.haltewekker.logs.FieldLog.ride("live link: ${got.size} new message" + if (got.size == 1) "" else "s")
        } finally { asking = false }
    }

    /** The name of a friend by account (an app's message carries it), or null. */
    fun friendName(account: String): String? = FriendStore.book.value?.friends?.firstOrNull { it.id == account }?.name

    /** You looked at them (the card, or a notification opened): the pages say "Seen". */
    fun markSeen() {
        val l = saved.link ?: return
        if (l.unread == 0) return
        val top = l.msgs.maxOf { it.seq }
        saved = saved.copy(link = l.copy(seen = top))
        save()
        for (m in l.msgs) if (m.seq > l.seen) Notifications.cancelTag(ctx, "livemsg-${m.seq}", Notifications.NEWS_ID + 4)
        enqueue { relay.ack(l.keys, top) }
    }

    /** "Reply": every page of the link shows it under the messages. */
    suspend fun reply(text: String): Boolean {
        val l = saved.link ?: return false
        val t = LiveTripV2.clean(text, LiveMessages.MAX_TEXT)
        if (t.isEmpty()) return false
        val r = LiveReply(t, Math.floor(now()), l.msgs.lastOrNull()?.seq)
        val a = lane.withLock { relay.reply(l.keys, LiveMessages.sealReply(r, l.keys.keyBytes, l.keys.token)) }
        if (a !is LiveRelay.Answer.Ok) return false
        saved.link?.takeIf { it.keys == l.keys }?.let { saved = saved.copy(link = it.copy(replies = (it.replies + r).takeLast(10))); save() }
        return true
    }

    // MARK: your picture (0.10.8): 128 px, ≤ 12 KB, locked with the link's key; put once, again when it changes

    private fun faceDue(l: Link): Boolean = LiveFace.due(LiveFace.stamp(FriendStore.myPicture.value), l.picStamp, faceTried, now())

    private suspend fun sendFace() {
        val l = saved.link ?: return
        val src = FriendStore.myPicture.value ?: return
        val stamp = LiveFace.stamp(src)
        if (!LiveFace.due(stamp, l.picStamp, faceTried, now())) return
        faceTried = now()
        val jpeg = withContext(Dispatchers.Default) { small(src) } ?: return
        val a = relay.face(l.keys, LiveFace.seal(jpeg, l.keys.keyBytes, l.keys.token))
        val cur = saved.link ?: return
        if (cur.keys != l.keys || a !is LiveRelay.Answer.Ok) return
        saved = saved.copy(link = cur.copy(picStamp = stamp, pic = cur.pic + 1))
        save()
        faceTried = null
    }

    /** The picture at 128 px, a JPEG of at most 12 KB (lower quality until it fits); null: it can't be read. */
    private fun small(jpeg: ByteArray): ByteArray? = try {
        val b = android.graphics.BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size)
        val side = minOf(b.width, b.height)
        val sq = android.graphics.Bitmap.createBitmap(b, (b.width - side) / 2, (b.height - side) / 2, side, side)
        val out = android.graphics.Bitmap.createScaledBitmap(sq, LiveFace.SIDE, LiveFace.SIDE, true)
        listOf(70, 60, 50, 40, 30).firstNotNullOfOrNull { q ->
            val o = java.io.ByteArrayOutputStream()
            out.compress(android.graphics.Bitmap.CompressFormat.JPEG, q, o)
            o.toByteArray().takeIf { it.size <= LiveFace.MAX_BYTES }
        }
    } catch (_: Exception) { null }

    private suspend fun put(s: LiveState, arrived: Boolean): Boolean {
        val l = saved.link ?: return false
        val data = try { LiveCrypto.lock(s, l.keys) } catch (_: Exception) { return false }
        val now = now()
        val a = relay.put(l.keys, data, LiveRules.until(l.created, now, arrived))
        val cur = saved.link ?: return false
        if (cur.keys != l.keys) return false
        return when (a) {
            is LiveRelay.Answer.Ok -> {
                saved = saved.copy(link = cur.copy(lastSent = now, lastKey = LiveBeat.key(s), lastBody = LiveBeat.body(s), last = s, exp = a.exp?.toDouble()))
                problem.value = null
                save()
                // (relay 2026-11-27) a message came: read it now (the put said there's one)
                if (a.mseq > cur.lastSeq) inbox()
                true
            }
            LiveRelay.Answer.Ended -> { saved = saved.copy(link = null); save(); false }
            else -> false
        }
    }
}
