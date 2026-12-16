import AuthenticationServices
import SwiftUI

struct RootView: View {
    @EnvironmentObject var trip: TripManager
    @EnvironmentObject var watch: WatchStore
    @EnvironmentObject var go: GoStore
    @EnvironmentObject var planner: Planner
    @ObservedObject private var plannedDock = PlannedDockStore.shared
    /// (0.47.0) The planned trip, open from its dock.
    @State private var plannedOpen = false
    @ObservedObject private var notices = Notices.shared
    @ObservedObject private var chosenPage = ChosenPageUp.shared
    @ObservedObject private var busyAsk = BusyStore.shared
    @ObservedObject private var morning = Morning.shared
    @State private var browsing = false         // at a change: looking at the map and the boards for a bit
    @ObservedObject private var profile = ProfileStore.shared
    @ObservedObject private var setup = SetupStore.shared
    @ObservedObject private var friends = FriendStore.shared
    @ObservedObject private var share = LogShareStore.shared
    /// The one-time "Help improve Haltewekker" card (0.32).
    private var askShare: Bool { ShareAsk.showCard(setupDone: profile.profile.setupDone, asked: share.asked, testLive: setup.testLive) }
    /// A new install before its setup (0.23): nothing behind the setup plans for a home and school not chosen yet.
    private var firstRun: Bool { !profile.profile.setupDone && setup.mode == nil }
    /// The first-run setup: a new install's by itself (not over a trip), or opened from Settings.
    private var setupShown: Bool { setup.mode != nil || (!profile.profile.setupDone && trip.phase == .idle) }
    /// The new home's map is what's on screen (not the ride, the alarm, the arrival, Fastest trip or the station home):
    /// Friends opens over it half up, its faces on that map (0.40.2).
    private var mapHomeShown: Bool {
        switch trip.phase {
        case .idle: return !firstRun
        case .transfer: return browsing
        case .alarm, .finished: return false
        default: return rideSmall
        }
    }
    /// (0.48.0, overhaul 3.2) Where the trip you picked is: the dock, or the open trip (a large sheet over the tabs)
    /// (`OpenTrip.shown`; its `newLook` input is always true since 0.52.0, the old look is gone).
    private var openShown: OpenTrip.Shown {
        OpenTrip.shown(.init(newLook: true, open: go.isOpen, docked: go.docked, idle: trip.phase == .idle, firstRun: firstRun))
    }
    /// (0.48.0) The sheet the root puts up over the tabs: the open trip, or the planned trip from its dock. One at a time;
    /// the sheets that keep the dock close first (`OpenTrip.step`, `DockSheets`).
    private enum RootSheet: String, Identifiable {
        case trip, planned
        var id: String { rawValue }
    }
    @State private var rootSheet: RootSheet?
    @State private var closedOthers = false
    @State private var rootSheetUp = false        // its content is on screen (it really came up)
    @ObservedObject private var dockSheets = DockSheets.shared
    private var wantedSheet: RootSheet? { openShown == .sheet ? .trip : plannedOpen && plannedShown ? .planned : nil }
    /// The trip dock is at the bottom (`TripDockBar`).
    private var dockShown: Bool { go.isOpen && go.docked && trip.phase == .idle && !firstRun }
    /// (0.47.0) A trip planned for later waits in the dock as Picked (a train's time, Be there by), while nothing else
    /// is docked.
    private var plannedShown: Bool {
        !firstRun && trip.phase == .idle && !go.isOpen && plannedDock.item(planner) != nil
    }

    /// (0.45.0) The one dock, and what it holds: the trip you picked, the ride made smaller, or the change while you look
    /// around. Over the home and every sheet that keeps it (`tripDockInset`); never over the alarm, the ride screen, the
    /// arrival or the first-run setup.
    private var dockMode: TripDockSlot.Mode? {
        guard !firstRun else { return nil }
        switch trip.phase {
        case .idle: return dockShown ? .trip : plannedShown ? .planned : nil
        case .alarm, .finished: return nil
        case .transfer: return browsing ? .change : nil
        default: return rideSmall ? .ride : nil
        }
    }

    private var dockSlot: TripDockSlot? {
        guard let m = dockMode else { return nil }
        return TripDockSlot(mode: m,
                            openRide: { withAnimation(.easeInOut(duration: 0.3)) { rideSmall = false } },
                            openChange: { withAnimation(.easeInOut(duration: 0.3)) { browsing = false } },
                            openPlanned: { plannedOpen = true })
    }

    /// The stop alarm is ringing: nothing goes over it.
    private var alarming: Bool { if case .alarm = trip.phase { return true }; return false }

    /// The ride screen made smaller (0.26.1): the home in front with the ride bar, the trip running on. For this trip
    /// only (a new one opens full), and never over the alarm (its phase has its own screen).
    @State private var rideSmall = false

    /// (0.46.0) The three tabs (Trips, Friends, You) are on screen: the new look's home moments, the trip docked, the
    /// ride made smaller and the change while you look around (`mapHomeShown`). The ride screen, the alarm, the arrival,
    /// Fastest trip and the setup take the whole screen over them.
    private var tabsShown: Bool { mapHomeShown }

    /// On a ride: the ride screen (new look, made smaller: the tabs with the ride in the dock, `tabsShown`).
    private var rideScreen: some View {
        RideViewNew(minimise: { withAnimation(.easeInOut(duration: 0.3)) { rideSmall = true } })
            .transition(.opacity)
    }

    /// Morning screen › Go hands-free: Fastest trip to your first class.
    private func morningGo(_ p: SchoolAlarm.Planned) {
        withAnimation(.easeInOut(duration: 0.35)) { morning.showing = false }
        if trip.phase == .idle {
            if trip.direction != .toSchool { trip.pick(.toSchool) }
            go.open(to: .school, from: trip.lastFix, deadline: p.beThere, label: "your \(Fmt.hhmm(p.classStart)) class",
                    planKey: GoStore.schoolKeyIfDue(p.classStart, now: Date()))
        }
    }

    var body: some View {
        Group {
            if tabsShown {
                // (0.46.0) the three tabs, the dock above the tab bar on each (the home, the ride made smaller, the change)
                MainTabs().transition(.opacity)
            } else {
            switch trip.phase {
            // (0.52.0) one look: the idle home and the change while you look around are always the tabs
            case .idle: DS.page.ignoresSafeArea()
            case .alarm:
                // (0.54.21) a gentle wake-up (you're awake): the calm card with Got it; ringing: the alarm
                if trip.alertLevel.gentle { GentleArriveView() } else { AlarmViewNew() }
            case .transfer, .finished:
                ArrivalViewNew(browse: { withAnimation(.easeInOut(duration: 0.3)) { browsing = true } })
            default: rideScreen
            }
            }
        }
        .onChange(of: trip.phase) { _, p in
            if p != .transfer { browsing = false }
            // the ride made smaller holds for this trip only; the alarm takes the screen and the ride opens full after it
            let ringing: Bool = { if case .alarm = p { return true }; return false }()
            rideSmall = RideBar.keepsSmall(rideSmall, rideOn: p != .idle, alarm: ringing)
            if p != .idle && go.isOpen { go.close(.start) }        // a trip started: the ride screen takes over
        }
        .animation(.easeInOut(duration: 0.35), value: go.isOpen)
        // (0.43.5) the trip you picked, docked at the bottom until you're on board (then the ride); (0.45.0) the same dock
        // is the ride made smaller and the change while you look around; (0.46.0) each tab draws it above the tab bar
        .animation(DS.move, value: dockMode)
        // (0.45.0, as the ride bar did) the ride made smaller opens again when it asks you to pick again, and keeps
        // the ride screen's own refresh of the buses at the stop going (it feeds which one you get on)
        .onChange(of: trip.pickAgain) { _, p in if p && rideSmall { withAnimation(.easeInOut(duration: 0.3)) { rideSmall = false } } }
        .onChange(of: rideSmall) { _, small in if small && trip.pickAgain { rideSmall = false } }
        .task(id: RideLoopKey(index: trip.index, on: dockMode == .ride)) {
            guard dockMode == .ride else { return }
            while !Task.isCancelled {
                // (power P2, 1.4) the buses at your stop while you wait to get on: behind the screen too (`ScreenPace.waitingTrip`)
                let seen: Bool = ScreenPace.shown(active: UIApplication.shared.applicationState == .active)
                if trip.waitingToBoard, ScreenPace.runs(.waitingTrip, shown: seen) { await trip.loadUpcoming() }
                try? await Task.sleep(nanoseconds: 20_000_000_000)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: go.docked)
        // a test setup in use (Settings › Your school and home › Test the setup as a new user): the way back
        .safeAreaInset(edge: .top, spacing: 0) {
            if setup.testLive && trip.phase == .idle { TestSetupBanner().transition(.move(edge: .top).combined(with: .opacity)) }
        }
        .animation(DS.quick, value: setup.testLive)
        // (0.32) once, for someone whose setup was done before it asked: Help improve Haltewekker
        .safeAreaInset(edge: .top, spacing: 0) {
            if askShare && trip.phase == .idle && !firstRun && setup.mode == nil {
                ShareAskCard().transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(DS.quick, value: askShare)
        .fullScreenCover(isPresented: Binding(get: { setupShown }, set: { _ in })) {
            let m = setup.mode ?? .firstRun
            SetupFlow(mode: m, draft: setup.draft(for: m))
        }
        .sheet(isPresented: $setup.demoAfter) { DemoSheetNew().presentationDetents([.large]) }
        // (0.48.0) the open trip (Fastest trip, a large sheet over the tabs: swipe it down and it's in the dock again, still
        // watched), or (0.47.0) the planned trip from its dock (view, change, remove, take it now)
        .sheet(item: Binding(get: { rootSheet }, set: { v in if v == nil { closedByHand() } })) { s in
            Group {
                switch s {
                case .trip: GoViewNew().dsSheet(detents: [.large])
                case .planned: PlannedTripsSheetNew()
                }
            }
            .onAppear { rootSheetUp = true }
            .onDisappear { rootSheetUp = false }
        }
        // (0.54.3) "Start anyway" for "I'm on it" far from the stop (the open trip's sheet asks while it's up)
        .modifier(FarStartAlert(go: go, enabled: !rootSheetUp))
        .onChange(of: wantedSheet) { _, _ in syncSheet() }
        .onChange(of: dockSheets.up) { _, _ in syncSheet() }
        .onChange(of: rootSheet) { _, _ in syncSheet() }
        .onChange(of: plannedShown) { _, on in if !on { plannedOpen = false } }
        .onAppear { syncSheet() }
        // (0.47.0) a train taken from Plan's list docks once the planner has its buses
        .onChange(of: planner.options.map(\.id)) { _, _ in plannedDock.dockIfReady(planner: planner, go: go, trip: trip) }
        // Friends (0.25): from the home's Friends button, or a friend's link. (0.40.2) Over the home map, a sheet half up
        // with the faces drawn on that map, as search; no second map of its own.
        // (0.46.0) with the tabs on screen Friends is a tab (`MainTabs` takes the ask); over the ride screen or the arrival it
        // is still a sheet
        .sheet(isPresented: Binding(get: { friends.showing && !tabsShown }, set: { if !$0 { friends.showing = false } })) {
            FriendsScreen(overMap: false)
                .tripDockInset()
        }
        .overlay {
            if let a = watch.alert, !alarming {          // (not over the alarm: after it)
                PlatformAlertViewNew(alert: a) { watch.dismiss() }.transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: watch.alert)
        // (0.43.5) "Was the 305 full?" from its notification: over whatever is open (the ride, the dock, any tab), not
        // over the alarm
        .overlay(alignment: .bottom) {
            if let p = busyAsk.prompt, !alarming {
                ZStack(alignment: .bottom) {
                    Color.black.opacity(0.25).ignoresSafeArea().onTapGesture { busyAsk.answer(nil) }
                    BusyAskCard(prompt: p).padding(.bottom, DS.s16)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(6)
            }
        }
        .animation(DS.move, value: busyAsk.prompt)
        // after the school alarm: the morning screen, with your photo
        .overlay {
            if morning.showing {
                MorningViewNew(go: morningGo)
                .transition(.opacity)
                .zIndex(5)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: morning.showing)
        // notifications pop up inside the app too, while it's open
        .overlay(alignment: .top) {
            // (0.54.23, field: "Time to go" over the chosen trip page's header and ring) not over the page all the way up:
            // it shows in the page instead, or not at all when the page says it already
            if let n = notices.current, ChosenTrip.noticeSpot(kind: n.kind, pageUp: chosenPage.up) == .top {
                NoticeBannerNew(notice: n) { notices.dismiss() }
                .padding(.horizontal, 10).padding(.top, 6)
                .transition(.move(edge: .top).combined(with: .opacity))
                .id(n.id)
                .zIndex(10)
            }
        }
        // (0.45.0) what the dock holds, for the root's inset and every sheet's (`tripDockInset`)
        .environment(\.tripDock, dockSlot)
    }
}

extension RootView {
    /// (0.48.0) Up, down or wait: the root's sheet follows what is wanted, once no sheet keeping the dock is up.
    fileprivate func syncSheet() {
        let want: RootSheet? = wantedSheet
        switch OpenTrip.step(wanted: want != nil, shown: rootSheet != nil, others: dockSheets.up) {
        case .hide:
            rootSheet = nil
        case .closeOthers:
            closedOthers = true
            dockSheets.closeAll()
            // (one that won't close: the trip stays in the dock rather than nowhere)
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard rootSheet == nil, wantedSheet == want, dockSheets.up > 0 else { return }
                if want == .trip, go.fullScreen { go.dock() }
                if want == .planned { plannedOpen = false }
            }
        case .show:
            // (after the others close: their slide down first)
            let wait: UInt64 = closedOthers ? 350_000_000 : 0
            closedOthers = false
            Task { @MainActor in
                if wait > 0 { try? await Task.sleep(nanoseconds: wait) }
                guard rootSheet == nil, wantedSheet == want, dockSheets.up == 0 else { return }
                rootSheet = want
                // (a sheet that keeps no dock was up: it couldn't come up. The trip goes back to the dock, not lost.)
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                if rootSheet == want, !rootSheetUp { closedByHand() }
            }
        case .none:
            if let w = want, let r = rootSheet, w != r { rootSheet = nil }
        }
    }

    /// The sheet swiped down (or closed from inside): the open trip goes back to the dock, still watched (there: it
    /// closes, `GoStore.back`); the planned trip's sheet is just closed.
    fileprivate func closedByHand() {
        let was: RootSheet? = rootSheet
        rootSheet = nil
        switch was {
        case .trip?: if go.fullScreen { withAnimation(.easeInOut(duration: 0.35)) { GoStore.back(go) } }
        case .planned?: plannedOpen = false
        case nil: break
        }
    }
}

/// (0.45.0) The ride made smaller's refresh loop runs once per leg while the dock holds the ride.
private struct RideLoopKey: Equatable {
    let index: Int
    let on: Bool
}
