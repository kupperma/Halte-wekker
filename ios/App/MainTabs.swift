import SwiftUI

/// (0.46.0, overhaul 3.0) Which of the three tabs is in front, and the asks that cross tabs: a tab tapped again (back to
/// its top), and What to wear's "Plan a ride" from the You tab (Plan opens on Trips). Where you are follows `NavCore`.
@MainActor
final class TabStore: ObservableObject {
    static let shared = TabStore()
    @Published private(set) var nav = NavCore.State()
    /// Bumped when a tab is tapped while it's in front: that tab goes back to its top.
    @Published private(set) var toTop: [NavCore.Tab: Int] = [:]
    /// Bumped to open Plan (empty, leaving now) on the Trips tab.
    @Published private(set) var planAsk = 0

    var tab: NavCore.Tab { nav.tab }

    func select(_ t: NavCore.Tab) {
        let again = t == nav.tab
        nav = NavCore.reduce(nav, .select(t)).state
        if again { toTop[t, default: 0] += 1 }
    }

    /// A link to a tab (a notification, the widget, a friend's link): that tab, at its top.
    func open(_ t: NavCore.Tab) {
        nav = NavCore.reduce(nav, .open(t, nil)).state
    }

    /// (0.51.0) Bumped to open `youPage` on the You tab (it alone over the tab's top).
    @Published private(set) var youAsk = 0
    private(set) var youPage: String?

    /// A You page (`YouNav`: "year", "wear", a topic) from another tab: the You tab, on that page.
    func openYou(_ page: String) {
        youPage = page
        open(.you)
        youAsk += 1
    }

    /// Plan on the Trips tab.
    func askPlan() {
        open(.trips)
        planAsk += 1
    }
}

/// (0.46.0) The three tabs, Trips, Friends and You, at the bottom of the app, the same on both phones. The trip dock sits
/// above the tab bar on every tab (each tab's bottom inset, `tripDockInset`), and stays there during a ride (the ride made
/// smaller) and at a change. The ride screen, the alarm, the arrival, Fastest trip and the setup still take the whole
/// screen (`RootView`).
struct MainTabs: View {
    @ObservedObject private var tabs = TabStore.shared
    @ObservedObject private var friends = FriendStore.shared
    @ObservedObject private var faces = FriendsOnMap.shared
    @State private var demo = false

    private var selection: Binding<NavCore.Tab> {
        Binding(get: { tabs.tab }, set: { tabs.select($0) })
    }

    var body: some View {
        TabView(selection: selection) {
            NewHome()
                .tripDockInset(inSheet: false, inPlace: true)
                .tabBarSolid()
                .tabItem { Label("Trips", systemImage: "map") }
                .tag(NavCore.Tab.trips)
            FriendsScreen(asTab: true)
                .tripDockInset(inSheet: false)
                .tabBarSolid()
                .tabItem { Label("Friends", systemImage: "person.2") }
                .badge(friends.badge)
                .tag(NavCore.Tab.friends)
            SettingsHub(tryDemo: {
                Task { @MainActor in try? await Task.sleep(nanoseconds: 500_000_000); demo = true }
            }, asTab: true)
                .tripDockInset(inSheet: false)
                .tabBarSolid()
                .tabItem { Label("You", systemImage: "person.crop.circle") }
                .tag(NavCore.Tab.you)
        }
        .tint(DS.accentText)
        .environment(\.inTabs, true)
        // Friends asked for (a notification, a friend's link, "Add friends to ride with"): the Friends tab
        .onChange(of: friends.showing, initial: true) { _, on in
            guard on else { return }
            tabs.open(.friends)
            friends.showing = false
        }
        // (0.50.0, overhaul 3.4) a friend's face tapped on the Trips map: their page, on the Friends tab
        .onChange(of: faces.tapped) { _, id in if id != nil { tabs.open(.friends) } }
        .sheet(isPresented: $demo) { DemoSheetNew().presentationDetents([.large]) }
    }
}

private extension View {
    /// The tab bar keeps its own background over the map (no see-through bar with the map's streets under the icons).
    func tabBarSolid() -> some View {
        toolbarBackground(.visible, for: .tabBar)
            .toolbarBackground(DS.surface, for: .tabBar)
    }
}

private struct InTabsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// (0.46.0) Drawn inside one of the three tabs (not a sheet over the old home).
    var inTabs: Bool {
        get { self[InTabsKey.self] }
        set { self[InTabsKey.self] = newValue }
    }
}

/// (0.49.0, overhaul 3.3) What the Trips tab asks of the open trip: open on the stops around you ("Stops around you").
@MainActor
final class OpenTripAsk: ObservableObject {
    static let shared = OpenTripAsk()
    /// Bumped for each ask; the open trip takes the ones newer than `taken`.
    @Published private(set) var stops = 0
    var taken = 0

    func askStops() { stops += 1 }
}
