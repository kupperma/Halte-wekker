package nl.haltewekker.friends

import android.content.Context
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import java.util.concurrent.TimeUnit

/**
 * The Friends background check (iOS: the school alarm's background refresh): WorkManager, about once an hour with a
 * network, only while there's an account with someone in the list (a friend, or a request either way). It sends what's
 * waiting and reads the mailbox; new lines become one notification per chat. No push, no loop of its own.
 */
object FriendWork {
    private const val NAME = "friends-refresh"

    /** The hourly Friends check set while someone is in Friends (true: done; false: WorkManager not there). */
    fun update(c: Context): Boolean {
        val wm = try { WorkManager.getInstance(c) } catch (_: Exception) { return false }
        if (!someone()) { wm.cancelUniqueWork(NAME); return true }
        wm.enqueueUniquePeriodicWork(NAME, ExistingPeriodicWorkPolicy.KEEP,
            PeriodicWorkRequestBuilder<FriendWorker>(1, TimeUnit.HOURS, 20, TimeUnit.MINUTES)
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()).build())
        return true
    }

    private fun someone(): Boolean {
        val b = FriendStore.book.value
        return FriendStore.hasAccount && b != null && (b.friends.isNotEmpty() || b.incoming.isNotEmpty() || b.outgoing.isNotEmpty())
    }

    /** (0.23.3, power wave P4, PLAN 3.2) What [update] depends on, for a start's key (`ColdStart.workKey`). */
    fun inputs(): String = "friends=${someone()}"
}

class FriendWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        nl.haltewekker.logs.BatteryLogStore.wake("friends")      // (0.23.0, power P1 M4) counted only
        FriendStore.init(applicationContext)
        try { FriendStore.syncAndWait(FriendStore.Why.AUTO) } catch (_: Exception) {}
        nl.haltewekker.logs.BatteryLogStore.flushNow()
        return Result.success()
    }
}
