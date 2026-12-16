package nl.haltewekker.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.platform.LocalLifecycleOwner
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.CoroutineScope

/**
 * (0.23.1, power P2 and-net-L11 / and-ui-L6) A screen's own refresh loop, run only while the app is on screen: it stops
 * when the app goes behind (the lock screen, another app: ON_STOP) and starts again at once when it comes back (ON_START),
 * so what it shows is refreshed then. What must go on with the phone locked runs in `RideService` (the watch, the dock's
 * asks, the ride); the two screen loops that must keep going behind stay plain `LaunchedEffect`s: the dock's look
 * (`DockFeed.send` in `TripDockBar`) and the planned dock's clock (`TripDockStore.due` in `MainActivity`). `UiLoopsTest`
 * checks that no other screen loop runs behind the screen. Pass at least one key (`Unit` for none).
 */
@Composable
fun WhileShown(vararg keys: Any?, block: suspend CoroutineScope.() -> Unit) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(*keys) { lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED, block) }
}
