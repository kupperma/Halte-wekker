package nl.haltewekker.live

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import nl.haltewekker.core.Iso
import nl.haltewekker.data.Net

/**
 * The open positions feeds, each fetched only when something asks and at most every 30 s, with its ETag (304:
 * nothing new) and a backoff after failures (iOS `RealPositionsStore`). Nothing polls by itself.
 */
object LiveFeeds {
    private class State { var etag: String? = null; var next = 0.0; var failures = 0; var okAt: Double? = null }

    private val busLock = Mutex()
    private val busState = State()
    @Volatile var buses: RealPositions.Feed = RealPositions.Feed()
        private set

    private val trainLock = Mutex()
    private val trainState = State()
    @Volatile var trains: Map<Int, GPSFix> = emptyMap()
        private set
    @Volatile var trainsAt: Double = 0.0
        private set

    /** (0.21.18) How the feed is doing, for `LiveReason`: failed fetches in a row, when it last answered, its own time. */
    data class Health(val failures: Int, val okAt: Double?, val feedAt: Double?)
    fun busHealth() = Health(busState.failures, busState.okAt, buses.timestamp)
    fun trainHealth() = Health(trainState.failures, trainState.okAt, null)

    /**
     * (travel S8b, live-16, SPEC 4.14) True: an answer with `new` fixes (null: a body that did not parse) keeps the `old`
     * ones that came at `oldAt`: an empty or garbage answer never replaces non-empty fixes younger than 120 s
     * (`TC.Feeds.keepFixes`, tc-feed-vectors.json positionsKeep). Tested by `LiveFeedsKeepTest`.
     */
    fun keep(old: Int, oldAt: Double?, new: Int?, now: Double): Boolean = nl.haltewekker.travelcore.Feeds.keepFixes(old, oldAt, new, now)

    /** OVapi's bus (and tram, metro) positions: fresh enough for `maxAge` seconds, else fetched now. */
    suspend fun busFixes(maxAge: Double = RealPositions.EVERY): Map<String, GPSFix> = withContext(Dispatchers.Default) { busLock.withLock {
        val now = Iso.now()
        if (now >= busState.next) {
            val a = Net.get(RealPositions.FEED_URL, etag = busState.etag)
            when {
                a.status == 200 && a.body != null -> {
                    // (travel S8b, live-16) an empty or garbage body never replaces fixes younger than 120 s
                    val parsed = runCatching { RealPositions.parse(a.body) }.getOrNull()
                    if (keep(buses.fixes.size, busState.okAt, parsed?.fixes?.size, now)) busState.failures++
                    else { buses = parsed ?: RealPositions.Feed(); busState.etag = a.etag; busState.failures = 0; busState.okAt = now }
                }
                a.status == 304 -> { busState.failures = 0; busState.okAt = now }
                else -> busState.failures++
            }
            busState.next = now + maxOf(maxAge, RealPositions.backoff(busState.failures))
        }
        buses.fixes
    } }

    /** (0.23.3, power P4) NS's same answer again (a 304 to its ETag): each train's fix as of `now`, exactly what
     *  [RealPositions.parseTrains] gives for the same text at `now` (it times every train by when the answer came). */
    fun again(trains: Map<Int, GPSFix>, now: Double): Map<Int, GPSFix> = trains.mapValues { it.value.copy(at = now) }

    /** NS's positions of every train, through the relay (no place of yours goes with it). */
    suspend fun trainFixes(maxAge: Double = RealPositions.EVERY): Map<Int, GPSFix> = withContext(Dispatchers.Default) { trainLock.withLock {
        val now = Iso.now()
        if (now >= trainState.next) {
            val a = Net.get(RealPositions.RELAY + RealPositions.TRAINS_PATH, etag = trainState.etag)
            when {
                a.status == 200 && a.body != null -> {
                    val parsed = RealPositions.parseTrains(a.text, now)
                    // (travel S8b, live-16) nor an empty one the train fixes
                    if (parsed != null && !keep(trains.size, trainsAt.takeIf { it > 0 }, parsed.size, now)) {
                        trains = parsed; trainsAt = now; trainState.etag = a.etag; trainState.failures = 0; trainState.okAt = now
                    } else trainState.failures++
                }
                // (0.23.3, power P4, DECISIONS D8) the relay answers 304 when NS's answer is still the one kept (its ETag):
                // the same as that answer coming again, so its fixes are taken as of now, as a 200 with the same text was
                a.status == 304 -> {
                    if (trains.isNotEmpty()) { trains = LiveFeeds.again(trains, now); trainsAt = now }
                    trainState.failures = 0; trainState.okAt = now
                }
                a.status == 404 || a.status == 501 -> { trainState.failures = 0; trainState.next = now + 600; return@withLock trains }
                else -> trainState.failures++
            }
            trainState.next = now + maxOf(maxAge, RealPositions.backoff(trainState.failures))
        }
        trains
    } }
}
