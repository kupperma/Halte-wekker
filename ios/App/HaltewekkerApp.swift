import AVFoundation
import SwiftUI

@main
struct HaltewekkerApp: App {
    @StateObject private var trip = TripManager()
    @StateObject private var live = LiveStore()
    @StateObject private var planner = Planner()
    @StateObject private var near = NearMe()
    @Environment(\.scenePhase) private var scenePhase
    init() {
        // The profile first (before anything saves a key, so a new install is told from an earlier version's user),
        // then your places and stops: the roles (`Place.home`, `.school`) are yours from the first thing that plans,
        // a background wake-up for the school alarm too.
        // A "Test the setup as a new user" that the app stopped in the middle of goes back first (0.23).
        MainActor.assumeIsolated {
            // (0.42.1) the notifications' buttons and the lock screen's Stop alarm are answered from the very start, also
            // when iOS starts the app in the background just for them (the window, and so the trip engine, comes later)
            AlarmResponder.shared.install()
            let recovered = SetupStore.recoverAtLaunch()
            _ = ProfileStore.shared
            _ = PlacesStore.shared
            _ = StopsStore.shared
            if recovered {
                SnapshotStore.shared.prune(olderThan: 0)
                Task { await SchoolAlarm.shared.refresh(force: true, now: true) }
            }
        }
        Watchdog.shared.start()
        Net.startWatchingConnection()
        // the map on the wall and the station, read and decoded off the main thread while the rest starts
        StillCache.shared.warm()
    }
    var body: some Scene {
        WindowGroup {
            RootView()
                .modifier(AppActionsHandler())          // (0.37) Siri and Shortcuts: Fastest trip, Start my trip
                .environmentObject(trip).environmentObject(live).environmentObject(trip.music)
                .environmentObject(planner).environmentObject(near)
                .environmentObject(NSStore.shared).environmentObject(WatchStore.shared)
                .environmentObject(ScoreBook.shared).environmentObject(StopsStore.shared).environmentObject(LineWatchStore.shared)
                .environmentObject(GoStore.shared)
                .environmentObject(TravelHost.shared)   // (travel S1a) the travel core's frame (SPEC 3.2)
                .modifier(LiveViewHost())               // (0.42.5) someone's live link, opened in the app
                .onOpenURL { url in
                    // (0.42.5) someone's live link: haltewekker://live/<token>#k=… (the page's "Open in Haltewekker")
                    if LiveViewStore.shared.open(url.absoluteString) { return }
                    // a friend's code (haltewekker://friend?…, 0.25), else back from the Spotify sign-in page
                    if FriendStore.shared.handle(url) { return }
                    // (0.42.19) the widget's Near me without your location: ask for it (While Using covers the widget)
                    if WidgetSourceCore.isAskLocation(url) { near.locate(force: true, ask: true); return }
                    // (0.43.3) the What to wear widget, and the outfit in Next leave: haltewekker://wear
                    if WearForecast.isLink(url) { WearStore.shared.ask = true; return }
                    // (0.37) the widget's tap: haltewekker://stop?… opens that stop's sheet
                    if let a = IntentActions.action(url) { AppActions.shared.post(a); return }
                    Task { await trip.music.finish(url) }
                }
                // Friends (0.25): requests are fetched when the app comes to the front (only with an account; no push)
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .active else { return }
                    // (0.54.19) the school wake-up: nothing set on the phone for a day that's off or a plan that's gone
                    Task { await SchoolAlarm.shared.selfCheck("front") }
                    Task { await FriendStore.shared.sync(.auto) }
                    // (0.28.1: shared ride logs, only when you turned it on; at most once an hour)
                    LogShareStore.shared.tick()
                    // (0.36) works on your routes (at most every 4 h), the last way home (hourly, evenings away)
                    Task { await TravelNotes.shared.tick() }
                    // (0.54.10) a newer version? at most every hour (0.54.22), never during a ride or an alarm
                    UpdateStore.shared.tick(busy: trip.phase != .idle)
                }
                .onAppear {
                    Watchdog.shared.mark("drawing the first screen")
                    let t = trip
                    // The station video is silent and must never stop your music: after the first frame (a call to the
                    // audio daemon that can take a while), and not over a trip's own sound that started meanwhile.
                    DispatchQueue.main.async {
                        Watchdog.shared.mark("setting up sound")
                        if t.phase == .idle { t.sound.idleCategory() }
                        Watchdog.shared.mark("drawing the first screen")
                    }
                    near.onPosition = { t.guessFromPlace($0); t.maybeAutoHome($0) }
                    // Friends (0.26): your trip to the friends you show it to, watched from the trip (it changes nothing)
                    FriendTravelShare.shared.attach(t)
                    // (0.29) the Friends extras: region events (at school, leaving home) and the trip's start, read only
                    FriendExtrasStore.shared.attach(t)
                    // (0.30) the live link for people without the app: ends with the trip, read only
                    LiveLinkStore.shared.attach(t)
                    // (0.36) the travel help: where you are, for the last way home
                    TravelNotes.shared.trip = t
                    // (0.52.x) What to wear's Now: the ride and the planned trip in the dock, read only
                    WearStore.shared.attach(trip: t, planner: planner)
                    // (0.28.1) shared ride logs: a trip that ended is a moment to send (only when turned on)
                    LogShareStore.shared.attach(t)
                    Task { await NoticeLog.shared.collectDelivered() }
                    Morning.shared.checkAfterAlarm()
                    UpdateStore.shared.tick(busy: t.phase != .idle)        // (0.54.10) a newer version?
                    // (Recomp is parked on the claude/parked-recomp branch since 0.52: its data stays on the phone,
                    // untouched)
                }
        }
        .backgroundTask(.appRefresh(SchoolAlarm.backgroundId)) {
            // (0.56.0, power P1) counted only: a wake, and the app running behind the screen while it works
            BatteryLog.shared.wake(.refresh, front: false)
            BatteryLog.shared.keep("task", true)
            await SchoolAlarm.backgroundRefresh()
            BatteryLog.shared.keep("task", false)
        }
    }
}
