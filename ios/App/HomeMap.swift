import CoreLocation
import MapKit
import SwiftUI

// MARK: settings the map reads

/// Settings → Map → Style.
enum HomeMapStyle: String, CaseIterable, Identifiable {
    case standard, muted, satellite, hybrid
    static let key = "map.style"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .standard: return "Standard"
        case .muted: return "Muted"
        case .satellite: return "Satellite"
        case .hybrid: return "Hybrid"
        }
    }
    /// Only stations, stops and vehicles of our own: no shops or restaurants. Realistic elevation (0.20.1): zoomed out
    /// the map becomes the globe, as you'd expect from a maps app.
    var style: MapStyle {
        switch self {
        case .standard: return .standard(elevation: .realistic, pointsOfInterest: .excludingAll)
        case .muted: return .standard(elevation: .realistic, emphasis: .muted, pointsOfInterest: .excludingAll)
        case .satellite: return .imagery(elevation: .realistic)
        case .hybrid: return .hybrid(elevation: .realistic, pointsOfInterest: .excludingAll)
        }
    }
}

/// Settings keys of the new look.
enum NewLook {
    /// (0.52.0) The old look's switch and Home style are gone: their stored values are left as they are, read by
    /// nothing; Reset everything still clears them.
    static let key = "ui.newLook"
    static let homeStyleKey = "ui.homeStyle"
    static let vehiclesKey = "map.liveVehicles"

    /// Settings › Reset everything: the new look's settings too (your places, the map, the switch, days turned off).
    @MainActor static func resetAll() {
        let d = UserDefaults.standard
        for k in [key, vehiclesKey, HomeMapStyle.key, homeStyleKey, PlanTripModel.recentsKey, PlacesLogic.storageKey] { d.removeObject(forKey: k) }
        PlacesStore.shared.reset()
        SchoolAlarm.shared.clearSkipped()
        TravelNotes.shared.reset()                    // (0.36) the travel help's settings and what it learned
    }
}

// MARK: the stops on the map

/// The stations and stops for the part of the map you look at: `/v1/map/stops` per tile (`StopTiles`), on the
/// background lane, after the camera stops moving, at most every 20 s, and each tile kept for hours.
@MainActor
final class MapStopsModel: ObservableObject {
    /// One for the app: the tiles stay while Fastest trip or the ride has the screen.
    static let shared = MapStopsModel()
    @Published private(set) var stops: [String: Transit.NearStop] = [:]
    private var asked: [StopTile: Date] = [:]
    private var lastLook: Date?
    private var latest: MKCoordinateRegion?
    private var pending: Task<Void, Never>?
    private var running = false
    private var notBefore = Date.distantPast

    /// No look until then (the first seconds after the home appears belong to the live times).
    func hold(until t: Date) { notBefore = max(notBefore, t) }

    /// The camera stopped here: look now, or as soon as the 20 s are up (with wherever the camera is by then).
    func cameraStopped(_ r: MKCoordinateRegion, visible: Bool) {
        latest = r
        guard visible else { return }
        let now = Date()
        let zoom = MapZoom.level(lonDelta: r.span.longitudeDelta)
        guard zoom >= StopTiles.minZoom else { return }
        if now >= notBefore, StopTiles.mayLook(zoom: zoom, visible: visible, last: lastLook, now: now) {
            Task { await look() }
        } else if pending == nil {
            let interval = lastLook.map { StopTiles.minInterval - now.timeIntervalSince($0) } ?? 0
            let wait = max(1, interval, notBefore.timeIntervalSince(now))
            pending = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                guard let self, !Task.isCancelled else { return }
                self.pending = nil
                await self.look()
            }
        }
    }

    /// The screen went away: no look waits for it.
    func pause() { pending?.cancel(); pending = nil }

    private func look() async {
        guard !running, let r = latest, MapZoom.level(lonDelta: r.span.longitudeDelta) >= StopTiles.minZoom else { return }
        running = true
        defer { running = false }
        let first = lastLook == nil                     // (the first look of a launch: the two nearest tiles only)
        lastLook = Date()
        let c = r.center, la = r.span.latitudeDelta / 2, lo = r.span.longitudeDelta / 2
        let tiles = StopTiles.due(StopTiles.covering(minLat: c.latitude - la, minLon: c.longitude - lo, maxLat: c.latitude + la, maxLon: c.longitude + lo,
                                                     limit: first ? 2 : 6),
                                  asked: asked, now: Date())
        if stops.count > 4000 { stops = [:]; asked = [:] }      // (a long day of panning: start again)
        for t in tiles {
            if Task.isCancelled { return }
            let mid = StopTiles.center(t)
            // (the background lane: nobody waits for a stop's dot)
            guard let got = await Transit.nearStopsAnswer(CLLocationCoordinate2D(latitude: mid.lat, longitude: mid.lon)) else { continue }
            asked[t] = Date()
            for s in got where stops[s.id] == nil { stops[s.id] = s }
        }
    }

    /// The stops to draw in a region, and whether with their names.
    func drawn(in r: MKCoordinateRegion) -> (stops: [Transit.NearStop], names: Bool) {
        let c = r.center, la = r.span.latitudeDelta * 0.6, lo = r.span.longitudeDelta * 0.6
        let inView = stops.values.filter { abs($0.lat - c.latitude) <= la && abs($0.lon - c.longitude) <= lo }
        let pick = MapStopsDraw.pick(inView, id: \.id, point: { GeoPoint(lat: $0.lat, lon: $0.lon) }, rail: \.rail,
                                     center: GeoPoint(lat: c.latitude, lon: c.longitude), zoom: MapZoom.level(lonDelta: r.span.longitudeDelta))
        return (pick.ids.compactMap { stops[$0] }, pick.names)
    }
}

/// (0.52.4) The walk to the dock trip's stop, on foot (MapKit's), for the home map under the dock opened in place.
@MainActor
final class DockWalkModel: ObservableObject {
    @Published private(set) var route: MKRoute?

    func update(from: CLLocation?, to: CLLocationCoordinate2D?) async {
        guard let f = from, let t = to else { route = nil; return }
        guard f.distance(from: CLLocation(latitude: t.latitude, longitude: t.longitude)) > 40 else { route = nil; return }
        let req = MKDirections.Request()
        req.source = MKMapItem(placemark: MKPlacemark(coordinate: f.coordinate))
        req.destination = MKMapItem(placemark: MKPlacemark(coordinate: t))
        req.transportType = .walking
        let r: MKRoute? = try? await MKDirections(request: req).calculate().routes.first
        if !Task.isCancelled { route = r }
    }
}

/// (0.52.4) The dock trip's stop on the home map: a person waiting, its line and time, and (0.54.16) why there's no
/// live position while its vehicle isn't drawn by its own GPS (`LiveReason`: "No GPS from this bus").
struct DockStopPin: View {
    let ride: Ride
    let reason: String?
    var body: some View {
        let ink: Color = DS.mode(train: ride.isTrain, line: ride.line)
        VStack(spacing: 0) {
            // (0.54.22) the words in the text colour (AA on the surface: NS blue is 3.6:1 there), the kind's colour on the
            // edge, the point and the dot
            VStack(spacing: 1) {
                HStack(spacing: 5) {
                    Image(systemName: "figure.stand").font(.system(size: 11, weight: .bold))
                    Text("\(ride.line) · \(Fmt.hhmm(ride.departure))").font(DS.footnoteStrong).monospacedDigit()
                }
                if let reason { Text(reason).font(DS.footnote).lineLimit(1) }
            }
            .foregroundStyle(DS.text).padding(.horizontal, 8).padding(.vertical, 5)
            .background(DS.surface, in: RoundedRectangle(cornerRadius: DS.pillRadius))
            .overlay(RoundedRectangle(cornerRadius: DS.pillRadius).stroke(ink, lineWidth: 2))
            Image(systemName: "triangle.fill").font(.system(size: 9)).foregroundStyle(ink).rotationEffect(.degrees(180)).offset(y: -2)
            Circle().fill(Color.white).frame(width: 14, height: 14).overlay(Circle().stroke(ink, lineWidth: 3.5))
        }
        .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Your stop: \(ride.line) at \(Fmt.hhmm(ride.departure))\(reason.map { ", \($0)" } ?? "")")
    }
}

/// A station (a rounded square with a train) or a bus stop (a small dot), with its name when zoomed in. A 44 pt button:
/// tap for its departures; VoiceOver also offers waking you there and planning to it.
struct MapStopMark: View {
    let stop: Transit.NearStop
    let names: Bool
    var tap: () -> Void = {}
    var wake: (() -> Void)? = nil
    var planTo: (() -> Void)? = nil
    var body: some View {
        Group {
            if stop.rail {
                Button(action: tap) {
                    VStack(spacing: -2) {
                        Image(systemName: "tram.fill").font(.system(size: 17, weight: .semibold)).foregroundStyle(DS.onAccent)
                            .frame(width: 34, height: 34)
                            .background(DS.train, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .shadow(color: .black.opacity(0.25), radius: 4, y: 1)
                            .frame(width: DS.hit, height: DS.hit)
                        label(Fmt.place(stop.name), strong: true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(DSPressStyle())
                .modifier(a11y)
            } else {
                // (the name's mirror on the left, hidden, so the dot is the middle: the mark is centred on the stop)
                HStack(spacing: -16) {
                    if names { label(Fmt.stop(stop.name), strong: false).hidden().accessibilityHidden(true) }
                    Button(action: tap) {
                        HStack(spacing: -16) {
                            Circle().fill(DS.bus).frame(width: 12, height: 12)
                                .overlay(Circle().stroke(DS.surface, lineWidth: 2))
                                .frame(width: DS.hit, height: DS.hit)
                            if names { label(Fmt.stop(stop.name), strong: false) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(DSPressStyle())
                    .modifier(a11y)
                }
            }
        }
    }
    private var a11y: StopMarkA11y {
        StopMarkA11y(label: stop.rail ? "Station \(Fmt.place(stop.name))" : "Bus stop \(Fmt.stop(stop.name))", wake: wake, planTo: planTo)
    }
    private func label(_ t: String, strong: Bool) -> some View {
        Text(t).font(strong ? DS.caption : .caption2.weight(.semibold)).foregroundStyle(DS.text).lineLimit(1)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(DS.surface.opacity(0.88), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

/// A stop's mark for VoiceOver: its name, what a double-tap does, and the other actions.
private struct StopMarkA11y: ViewModifier {
    let label: String
    let wake: (() -> Void)?
    let planTo: (() -> Void)?
    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Shows its departures")
            .accessibilityActions {
                if let wake { Button("Wake me at this stop", action: wake) }
                if let planTo { Button("Plan a trip to here", action: planTo) }
            }
    }
}

// MARK: the new home

/// The new home (0.19, "New look"): the map with stations, stops and live vehicles; search and your places on top; the
/// weather and follow-me on the right; the departures around you at the bottom, pulled up into Your day.
struct NewHome: View {
    @EnvironmentObject var trip: TripManager
    @EnvironmentObject var live: LiveStore
    @EnvironmentObject var planner: Planner
    @EnvironmentObject var near: NearMe
    @EnvironmentObject var goStore: GoStore
    /// (0.46.0) What the trip dock holds (nil: nothing). With a trip in it, the home's own trip cards make way: the same
    /// buses twice, in two forms, was one too many.
    @Environment(\.tripDock) private var dockSlot
    @ObservedObject private var tabs = TabStore.shared
    @Environment(\.scenePhase) private var scene
    @ObservedObject private var places = PlacesStore.shared
    @ObservedObject private var etas = ChipETAs.shared                 // (0.53.0) the ETA on every place chip
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var outfit = OutfitStore.shared
    @ObservedObject private var wear = WearStore.shared
    @ObservedObject private var mapStops = MapStopsModel.shared
    @StateObject private var vehicles = LiveVehiclesModel()
    @AppStorage(NewLook.vehiclesKey) private var showVehicles = true
    @AppStorage(HomeMapStyle.key) private var styleRaw = HomeMapStyle.standard.rawValue

    @State private var camera: MapCameraPosition
    @State private var region: MKCoordinateRegion?
    @State private var shown = false                       // on screen (not covered by Fastest trip or the ride)
    @State private var sheet: HomeSheet?
    @ObservedObject private var nearDeps = NearDeparturesModel.shared
    @ObservedObject private var school = SchoolAlarm.shared
    @ObservedObject private var friends = FriendStore.shared
    /// (0.40.2) Friends is a sheet over this map (as search): the faces drawn here, a face tapped opens their page.
    /// (0.50.0) Friends is a tab: the faces stay here, a face tapped opens their page there.
    @ObservedObject private var friendsMap = FriendsOnMap.shared
    @ObservedObject private var friendRoutes = FriendRoutes.shared
    @State private var friendsReturn: PlanReturn?          // where the map was before Friends framed the faces
    @State private var friendsMoved = false
    @State private var mapSize: CGSize = .zero
    /// (0.54.16) Where the map and what covers it are on screen (global points), for centring in the part left free
    /// (`MapCenter`): the map, the part inside the safe area (the tab bar and the dock or its sheet below it), the lowest
    /// edge of the search and chips, the highest of the cards at the bottom.
    @State private var mapFrame: CGRect = .zero
    @State private var safeFrame: CGRect = .zero
    @State private var topCoverY: CGFloat?
    @State private var bottomCoverY: CGFloat?
    @State private var cardCoverY: CGFloat?             // (the tapped vehicle's card, in the cards' place)
    @ObservedObject private var travelLog = TravelLogStore.shared      // (0.35) the December card
    @ObservedObject private var actions = AppActions.shared             // (0.37) the widget's tap, Siri's Wake me at a stop
    @EnvironmentObject var stopsStore: StopsStore
    @State private var focusedCard: String?
    @State private var tapped: DepartureTap?
    @State private var dayOpen = false
    @StateObject private var plan = PlanTripModel()
    @State private var planOpen = false
    @State private var planFromSearch = false
    /// (0.40) Search: a sheet over this map (not a screen of its own), and the stops it found, drawn on this map.
    @State private var searchOpen = false
    @State private var searchHits: [Transit.StopHit] = []
    @State private var warmedUp = false                    // the first seconds after appearing: no vehicles yet
    @State private var idsChangedAt = Date.distantPast     // when the cards last changed (not a swipe: the map stays)
    @State private var weekOpen = false                    // Your week: a sheet over the map (0.40.2; was a cover)
    // follow me (0.20.1): our own state, not MapKit's; kept while the home is away (Fastest trip, the ride)
    @State private var following: Bool
    @State private var followSince = Date()
    @State private var followSpan: Double?                 // the zoom following settled at (a pinch changes it)
    @State private var followLocked = false                // the map has been on you since following began
    @State private var followReached = false              // (0.52.3) the map has been on you since following began
    @State private var lastCamera: MapCamera?
    // (0.52.3) the departures card's height (collapsed, medium, large) and the grabber's drag while the finger is down
    @State private var sheetState = AroundSheet.State()
    @State private var sheetDrag: CGFloat = 0
    // (0.52.4) the trip dock opened in place over this map: its height, the walk to its stop, the map before it framed
    @ObservedObject private var dockSheet = DockSheetStore.shared
    @StateObject private var dockWalk = DockWalkModel()
    @State private var dockReturn: PlanReturn?
    @State private var planReturn: PlanReturn?             // where the map was before Plan fitted a route
    // (0.54.23, `MapCameraPolicy`) a hand moved the map since results or a plan began; their route framed already;
    // the way back under way (saved as "the camera before" if another chip is tapped meanwhile); the insets applied
    @State private var camGestured = false
    @State private var camFramed = false
    @State private var restoring: PlanReturn?
    @State private var handOver: Task<Void, Never>?
    @State private var appliedInsets: MapCenter.Insets = .zero
    @MainActor private static var camLog: (key: String, at: Double)?
    // tapping the map (0.20.1)
    @State private var stopTap: Transit.NearStop?
    @State private var vehicleTap: VehicleTap?
    /// (0.52.5) A bus or train tapped: its small card over the map, "I'm on this one" on it (`VehicleCard`).
    @State private var vehicleCard: CardTap?
    @State private var wakeAt: WakeTarget?
    @MainActor private static var keptFollowing = true
    @MainActor private static var keptCamera: MapCamera?
    /// (0.52.3) When the app last went to the background (`HomeFollow.atStart`: back after a long gap, it follows you).
    @MainActor private static var awaySince: Date?
    /// The phone's newest fix (MapKit's own, while it follows you).
    @MainActor private static let locator = CLLocationManager()

    private struct PlanReturn { let following: Bool; let camera: MapCamera? }

    /// (0.54.23, field: the home's search and chips showed see-through over the results' header) one clean swap
    /// between the home's top, the search and Plan: the old one goes first, then the new one comes, never both at once.
    static let swap: AnyTransition = .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.18).delay(0.1)),
                                                 removal: .opacity.animation(.easeIn(duration: 0.1)))

    enum HomeSheet: String, Identifiable {
        case settings, weather, addPlace, demo, year
        var id: String { rawValue }
    }

    /// Where the map starts before your location is known: where the phone last was, or home.
    private static let startRegion = MKCoordinateRegion(center: CLLocationManager().location?.coordinate ?? Place.home.coordinate,
                                                        latitudinalMeters: 1400, longitudinalMeters: 1400)
    init() {
        // back from Fastest trip or the ride: the map as you left it (following you, or where you had moved it)
        if !Self.keptFollowing, let c = Self.keptCamera {
            _camera = State(initialValue: .camera(c))
            _following = State(initialValue: false)
        } else {
            _camera = State(initialValue: .userLocation(followsHeading: false, fallback: .region(Self.startRegion)))
            _following = State(initialValue: true)
        }
    }

    /// The map is on screen: not under Your day, Fastest trip or the ride, and the app in front.
    private var visible: Bool {
        shown && !dayOpen && !planOpen && !weekOpen && sheet == nil && tapped == nil && stopTap == nil && vehicleTap == nil && wakeAt == nil
            && scene == .active && !goStore.fullScreen && !friends.showing
    }
    private var mapStyle: HomeMapStyle { HomeMapStyle(rawValue: styleRaw) ?? .standard }

    /// The map and what's over it (the body is split in parts, so the type checker gets each in reasonable time).
    private var layers: some View {
        ZStack(alignment: .top) {
            map.ignoresSafeArea()
                .background(GeometryReader { g in
                    Color.clear
                        .onAppear { mapSize = g.size; mapFrame = g.frame(in: .global) }
                        .onChange(of: g.size) { _, n in mapSize = n }
                        .onChange(of: g.frame(in: .global)) { _, f in mapFrame = f }
                })
            // (0.54.16) the part inside the safe area: under the status bar, above the tab bar and the dock (its sheet)
            GeometryReader { g in
                Color.clear
                    .onAppear { safeFrame = g.frame(in: .global) }
                    .onChange(of: g.frame(in: .global)) { _, f in safeFrame = f }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            if friends.showing {
                // (0.40.2) Friends half up over the map: only the map and its faces above it (the home's buttons
                // come back when it closes)
                Color.clear.allowsHitTesting(false)
            } else if planOpen {
                PlanTripOverlay(model: plan, pickOnOpen: planFromSearch, close: closePlan)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .transition(Self.swap)
            } else if searchOpen {
                // (0.53.0) search over this map: the map dimmed, the From/To card, the next trip, your places
                SearchStartView(model: plan, hits: $searchHits, next: searchNext, nextPlace: live.destination(trip.direction),
                                nextName: placeName(live.destination(trip.direction)), take: searchTake, morePlan: { searchToPlan() }, openResults: { searchToResults() },
                                close: { searchOpen = false })
                    .dynamicTypeSize(...DynamicTypeSize.accessibility3)
                    .transition(Self.swap)
            } else {
                VStack(spacing: 0) {
                    // (0.54.0, field) with the trip dock opened large there's no room left above it: the search and the
                    // place chips go (they were pushed up into the status bar), and come back when it comes down
                    if !(dockSlot != nil && dockSheet.detent == .large) {
                        VStack(spacing: 10) {
                            searchRow
                            chipsRow
                            yearBanner
                        }
                        .padding(.horizontal, DS.edge)
                        .padding(.top, 6)
                        .coverEdge($topCoverY, bottom: false)
                        .transition(.opacity)
                    }
                    Spacer(minLength: 0)
                    // (0.52.3) the weather and follow-me ride on the card's top edge, so the card never covers them
                    VStack(spacing: 8) {
                        let controls = dockSlot != nil ? dockSheet.detent != .large : AroundSheet.showsControls(sheetState.detent)
                        HStack { Spacer(); rightColumn }
                            .padding(.horizontal, DS.edge)
                            .opacity(controls ? 1 : 0)
                            .allowsHitTesting(controls)
                            .accessibilityHidden(!controls)
                        // (0.52.5) a tapped bus or train: its small card in the bottom cards' place (never over them)
                        if let c = vehicleCard {
                            vehicleCardView(c).padding(.bottom, DS.s8)
                                .coverEdge($cardCoverY, bottom: true)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        } else if dockSlot == nil {
                            bottomCards.coverEdge($bottomCoverY, bottom: true).transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .offset(y: dockSlot == nil ? AroundSheet.rubber(Double(sheetDrag), detent: sheetState.detent) : 0)
                }
                .animation(DS.move, value: dockSlot == nil)
                .animation(DS.move, value: vehicleCard?.id)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .transition(Self.swap)
            }
            if let t = trip.toast { toast(t) }
        }
    }

    /// Your day, Your week, and Friends over this map.
    private var homeSheets: some View {
        layers
        .sheet(isPresented: $dayOpen) {
            DaySheet(close: { dayOpen = false })
                .tripDockInset()        // (0.45.0) the trip dock stays in sight over every sheet
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        // Your week (both home styles): a sheet like Your day (0.40.2), swiped down or its close button to leave; it
        // was drawn over the map, which no swipe could leave
        .sheet(isPresented: $weekOpen) {
            DaySheet(close: { weekOpen = false }, week: true)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .tripDockInset()
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationBackground(DS.page)
        }
        // (0.46.0) Friends is a tab now, not a sheet over this map: nothing to frame here
    }

    /// The loops, search, and what a friend's trip or a style change asks of the home.
    private var homeLoops: some View {
        homeSheets
        .modifier(HomeLoops())
        // the lists per leg only while they're shown: here your home board under the map (0.20.7)
        .onAppear { live.panelsNeed = panelsShown }
        .onChange(of: panelsShown) { _, n in live.panelsNeed = n }
        // the departures near you, when neither the live store nor your home board has them
        .task(id: ownDepartures && visible) {
            guard ownDepartures else { return }
            while !Task.isCancelled && visible {
                await nearDeps.refresh(at: near.position)
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
        // (0.53.0) the ETA on every place chip: asked while the home is on screen (the place you're going to has its own)
        .task(id: visible) {
            while !Task.isCancelled && visible {
                let dest: String = live.destination(trip.direction).key
                let list: [(id: String, place: Place)] = places.chips.map { (id: $0.id, place: places.place($0)) }.filter { $0.place.key != dest }
                if let mine = places.chips.first(where: { places.place($0).key == dest }), live.nextAsOf == nil {
                    ChipETAs.shared.note(mine.id, arrival: live.next.first?.end)
                }
                await ChipETAs.shared.refresh(list, from: near.position)
                try? await Task.sleep(nanoseconds: near.position == nil ? 10_000_000_000 : 60_000_000_000)
            }
        }
        .onChange(of: focusedCard) { old, new in
            // only a swipe moves the map: not the cards changing under your finger (new answers, the nudge coming)
            let ids = cardIds
            guard Date().timeIntervalSince(idsChangedAt) > 0.6, let new, let from = old ?? ids.first, from != new,
                  ids.contains(new), ids.contains(from) else { return }
            moveTo(card: new)
        }
        .onChange(of: cardIds) { _, _ in idsChangedAt = Date() }
        .onChange(of: live.updated) { _, u in if u != nil { warmedUp = true } }
        // (0.43.5) the way you picked (a tap: not a swipe), fitted between Plan's panels; again once they've settled
        // (0.54.23, field: an empty sheet, a jump, a second jump as the cards came in) framed once, when the route is
        // known and Plan's panels have settled (`MapCameraPolicy`); again only for an option picked by hand
        .onChange(of: plan.pickedId) { _, id in
            if id == nil { camFramed = false }          // (a new question: its route is framed when it's known)
            if !planOpen && searchOpen { showRouteIfHidden() }
        }
        .onChange(of: plan.picked) { _, p in
            if planOpen, p != nil { planFrame(.pickChanged) }
        }
        .task(id: planFitKey) {
            guard planOpen, plan.pickedId != nil, !camFramed else { return }
            try? await Task.sleep(nanoseconds: UInt64(MapCameraPolicy.insetDebounce * 1_000_000_000))
            guard !Task.isCancelled else { return }
            planFrame(.routeArrived)
        }
        .onChange(of: searchOpen) { _, open in if !open { searchClosed() } }
        .onChange(of: goStore.isOpen) { _, open in if open { planOpen = false; dayOpen = false; weekOpen = false } }
        // (0.27) "Take this trip" from a friend: Plan, filled in
        .onChange(of: friends.planRequest) { _, r in
            guard let r else { return }
            friends.planRequest = nil
            if tabs.tab != .trips { tabs.open(.trips) }        // (0.46.0) from the Friends tab: Plan on Trips
            var when: PlanCompare.When = .now
            if let by = r.arriveBy, by > Date().addingTimeInterval(10 * 60) { when = .arrive(by) }
            openPlan(to: .place(r.to, name: r.name), when: when)
        }
    }

    var body: some View {
        homeLoops
        .sheet(item: $tapped) { DepartureDetailSheet(tap: $0).tripDockInset().presentationDetents([.medium, .large]) }
        .sheet(item: $stopTap) { s in
            MapStopSheet(stop: s) { from in planFrom(stop: s, from: from) }
                .tripDockInset()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $vehicleTap) { v in
            LiveBusSheet(target: v.target, onIt: onIt(v), me: riding(v.target.tripId))
                .tripDockInset()
                .presentationDetents([.large])
        }
        .sheet(item: $wakeAt) { WakeAtStopNew(preset: $0).tripDockInset() }
        .onChange(of: camera) { _, c in
            // MapKit says a hand moved it
            if c.positionedByUser { handGesture() }
            // (0.53.0) panning the map: the card steps down to its one-line pill, for more map (solid, never see-through)
            if c.positionedByUser && dockSlot == nil && sheetState.detent != .collapsed {
                withAnimation(DS.move) { sheetState = AroundSheet.State(detent: .collapsed, restore: sheetState.detent) }
            }
        }
        // the live vehicles: every 15 s while the home is on screen, the app in front and the setting on
        // (0.52.5) what the dock's "On the 306 now?" reads: the vehicles around you, every 5 s while they're drawn
        .task(id: showVehicles && visible && warmedUp) {
            while !Task.isCancelled && showVehicles && visible && warmedUp {
                publishNearby()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
        .task(id: showVehicles && visible && warmedUp) {
            guard showVehicles else { vehicles.clear(); return }
            while !Task.isCancelled && visible && warmedUp {
                await vehicles.refresh(region, gate: vehicleGate)
                try? await Task.sleep(nanoseconds: UInt64(VehiclePick.interval * 1_000_000_000))
            }
        }
        .onAppear {
            shown = true
            if following && lastCamera == nil { followSince = Date() }      // (0.52.3) its first fly to you starts now
            followIfRiding()
            mapStops.hold(until: Date().addingTimeInterval(3))
            if live.updated != nil { warmedUp = true }
        }
        .task {
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            warmedUp = true
        }
        .onDisappear { shown = false; mapStops.pause() }
        .onChange(of: scene) { _, s in
            if s != .active { mapStops.pause() } else if let r = region { mapStops.cameraStopped(r, visible: visible) }
            if s == .active { travelLog.refreshSeasonal() }
            // (0.52.3) back after a long gap: the map on you again (`HomeFollow.atStart`)
            if s == .background { Self.awaySince = Date() }
            if s == .active, let a = Self.awaySince {
                Self.awaySince = nil
                if HomeFollow.atStart(allowed: !trip.locationDenied, cold: false, awayFor: Date().timeIntervalSince(a),
                                      wasFollowing: following, riding: false) { resumeFollowing() }
            }
        }
        // (0.52.3) a ride or a docked trip: the map follows you
        .onChange(of: ridingNow) { _, _ in followIfRiding() }
        .onAppear { travelLog.refreshSeasonal(); TravelNotes.shared.homeFix = near.position; Task { await TravelNotes.shared.tick() } }
        // (0.53.0) one position for the map, the stops around you and the last way home
        .onChange(of: near.position) { old, p in
            TravelNotes.shared.homeFix = p
            guard let p, let o = old, p.distance(from: o) > 1000 else { return }
            Task { await TravelNotes.shared.tick() }
        }
        .onAppear { takeAction() }
        .onChange(of: actions.pending) { _, _ in takeAction() }
        .onAppear { wearAsked() }
        .onChange(of: wear.ask) { _, _ in wearAsked() }
        // (0.52.x) a ride or a docked trip came or went: What to wear's Now (the weather chip shows it)
        .task(id: wearNowKey) { await wear.refresh() }
        // (0.46.0) the tabs: back on Trips, what was asked of it while another tab was in front; Trips tapped again
        // goes back to its top (Plan, search and the sheets closed); What to wear's Plan from the You tab
        .onChange(of: tabs.tab) { _, t in if t == .trips { takeAction(); wearAsked() } }
        .onChange(of: tabs.toTop[.trips] ?? 0) { _, _ in toTop() }
        .onChange(of: tabs.planAsk) { _, _ in openPlan(to: nil, when: .now) }
        .sheet(item: $sheet) { s in
            switch s {
            case .settings:
                // (0.32.1: topics with a search)
                SettingsHub(tryDemo: {
                    Task { @MainActor in try? await Task.sleep(nanoseconds: 500_000_000); sheet = .demo }
                }).tripDockInset().presentationDetents([.large])
            case .demo: DemoSheetNew().presentationDetents([.large])
            case .year: NavigationStack { TravelYearScreen(done: { sheet = nil }) }.tripDockInset().presentationDetents([.large])
            case .weather: WearScreen(planRide: { openPlan(to: nil, when: .now) }).tripDockInset().presentationDetents([.large])
            case .addPlace:
                PlaceSearchSheet(title: "Add a place") { hit in places.add(name: Fmt.place(hit.name), lat: hit.lat, lon: hit.lon, stopIds: hit.stopIds) }
                    .tripDockInset()        // (0.46.0) the dock stays in sight here too
            }
        }
        .animation(DS.quick, value: trip.toast)
    }

    /// (0.37) The widget's tap (a stop's sheet) and Siri's Wake me at a stop (its screen, to confirm): over the home,
    /// once what's open on it is closed.
    private func takeAction() {
        guard let a = actions.current else { return }
        let stop: StopBoardCore.Stop
        let wake: Bool
        switch a {
        case .showStop(let s): stop = s; wake = false
        case .wake(let s): stop = s; wake = true
        default: return
        }
        // (0.46.0) a stop's sheet opens over the Trips map: that tab first (it takes the action when it's in front)
        if tabs.tab != .trips { tabs.open(.trips); return }
        actions.done()
        if wake && trip.phase != .idle { return }
        let busy = sheet != nil || tapped != nil || stopTap != nil || vehicleTap != nil || wakeAt != nil || dayOpen
        sheet = nil; tapped = nil; stopTap = nil; vehicleTap = nil; vehicleCard = nil; wakeAt = nil; dayOpen = false
        let tappedStop = Transit.NearStop(id: stop.id, name: stop.name, lat: stop.lat, lon: stop.lon, rail: stop.rail, meters: 0)
        Task { @MainActor in
            if busy { try? await Task.sleep(nanoseconds: 600_000_000) }
            if wake { wakeAt = WakeTarget(place: MapStopSheet.place(tappedStop), rail: stop.rail) } else { stopTap = tappedStop }
        }
    }

    /// What to wear asked for (its notification): its sheet over the Trips tab.
    private func wearAsked() {
        guard wear.ask else { return }
        if tabs.tab != .trips { tabs.open(.trips); return }
        wear.ask = false
        sheet = .weather
    }

    /// (0.46.0) Trips tapped while it's in front: the map with nothing over it.
    private func toTop() {
        sheet = nil; tapped = nil; stopTap = nil; vehicleTap = nil; vehicleCard = nil; wakeAt = nil; dayOpen = false; weekOpen = false
        searchOpen = false
        if planOpen { closePlan() }
    }

    /// (0.35) In December (or after a year of rides): Your year in travel, while no trip runs. (0.36) Above it, works
    /// on your route today or tomorrow, and in the evening away from home the last way home.
    @ViewBuilder private var yearBanner: some View {
        if trip.phase == .idle {
            TravelNotesBanner()
                .transition(.opacity)
        }
        if trip.phase == .idle, let y = travelLog.seasonalYear {
            // (0.51.0, overhaul 3.5) Your year is a page of the You tab: the card opens it there
            TravelYearBanner(year: y) { TabStore.shared.openYou("year") }
                .transition(.opacity)
        }
        // (0.54.10) a newer version: calm, closed with ×, in the cards (never a pop-up)
        if trip.phase == .idle { UpdateBanner() }
    }

    // MARK: map

    private var map: some View {
        let drawn: (stops: [Transit.NearStop], names: Bool) = region.map { mapStops.drawn(in: $0) } ?? (stops: [], names: false)
        let showV = VehiclePick.shows(vehicleGate) && region != nil && !planOpen
        // (0.54.15) the trip in the dock: its vehicle followed and drawn at any zoom, off the screen too (its stop's pin
        // said "No live position" for a bus 12 minutes away, outside the box drawn)
        let followV = !planOpen && region != nil && VehiclePick.followsFocus(vehicleGate, docked: dockRide != nil)
        let focusOnly = followV && !showV
        // (0.53.0) Plan: the picked way in its legs' colours, walks dotted; search: the way as one line, as before
        let legs: [PlanTripModel.RouteLeg] = planOpen ? plan.routeLegs(plan.pickedId, here: near.position) : []
        let route = !planOpen && searchOpen && plan.to != nil ? plan.route(plan.pickedId) : []
        let hits: [Transit.StopHit] = searchOpen && plan.to == nil ? searchHits : []
        let focus: (tripId: String, stop: CLLocationCoordinate2D?)? = waitingFor
        let fl: FriendsOnMap.Layer = friendsLayer
        // (the vehicles slide along their road every 2 s while there are any; else the map is redrawn only when it changes)
        let tick: Bool = (showV && !vehicles.segs.isEmpty) || (followV && focus != nil)
        // (power P3, 2.8, ios-ui-L9) every 2 s as before; every 4 s in Low Power Mode (`MapPace.home`)
        return TimelineView(.periodic(from: .now, by: MapPace.home(moving: tick, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled))) { tl in
            let moving: [LiveVehiclesModel.Moving] = followV ? region.map { vehicles.moving(at: tl.date, in: $0, focus: focus, focusOnly: focusOnly) } ?? [] : []
            Map(position: $camera) {
                UserAnnotation()
                ForEach(drawn.stops) { s in
                    Annotation(Fmt.place(s.name), coordinate: CLLocationCoordinate2D(latitude: s.lat, longitude: s.lon), anchor: s.rail ? .top : .center) {
                        MapStopMark(stop: s, names: drawn.names, tap: { tapStop(s) },
                                    wake: trip.phase == .idle ? { tapStop(s, wake: true) } : nil,
                                    planTo: { planFrom(stop: s, from: false) })
                    }
                    .annotationTitles(.hidden)
                }
                if route.count > 1 {
                    MapPolyline(coordinates: route)
                        .stroke(DS.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                }
                ForEach(legs) { l in
                    MapPolyline(coordinates: l.coords).stroke(Self.legInk(l.kind), style: Self.legStroke(l.kind))
                }
                ForEach(hits) { h in
                    Annotation(Fmt.place(h.name), coordinate: CLLocationCoordinate2D(latitude: h.lat, longitude: h.lon), anchor: .bottom) {
                        SearchHitMark(hit: h) { pickHit(h) }
                    }
                    .annotationTitles(.hidden)
                }
                // (0.40.3) the one you wait for: its estimate, faintly, when well ahead of where it really is
                ForEach(moving) { v in
                    if let g = v.ghost {
                        Annotation("", coordinate: g, anchor: .center) {
                            GhostDot(color: DS.mode(train: v.isTrain, mode: v.shownMode, line: v.line))
                        }
                        .annotationTitles(.hidden)
                    }
                }
                ForEach(moving) { v in
                    Annotation(v.line, coordinate: shownAt(v), anchor: .center) {
                        VehicleMark(v: v, tap: { tapVehicle(v) }, onIt: markOnIt(v))
                    }
                    .annotationTitles(.hidden)
                }
                // (0.52.4) the trip in the dock: the walk to its stop, and its stop ("No live position" while its
                // vehicle isn't drawn); its vehicle is the one above (`waitingFor`)
                if let w = dockWalk.route, dockShows.walk {
                    MapPolyline(w.polyline).stroke(DS.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round, dash: [0.5, 10]))
                }
                if let r = dockRide, let st = dockStop, dockShows.stop {
                    Annotation("", coordinate: st, anchor: .bottom) {
                        DockStopPin(ride: r, reason: dockReason(r, moving: moving, now: tl.date))
                    }
                    .annotationTitles(.hidden)
                }
                // (0.40.2) Friends open over this map: their routes, where one friend got on and gets off, their faces
                ForEach(fl.pins) { p in
                    if p.route.count >= 2 {
                        MapPolyline(coordinates: p.route.map(FriendsLiveMap.coord))
                            .stroke(p.ring.opacity(p.stale ? 0.5 : 0.9), lineWidth: 5)
                    }
                }
                ForEach(fl.stops) { st in
                    Marker(st.name, systemImage: st.id == "to" ? "flag.fill" : "circle.fill", coordinate: FriendsLiveMap.coord(st.point))
                        .tint(st.id == "to" ? DS.accent : DS.legQuiet)
                }
                ForEach(fl.pins) { p in
                    Annotation(p.name, coordinate: FriendsLiveMap.coord(p.point), anchor: .center) {
                        FriendFace(pin: p, tap: { friendsMap.tapped = p.id })
                    }
                    .annotationTitles(.hidden)
                }
            }
            .mapStyle(mapStyle.style)
            .mapControls { MapCompass() }
            .onMapCameraChange(frequency: .onEnd) { ctx in cameraEnded(ctx) }
            // (0.54.16) follow-me, recenter and framing centre in the part the search, chips, cards, dock and tab bar
            // leave free (`MapCenter`), moving with them as they come and go
            // (0.54.23) applied once they settle (`MapCameraPolicy.insetDebounce`), eased only while it follows you: a
            // free map never moves because the cards, the dock or the chips came or went
            .safeAreaPadding(.top, CGFloat(appliedInsets.top))
            .safeAreaPadding(.bottom, CGFloat(appliedInsets.bottom))
            .animation(following ? DS.move : nil, value: appliedInsets)
        }
        .task(id: freeInsets) {
            guard freeInsets != appliedInsets else { return }
            // (the first ones, and none under Plan, search or Friends, which frame the map themselves: at once)
            if appliedInsets == .zero || freeInsets == .zero { appliedInsets = freeInsets; return }
            try? await Task.sleep(nanoseconds: UInt64(MapCameraPolicy.insetDebounce * 1_000_000_000))
            guard !Task.isCancelled else { return }
            let d = MapCameraPolicy.decide(.init(mode: following ? .following : .home, event: .insetChanged))
            if d.action != .none { logCamera("insets", "changed", d.action) }
            appliedInsets = freeInsets
        }
        // their GPS positions while they're drawn (0.20.2); NS's too while the one you wait for or ride is a train (0.40.3)
        .realPositions(followV && !feedsSkip, trains: followV && trainDrawn && !feedsSkip)
        // (0.40.3) the one you wait for, by its whole trip (0.54.15: the dock's at any zoom)
        .task(id: followV ? focus?.tripId : nil) { await vehicles.follow(followV ? focus?.tripId : nil) }
        // (0.52.4) the walk to the dock trip's stop, while the sheet shows it
        .task(id: dockWalkKey) { await dockWalk.update(from: dockShows.walk ? near.position : nil, to: dockShows.walk ? dockStop : nil) }
        .onChange(of: dockSheet.detent) { _, d in dockMoved(d) }
    }

    /// (0.54.16) Why the dock trip's vehicle has no live position (nil: drawn by its own GPS), logged when it changes.
    private func dockReason(_ r: Ride, moving: [LiveVehiclesModel.Moving], now: Date) -> String? {
        let live: Bool = moving.contains { $0.id == r.tripId && $0.gpsAt != nil }
        let store: RealPositionsStore = RealPositionsStore.shared
        let first: Date? = vehicles.firstDeparture(r.tripId)
        // (0.54.22) it starts at your stop: by its whole trip, else its first departure is the one you take here
        var here: Bool = vehicles.startsAt(r.tripId, stop: dockStop)
        if !here, let f = first { here = abs(f.timeIntervalSince(r.departure)) < 60 }
        let why: LiveReason? = live ? nil : store.liveReason(for: r.tripId, isTrain: r.isTrain, firstDeparture: first, startsHere: here,
                                                             stops: r.liveStops, now: now)
        store.noteReason(why, tripId: r.tripId, line: r.line, isTrain: r.isTrain)
        return why?.text(train: r.isTrain)
    }

    /// (0.54.16) The insets that leave the free part of the map (`MapCenter`): not under Plan, search or Friends (they
    /// frame the map themselves, `PlanMapFit`).
    private var freeInsets: MapCenter.Insets {
        guard !planOpen, !searchOpen, !friends.showing, mapFrame.height > 1 else { return .zero }
        let safeTop: Double? = safeFrame.height > 1 ? Double(safeFrame.minY) : nil
        let safeBottom: Double? = safeFrame.height > 1 ? Double(safeFrame.maxY) : nil
        let tops: [Double] = [safeTop, topCoverY.map { Double($0) }].compactMap { $0 }
        let bottoms: [Double] = [safeBottom, bottomCoverY.map { Double($0) }, cardCoverY.map { Double($0) }].compactMap { $0 }
        return MapCenter.insets(mapTop: Double(mapFrame.minY), mapBottom: Double(mapFrame.maxY), topCover: tops.max(), bottomCover: bottoms.min())
    }

    private var dockShows: DockSheet.Shows { DockSheet.map(dockSlot == nil ? .dock : dockSheet.detent) }

    /// When the walk is asked again: the stop, the height, and every 50 m or so you move.
    private var dockWalkKey: String {
        guard dockShows.walk, let s = dockStop, let p = near.position else { return "" }
        return "\(s.latitude),\(s.longitude)|\(Int(p.coordinate.latitude * 2000)),\(Int(p.coordinate.longitude * 2000))"
    }

    /// (0.52.4) The dock opened in place: the map frames you, the stop and its vehicle in the part left free above it
    /// (`DockSheet.map`); back to the dock, the map as it was before (following you if it was).
    private func dockMoved(_ d: DockSheet.Detent) {
        if DockSheet.map(d).frame {
            if dockReturn == nil { dockReturn = restoring ?? PlanReturn(following: following, camera: lastCamera); camGestured = false }
            frameDock()
        } else if d == .dock, let back = dockReturn {
            dockReturn = nil
            goBack(back, who: "dock")
        }
    }

    private func frameDock() {
        var pts: [CLLocationCoordinate2D] = []
        if let p = near.position { pts.append(p.coordinate) }
        if let s = dockStop { pts.append(s) }
        if let id = dockRide?.tripId, let r = region, let v = vehicles.moving(at: Date(), in: r, focus: waitingFor).first(where: { $0.id == id }) {
            pts.append(v.coordinate)
        }
        guard !pts.isEmpty else { return }
        let la = pts.map(\.latitude), lo = pts.map(\.longitude)
        let span = max(0.004, (la.max()! - la.min()!) * 1.5)
        let spanLon = max(0.004, (lo.max()! - lo.min()!) * 1.5)
        // (0.54.16) the sheet's and tab bar's part is the map's safe area now (`freeInsets`): framed in the part above it
        let total = span * 1.4
        let mid = CLLocationCoordinate2D(latitude: (la.max()! + la.min()!) / 2, longitude: (lo.max()! + lo.min()!) / 2)
        // (0.54.23) a hand on the map since: it stays where the hand left it
        guard !camGestured else { logCamera("dock", "frame", .none); return }
        stopHandOver()
        setFollowing(false)
        logCamera("dock", "frame", .frame)
        withAnimation(DS.move) { camera = .region(MKCoordinateRegion(center: mid, span: MKCoordinateSpan(latitudeDelta: total, longitudeDelta: spanLon * 1.2))) }
    }

    /// The bus you're waiting for (0.40.1): your next trip's first ride while no trip runs, and its stop (when known),
    /// drawn where its GPS and its live times together put it (`GPSPlacer.fused`).
    /// (0.57.0) The one you wait for is German, at a German stop (`LiveNeed.skipFeeds`): OVapi's and NS's feeds have
    /// nothing of it. Nothing waited for: as before.
    private var feedsSkip: Bool {
        guard let w = waitingFor else { return false }
        let at: GeoPoint? = w.stop.map { GeoPoint(lat: $0.latitude, lon: $0.longitude) }
        let st: [LiveNeed.Stop] = at.map { [LiveNeed.at(lat: $0.lat, lon: $0.lon)] } ?? []
        return LiveNeed.skipFeeds(place: at, trips: [LiveNeed.Trip(tripId: w.tripId, stops: st)])
    }

    private var waitingFor: (tripId: String, stop: CLLocationCoordinate2D?)? {
        // (0.52.4) the trip in the dock first: the one it watches is the one drawn
        if let d = dockRide {
            var at: CLLocationCoordinate2D? = nil
            if let a = d.fromLat, let o = d.fromLon { at = CLLocationCoordinate2D(latitude: a, longitude: o) }
            return (tripId: d.tripId, stop: at)
        }
        guard trip.phase == .idle, let r = live.next.first?.first else { return nil }
        var stop: CLLocationCoordinate2D? = nil
        if let a = r.fromLat, let o = r.fromLon { stop = CLLocationCoordinate2D(latitude: a, longitude: o) }
        return (tripId: r.tripId, stop: stop)
    }

    /// (0.52.4) The first ride of the trip in the dock (watched, not yet on it), while no ride runs.
    private var dockRide: Ride? {
        guard trip.phase == .idle, goStore.isOpen, goStore.docked, !goStore.arrived, let r = goStore.best?.first, r.fromId != "onboard" else { return nil }
        return r
    }

    /// (0.52.4) Its stop, when known.
    private var dockStop: CLLocationCoordinate2D? {
        guard let r = dockRide, let a = r.fromLat, let o = r.fromLon else { return nil }
        return CLLocationCoordinate2D(latitude: a, longitude: o)
    }

    /// (0.40.3) The one you wait for, or the one you ride, is a train: NS's positions are fetched for it.
    private var trainDrawn: Bool {
        if trip.phase != .idle { return trip.vehicle?.isTrain ?? false }
        if let d = dockRide { return d.isTrain }        // (0.54.15) the dock's is the one followed
        return live.next.first?.first.isTrain ?? false
    }

    /// (0.40.3) Your phone's fix while you ride the one tapped: its live sheet draws it where you are.
    private func riding(_ tripId: String) -> (@MainActor () -> CLLocation?)? {
        guard trip.phase != .idle, trip.vehicle?.tripId == tripId else { return nil }
        return { trip.lastFix ?? near.position }
    }

    /// May the live vehicles be asked for and drawn now (`VehiclePick`).
    private var vehicleGate: VehiclePick.Gate {
        LiveVehiclesModel.gate(enabled: showVehicles, visible: visible && warmedUp, active: scene == .active, region: region)
    }

    // MARK: top

    /// (0.53.0) The search bar: neutral, never green, the most solid and raised thing at the top (surface2 in the dark,
    /// white in the light, a hairline and a soft shadow); the accent only as the caret once you type.
    private var searchRow: some View {
        HStack(spacing: 0) {
            Button { openSearch() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.body.weight(.semibold)).foregroundStyle(DS.secondary)
                    Text("Where to?").font(DS.body).foregroundStyle(DS.secondary)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 16)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Where to?")
            .accessibilityHint("Search a place and plan a trip")
            // (0.46.0) Settings is the You tab: no gear here
        }
        .padding(.trailing, 16)
        .background(scheme == .dark ? DS.surface2 : DS.surface, in: RoundedRectangle(cornerRadius: DS.fieldRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.fieldRadius, style: .continuous).stroke(DS.divider, lineWidth: 1))
        .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.14), radius: 10, y: 3)
    }

    /// (0.53.0) Your places as chips, in the order you'd want them now (`ChipOrder`): neutral, the ETA on every chip in
    /// the accent text colour; only the place you picked is filled. The place you're at isn't there.
    private var chipsRow: some View {
        let ordered: [SavedPlace] = ChipOrder.ordered(places.chips, here: near.position)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // a place you picked that isn't one of yours (searched in Plan): first, as where you're going
                if let c = live.custom, !places.chips.contains(where: { isCustom($0) }) { pickedChip(c) }
                ForEach(ordered) { p in placeChip(p) }
                // (0.49.0, overhaul 3.3) every stop you could walk to, with when you'd be there: the open trip on its stops
                if trip.phase == .idle && !live.onTheMove { stopsChip }
                Button { sheet = .addPlace } label: {
                    Image(systemName: "plus").font(.subheadline.weight(.bold)).foregroundStyle(DS.secondary)
                        .frame(width: 44, height: 44)
                        .background { NeutralChipBack(shape: Circle()) }
                }
                .buttonStyle(DSPressStyle())
                .accessibilityLabel("Add a place")
            }
            .padding(.vertical, 6).padding(.horizontal, 2)
        }
        // only as tall as the chips: a sideways ScrollView otherwise takes the free height and swallows map drags
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, -2)
        .padding(.vertical, -6)
    }

    private func placeChip(_ p: SavedPlace) -> some View {
        let picked: Bool = isCustom(p)
        let mins: Int? = chipMinutes(p) ?? etas.eta(p.id)
        let eta: String? = HomeSearchCore.eta(mins)
        return Button { openPlan(to: p) } label: {
            HStack(spacing: 6) {
                Image(systemName: p.symbol).font(.subheadline.weight(.semibold))
                    .foregroundStyle(picked ? DS.onAccent : DS.accentText)
                Text(p.name).font(DS.subStrong).foregroundStyle(picked ? DS.onAccent : DS.text).lineLimit(1)
                if let eta {
                    Text("· \(eta)").font(DS.subStrong).monospacedDigit().foregroundStyle(picked ? DS.onAccent : DS.accentText).lineLimit(1)
                }
            }
            .padding(.horizontal, 14).frame(minHeight: 40)
            .background {
                if picked { Capsule().fill(DS.accent) } else { NeutralChipBack(shape: Capsule()) }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HomeSearchCore.chipSpoken(p.name, minutes: mins, selected: picked))
        .accessibilityHint("Plan a trip there")
        .accessibilityAddTraits(picked ? [.isButton, .isSelected] : .isButton)
    }

    /// (0.49.0) "Stops around you": the trip to where you're going, open on its stops (the one you have, when there is
    /// one). Only looked at until you take one: swiped down, nothing is left in the dock.
    private var stopsChip: some View {
        Button { openStops() } label: {
            HStack(spacing: 6) {
                Image(systemName: "mappin.and.ellipse").font(.subheadline.weight(.semibold)).foregroundStyle(DS.accentText)
                Text("Stops around you").font(DS.subStrong).foregroundStyle(DS.text).lineLimit(1)
            }
            .padding(.horizontal, 14).frame(minHeight: 40)
            .background { NeutralChipBack(shape: Capsule()) }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPressStyle())
        .accessibilityLabel("Stops around you")
        .accessibilityHint("Every stop you could walk to, with when you’d be there from each")
    }

    private func openStops() {
        guard trip.phase == .idle else { return }
        OpenTripAsk.shared.askStops()
        if goStore.isOpen {
            withAnimation(.easeInOut(duration: 0.35)) { goStore.expand() }
        } else {
            HomeActions.openStops(live: live, trip: trip, goStore: goStore, near: near)
        }
    }

    /// The travel time now, for the place you're going to (today's trips there; nothing is asked for the chips).
    private func chipMinutes(_ p: SavedPlace) -> Int? {
        guard places.place(p).key == live.destination(trip.direction).key || isCustom(p) else { return nil }
        return destMinutes
    }
    private var destMinutes: Int? {
        guard live.nextAsOf == nil, !live.onTheMove else { return nil }
        return PlacesLogic.minutesNow(arrival: live.next.first?.end, now: Date())
    }
    /// One of your places is where you picked to go (`LiveStore.custom`).
    private func isCustom(_ p: SavedPlace) -> Bool {
        guard let c = live.custom else { return false }
        return abs(c.lat - p.lat) < 1e-6 && abs(c.lon - p.lon) < 1e-6
    }

    /// Where you picked to go (0.20.2: a place searched in Plan), as the lead chip with its travel time: tap for Plan.
    private func pickedChip(_ c: Destination) -> some View {
        let mins = destMinutes
        return Button { openPlan(to: .place(c.place), when: .now) } label: {
            HStack(spacing: 6) {
                Image(systemName: "mappin").font(.subheadline.weight(.semibold)).foregroundStyle(DS.onAccent)
                Text(HomeSearchCore.chipLabel(c.short, minutes: mins)).font(DS.subStrong).monospacedDigit()
                    .foregroundStyle(DS.onAccent).lineLimit(1)
            }
            .padding(.horizontal, 14).frame(minHeight: 40)
            .background(DS.accent, in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPressStyle())
        .accessibilityLabel("Where you’re going: " + HomeSearchCore.chipSpoken(c.short, minutes: mins, selected: true))
        .accessibilityAddTraits(.isSelected)
        .accessibilityHint("Plan a trip there")
    }

    private var rightColumn: some View {
        VStack(alignment: .trailing, spacing: 8) {
            weatherChip()
            followButton
            // (0.46.0) Your week is on the You tab, Friends is its own tab: their round buttons went
        }
    }

    /// (0.52.x) What What to wear's Now hangs on: the ride and the trip in the dock.
    private var wearNowKey: String {
        let phase: String = trip.phase == .idle ? "idle" : (trip.phase == .finished ? "done" : "ride")
        return "\(phase)|\(trip.route?.id ?? "-")|\(goStore.isOpen && goStore.docked ? goStore.best?.id ?? "-" : "-")"
    }

    /// `inline`: inside the search field (Next trip first), without its own shadow. (0.52.x) With a trip now (a ride, the
    /// dock, a planned one within 2 h), its weather when you leave; else the next ride's, as before.
    private func weatherChip(inline: Bool = false) -> some View {
        Button { sheet = .weather } label: {
            HStack(spacing: 4) {
                if let n = wear.nowShown {
                    Image(systemName: n.skyIcon).symbolRenderingMode(.multicolor).font(.subheadline)
                    Text(n.temp).font(DS.subStrong).monospacedDigit().foregroundStyle(DS.text)
                } else if let s = outfit.plan?.start {
                    Image(systemName: s.w.symbol).symbolRenderingMode(.multicolor).font(.subheadline)
                    Text("\(Int(s.w.temp.rounded()))°").font(DS.subStrong).monospacedDigit().foregroundStyle(DS.text)
                } else {
                    Image(systemName: "cloud.sun").font(.subheadline).foregroundStyle(DS.secondary)
                    if outfit.loading { ProgressView().controlSize(.mini) }
                }
            }
            .padding(.horizontal, 12).frame(minWidth: 44, minHeight: 36)
            .background(inline ? DS.surface3 : DS.surface.opacity(0.96), in: Capsule())
            .shadow(color: .black.opacity(inline ? 0 : 0.14), radius: 8, y: 2)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPressStyle())
        .accessibilityLabel(wear.nowShown.map { "Weather now: \($0.temp). What to wear" }
            ?? outfit.plan?.start.map { "Weather: \(Int($0.w.temp.rounded())) degrees. What to wear" } ?? "Weather and what to wear")
    }

    /// Follow me: on, the map keeps you in the middle; tapped again (or the map moved by hand), it stays where it is.
    private var followButton: some View {
        let on = (following || restoring?.following == true) && !trip.locationDenied
        return Button {
            if on {
                stopHandOver()
                setFollowing(false)
                if let c = lastCamera { camera = .camera(c) }       // (stays where it is, no longer tracking you)
            } else {
                // (0.54.23) recenter: on you at street zoom (from a map left over Brabant it stayed over Brabant)
                let d = MapCameraPolicy.decide(.init(mode: .home, event: .recenter, gestured: camGestured))
                camGestured = d.gestured
                logCamera("you", "recenter", d.action)
                followAtStreet(lastCamera?.distance)
            }
        } label: {
            Image(systemName: on ? "location.fill" : "location")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(on ? DS.accentText : DS.secondary)
                .frame(width: 48, height: 48)
                .background(DS.surface, in: Circle())
                .dsFloat()
        }
        .buttonStyle(DSPressStyle())
        .accessibilityLabel(on ? "Following your location" : "Follow my location")
        .accessibilityHint(on ? "Tap to stop following, so you can move the map" : "Tap to keep the map on you")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: follow me, a free map, and taps

    private func setFollowing(_ on: Bool) {
        following = on
        Self.keptFollowing = on
        if on { followSince = Date(); followSpan = nil; followLocked = false; followReached = false }
    }

    /// (0.52.3) Follow you again (a long gap, a ride), unless Plan, search or Friends have the map, or it already does.
    private func resumeFollowing() {
        guard !following, !planOpen, !searchOpen, !friends.showing else { return }
        logCamera("home", "follow again", .follow)
        setFollowing(true)
        withAnimation(DS.move) { camera = .userLocation(followsHeading: false, fallback: camera) }
    }

    // MARK: (0.54.23) the camera's one rule (`MapCameraPolicy`): who moves it, and why (logged, throttled)

    private func logCamera(_ who: String, _ why: String, _ a: MapCameraPolicy.Action) {
        let key: String = "\(who)|\(why)|\(a.rawValue)"
        let now: Double = Date().timeIntervalSince1970
        guard MapCameraPolicy.logDue(key: key, lastKey: Self.camLog?.key, lastAt: Self.camLog?.at, now: now) else { return }
        Self.camLog = (key: key, at: now)
        FieldLog.shared.add(.match, MapCameraPolicy.logLine(who: who, why: why, action: a))
    }

    /// A hand moved the map: following stops, and results or a plan no longer frame by themselves (until a pick or
    /// recenter); a way back under way stops where the hand took it.
    private func handGesture() {
        let mode: MapCameraPolicy.Mode = following ? .following : (planOpen || searchOpen || dockReturn != nil ? .results : .home)
        let d = MapCameraPolicy.decide(.init(mode: mode, event: .gesture, gestured: camGestured, framed: camFramed))
        if !camGestured || d.action != .none { logCamera("hand", "gesture", d.action) }
        camGestured = d.gestured
        stopHandOver()
        if d.action == .stopFollowing { setFollowing(false) }
    }

    private func stopHandOver() {
        handOver?.cancel()
        handOver = nil
        restoring = nil
    }

    /// Follow you again at street zoom: one fly to you at the zoom you had (within a street's range), then follow-me
    /// takes over at that zoom (MapKit's follow keeps the zoom it finds: from the plan's framing it stayed zoomed out).
    private func followAtStreet(_ previous: Double?) {
        stopHandOver()
        let fixes: [CLLocation] = [near.position, trip.lastFix, Self.locator.location].compactMap { $0 }
        guard !trip.locationDenied, let me = fixes.max(by: { $0.timestamp < $1.timestamp }) else {
            setFollowing(true)
            withAnimation(DS.move) { camera = .userLocation(followsHeading: false, fallback: camera) }
            return
        }
        let to = MapCamera(centerCoordinate: me.coordinate, distance: MapCameraPolicy.streetDistance(previous), heading: 0, pitch: 0)
        restoring = PlanReturn(following: true, camera: to)
        setFollowing(false)
        withAnimation(DS.move) { camera = .camera(to) }
        handOver = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(MapCameraPolicy.handOver * 1_000_000_000))
            guard !Task.isCancelled, restoring != nil else { return }
            restoring = nil
            handOver = nil
            guard !planOpen, !searchOpen, !friends.showing else { return }
            setFollowing(true)
            camera = .userLocation(followsHeading: false, fallback: .camera(to))
        }
    }

    /// Leaving results, a plan, the search's way or the opened dock: the home camera back (`MapCameraPolicy` leave).
    private func goBack(_ back: PlanReturn?, who: String) {
        appliedInsets = freeInsets           // (the home's insets at once, so the way back lands in its free part)
        let d = MapCameraPolicy.decide(.init(mode: .results, event: .leave, gestured: camGestured, framed: camFramed,
                                             hadPrevious: back?.camera != nil, previousFollowing: back?.following ?? following))
        camGestured = d.gestured
        camFramed = d.framed
        logCamera(who, "leave", d.action)
        switch d.action {
        case .followStreet:
            followAtStreet(back?.camera?.distance)
        case .restore:
            guard let c = back?.camera else { return }
            stopHandOver()
            setFollowing(false)
            restoring = back
            withAnimation(DS.move) { camera = .camera(c) }
            handOver = Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(MapCameraPolicy.handOver * 1_000_000_000))
                guard !Task.isCancelled else { return }
                restoring = nil
                handOver = nil
            }
        default:
            break
        }
    }

    /// Results or a plan begin: the home camera saved once (a way back still under way is what's saved).
    private func enterResults(_ who: String) {
        let d = MapCameraPolicy.decide(.init(mode: .home, event: .enter))
        logCamera(who, "enter", d.action)
        planReturn = restoring ?? PlanReturn(following: following, camera: lastCamera)
        stopHandOver()
        camGestured = d.gestured
        camFramed = d.framed
    }

    /// The route of the results: framed once when it's known (`routeArrived`), again only for a pick by hand.
    private func planFrame(_ e: MapCameraPolicy.Event) {
        let d = MapCameraPolicy.decide(.init(mode: .results, event: e, gestured: camGestured, framed: camFramed))
        camGestured = d.gestured
        camFramed = d.framed
        guard d.action == .frame else { return }
        logCamera("plan", e == .pickChanged ? "picked" : "route known", d.action)
        fitRoute()
    }

    /// (0.52.3) While a ride or a docked trip is under way, the home map follows you (`HomeFollow.atStart`).
    private var ridingNow: Bool { trip.phase != .idle || dockSlot != nil }

    private func followIfRiding() {
        guard ridingNow else { return }
        if HomeFollow.atStart(allowed: !trip.locationDenied, cold: false, awayFor: nil, wasFollowing: following, riding: true) {
            resumeFollowing()
        }
    }

    /// The camera stopped: remember it; while following, a move by hand makes the map free (MapKit doesn't always say
    /// so through the camera); the stops and vehicles look at it if it's a usable box (their zoom gating does the rest).
    private func cameraEnded(_ ctx: MapCameraUpdateContext) {
        let r = ctx.region
        lastCamera = ctx.camera
        Self.keptCamera = ctx.camera
        if following {
            // (0.52.3) the map's own first fly to you lasts until it has been on you (a slow first fix, or a start
            // from an old place, no longer looks like a pan: the launch kept following)
            let settling = HomeFollow.settling(since: Date().timeIntervalSince(followSince), reached: followReached)
            let mid = CLLocation(latitude: r.center.latitude, longitude: r.center.longitude)
            // (your newest fix, fresh: less how far you could have gone since and its accuracy, so a fix a little behind
            // you on a bus never looks like a pan)
            let fixes = [near.position, trip.lastFix, Self.locator.location].compactMap { $0 }
            let you = fixes.max(by: { $0.timestamp < $1.timestamp }).flatMap { p -> Double? in
                let age = Date().timeIntervalSince(p.timestamp)
                guard age < 30, p.horizontalAccuracy >= 0, p.horizontalAccuracy < 150 else { return nil }
                return max(0, p.distance(from: mid) - max(0, p.speed) * max(0, age) - p.horizontalAccuracy)
            }
            let view = r.span.latitudeDelta * 111_000
            // (a zoom is judged only once the map has been on you: not MapKit's own first fly to where you are)
            if MapFollow.handMoved(following: true, settling: settling, centreToUser: you, viewMetres: view,
                                   span: r.span.latitudeDelta, baseline: followLocked ? followSpan : nil) {
                logCamera("hand", "moved while following", .stopFollowing)
                camGestured = true
                setFollowing(false)
                camera = .camera(ctx.camera)
            } else if let d = you, d <= max(80, view * 0.2) {
                followReached = true
                followSpan = r.span.latitudeDelta
                if !settling { followLocked = true }
            }
        }
        guard MapTap.usable(centerLat: r.center.latitude, centerLon: r.center.longitude,
                            latDelta: r.span.latitudeDelta, lonDelta: r.span.longitudeDelta) else { region = nil; return }
        region = r
        mapStops.cameraStopped(r, visible: visible)
        Task { await vehicles.refresh(r, gate: vehicleGate) }
    }

    /// Centre the map on something you tapped (above the sheet that opens): following stops.
    private func centre(on c: CLLocationCoordinate2D) {
        logCamera("tap", "centre on it", .frame)
        stopHandOver()
        setFollowing(false)
        let span = MapTap.span(current: region?.span.latitudeDelta)
        let ratio = region.map { min(3, max(0.3, $0.span.longitudeDelta / max(1e-9, $0.span.latitudeDelta))) } ?? 1
        let m = MapTap.centre(item: GeoPoint(lat: c.latitude, lon: c.longitude), latDelta: span)
        withAnimation(DS.move) {
            camera = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: m.lat, longitude: m.lon),
                                                span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span * ratio)))
        }
    }

    /// A stop or station tapped: its departures (or, from VoiceOver's action, Wake me there).
    private func tapStop(_ s: Transit.NearStop, wake: Bool = false) {
        guard !friends.showing else { return }             // (Friends' sheet is up: its own sheet can't open over it)
        centre(on: CLLocationCoordinate2D(latitude: s.lat, longitude: s.lon))
        if wake { wakeAt = WakeTarget(place: MapStopSheet.place(s), rail: s.rail) } else { stopTap = s }
    }

    /// A bus or train tapped: (0.52.5) its small card over the map, with "I'm on this one" when it could be yours
    /// (`BoardAsk.cardStart`); "Where it goes" opens its live sheet as before.
    private func tapVehicle(_ v: LiveVehiclesModel.Moving) {
        guard !friends.showing else { return }
        centre(on: v.coordinate)
        let c = shownAt(v)
        let m: Double? = near.position.map { $0.distance(from: CLLocation(latitude: c.latitude, longitude: c.longitude)) }
        withAnimation(DS.move) {
            vehicleCard = CardTap(target: LiveTrackTarget(tripId: v.id, line: v.line, headsign: "", stopName: "", time: Date(), rail: v.isTrain),
                                  trip: couldBeOn(v), carrying: couldBeCarrying(v), metres: m, nextStop: v.to)
        }
    }

    /// (0.52.5) The tapped one's card: what "I'm on this one" starts, if anything.
    struct CardTap: Identifiable {
        let target: LiveTrackTarget
        let trip: DoorTrip?
        let carrying: Bool
        let metres: Double?
        let nextStop: String
        var id: String { target.tripId }
    }

    private func cardStart(_ c: CardTap) -> (() -> Void)? {
        let docked: String? = goStore.docked && goStore.isOpen ? goStore.best?.first.tripId : nil
        let dockedTrain: Bool = goStore.best?.first.isTrain ?? false
        let firsts: [String] = c.trip.map { [$0.first.tripId] } ?? []
        // the one the home found you on counts as here, whatever its marker says
        let m: Double? = c.carrying ? 0 : c.metres
        let s = BoardAsk.cardStart(tripId: c.target.tripId, isTrain: c.target.rail, idle: trip.phase == .idle, metres: m,
                                   dockedTrip: docked, dockedTrain: dockedTrain, next: firsts, canPlanOnBoard: true)
        let target = c.target
        switch s {
        case .docked:
            guard let t = goStore.best else { return nil }
            // (0.54.3) the bus or train you tapped; (travel S2b, rule 8, dock-12) near only when it is near you (`BoardAsk.near`)
            let nearYou: Bool = BoardAsk.near(metres: m, isTrain: c.target.rail)
            return { goStore.startByHand(t, seen: nearYou) } // TC: hand S2b
        case .next:
            guard let t = c.trip else { return nil }
            return handOn(target) { HomeActions.startOnThisOne(t, live: live, trip: trip) }
        case .onBoard, .dockedPick:
            return handOn(target) {
                HomeActions.startOnBoardByHand(Vehicle(tripId: target.tripId, line: target.line, isTrain: target.rail),
                                               live: live, trip: trip, near: near)
            }
        case .none:
            return nil
        }
    }

    /// (travel S2b fix, SPEC 4.6 rule 8) "I'm on this one" on a vehicle on the map, through the start gate's `byHand` as
    /// the dock's rows: the vehicle is on the map near you (`BoardAsk.cardNear`) and you say you're on it, so it starts at
    /// once (as before: no "Start anyway?" here), and the gate holds it as your pick for the looks that follow (the ride's
    /// detect look takes it when it finds it).
    private func handOn(_ target: LiveTrackTarget, _ start: @escaping () -> Void) -> () -> Void {
        return { if StartLook.byHand(key: target.tripId, line: target.line, isTrain: target.rail, near: true) { start() } }
    }

    private func vehicleCardView(_ c: CardTap) -> some View {
        let start: (() -> Void)? = cardStart(c)
        let line: String = c.target.rail ? Transit.trainLabel(c.target.line) : c.target.line
        var onIt: (() -> Void)? = nil
        if let start {
            onIt = {
                withAnimation(DS.move) { vehicleCard = nil }
                start()
            }
        }
        return VehicleCard(line: line, isTrain: c.target.rail, detail: BoardAsk.cardDetail(metres: c.metres, nextStop: Fmt.place(c.nextStop)),
                           onIt: onIt,
                           more: {
                               vehicleCard = nil
                               vehicleTap = VehicleTap(target: c.target, trip: c.trip, carrying: c.carrying)
                           },
                           close: { withAnimation(DS.move) { vehicleCard = nil } })
    }

    /// (0.52.5) The vehicles around you, for the dock (`DockNearby`): how far each is from you, its next stop, and
    /// whether you move like a bus or train.
    private func publishNearby() {
        guard let r = region, let p = near.position ?? trip.lastFix else { return }
        let ms: [LiveVehiclesModel.Moving] = vehicles.moving(at: Date(), in: r, focus: waitingFor)
        var list: [BoardAsk.Vehicle] = []
        var stops: [String: String] = [:]
        for v in ms {
            let c = shownAt(v)
            let m: Double = p.distance(from: CLLocation(latitude: c.latitude, longitude: c.longitude))
            list.append(BoardAsk.Vehicle(tripId: v.id, line: v.line, isTrain: v.isTrain, headsign: "", metres: m))
            if !v.to.isEmpty { stops[v.id] = v.to }
        }
        let moving: Bool = (live.vehicleMovedAgo ?? .infinity) < OnBoardRules.movedLately
        DockNearby.shared.set(list, stops: stops, moving: moving)
    }

    /// The trip of yours this bus or train starts, if you could be on it (`MapTap.couldBeOn`).
    /// The bus or train you're on is drawn where you are (0.20.5): your GPS, not where the open data or its times put
    /// it (those lag between stops). Only with a fresh fix, and not when they're kilometres apart.
    private func shownAt(_ v: LiveVehiclesModel.Moving) -> CLLocationCoordinate2D {
        let riding = trip.phase != .idle && trip.vehicle?.tripId == v.id
        guard riding || live.onBoard?.vehicle.tripId == v.id,
              let p = riding ? (trip.lastFix ?? near.position) : (near.position ?? trip.lastFix),
              Date().timeIntervalSince(p.timestamp) < 60, p.horizontalAccuracy >= 0, p.horizontalAccuracy <= 100,
              p.distance(from: CLLocation(latitude: v.coordinate.latitude, longitude: v.coordinate.longitude)) < 3000
        else { return v.coordinate }
        return p.coordinate
    }

    private func couldBeOn(_ v: LiveVehiclesModel.Moving) -> DoorTrip? {
        let m = near.position.map { $0.distance(from: CLLocation(latitude: v.coordinate.latitude, longitude: v.coordinate.longitude)) }
        let i = MapTap.couldBeOn(vehicleTrip: v.id, firstRides: live.next.map(\.first.tripId), fresh: live.nextAsOf == nil && !live.onTheMove,
                                 idle: trip.phase == .idle, metresFromYou: m)
        return i.flatMap { live.next[safe: $0] }
    }

    /// Not the first ride of your trips, but it could be carrying you (`MapTap.couldBeCarrying`, 0.26.2): "I'm on this
    /// one" starts the trip from on board.
    private func couldBeCarrying(_ v: LiveVehiclesModel.Moving) -> Bool {
        let p: CLLocation? = near.position ?? trip.lastFix
        let m: Double? = p.map { $0.distance(from: CLLocation(latitude: v.coordinate.latitude, longitude: v.coordinate.longitude)) }
        let moving: Bool = (live.vehicleMovedAgo ?? .infinity) < OnBoardRules.movedLately
        let age: TimeInterval? = p.map { Date().timeIntervalSince($0.timestamp) }
        return MapTap.couldBeCarrying(vehicleTrip: v.id, isTrain: v.isTrain, idle: trip.phase == .idle, onBoardTrip: live.onBoard?.vehicle.tripId,
                                      moving: moving, metresFromYou: m, fixAge: age)
    }

    /// VoiceOver's "I'm on this one" on a vehicle's mark, as its sheet's.
    private func markOnIt(_ v: LiveVehiclesModel.Moving) -> (() -> Void)? {
        let t = couldBeOn(v)
        return onIt(VehicleTap(target: LiveTrackTarget(tripId: v.id, line: v.line, headsign: "", stopName: "", time: Date(), rail: v.isTrain),
                               trip: t, carrying: t == nil && couldBeCarrying(v)))
    }

    /// "I'm on this one" in a tapped vehicle's sheet: one of your trips that starts with it, or (0.26.2) from on board.
    private func onIt(_ v: VehicleTap) -> (() -> Void)? {
        // (travel S2b fix) through the gate's `byHand`, as the card's (`handOn`)
        let target = v.target
        if let t = v.trip { return handOn(target) { HomeActions.startOnThisOne(t, live: live, trip: trip) } }
        guard v.carrying else { return nil }
        return handOn(target) {
            HomeActions.startOnBoardByHand(Vehicle(tripId: target.tripId, line: target.line, isTrain: target.rail),
                                           live: live, trip: trip, near: near)
        }
    }

    /// Plan from or to a stop you tapped (once its sheet has gone).
    private func planFrom(stop s: Transit.NearStop, from: Bool) {
        guard !friends.showing else { return }
        let wasOpen = stopTap != nil
        stopTap = nil
        let e = PlanTripModel.End.place(MapStopSheet.place(s), name: s.rail ? Fmt.place(s.name) : Fmt.stop(s.name))
        Task { @MainActor in
            if wasOpen { try? await Task.sleep(nanoseconds: 450_000_000) }
            weekOpen = false
            rememberForPlan()
            plan.when = .now; plan.clear()
            if from { plan.from = e; plan.to = nil; planFromSearch = true } else { plan.from = .here; plan.to = e; planFromSearch = false }
            withAnimation(DS.quick) { planOpen = true }
        }
    }

    /// Where the map was before Plan, to go back to after.
    private func rememberForPlan() {
        if !planOpen { enterResults("plan") }
    }

    private func toast(_ t: String) -> some View {
        Text(t).font(DS.subStrong).foregroundStyle(DS.text).multilineTextAlignment(.leading)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(DS.surface, in: RoundedRectangle(cornerRadius: DS.fieldRadius, style: .continuous))
            .dsFloat()
            .padding(.horizontal, DS.edge).padding(.top, 6)
            .transition(.move(edge: .top).combined(with: .opacity))
            .onTapGesture { withAnimation { trip.toast = nil } }
            .task(id: t) {
                try? await Task.sleep(nanoseconds: 7_000_000_000)
                if trip.toast == t { withAnimation { trip.toast = nil } }
            }
            .zIndex(3)
    }

    // MARK: the departure cards

    /// Where the cards' departures come from: the live store's boards near you (away from your usual start), your home
    /// board (at home, going to school), or else asked for here.
    private enum CardSource { case near, homeBoard, own }
    private var cardSource: CardSource {
        if live.anywhere && !live.nearStops.isEmpty && !nearStale { return .near }
        if !live.anywhere && trip.direction == .toSchool && !stopsStore.boardStops.isEmpty { return .homeBoard }
        return .own
    }
    private var ownDepartures: Bool { cardSource == .own }
    /// (0.52.3) The live store's stops near you were asked for somewhere else (the nearest further than their box can
    /// hold: the field's "45 min walk"): the cards ask from where you are instead (`NearCardPick.stale`).
    private var nearStale: Bool {
        guard let p = near.position else { return false }
        let nearest: Double? = live.nearStops.map { p.distance(from: CLLocation(latitude: $0.lat, longitude: $0.lon)) }.min()
        return NearCardPick.stale(nearestMetres: nearest)
    }

    /// (0.52.3) The cards: the stops in the home's order, the ones with a departure in the next 90 minutes first
    /// (`NearCardPick`), three at most; as many departures each as the card's height shows.
    private func pickCards(stops: [DepartureGroups.Stop], departures: [DepartureGroups.Departure], now: Date) -> [DepartureGroups.Card] {
        // (0.53.0) the peek is the stop and its next 2; dragged up, more
        let per: Int = sheetState.detent == .large ? AroundSheet.rows(.large) : 2
        let all: [DepartureGroups.Card] = DepartureGroups.cards(stops: stops, departures: departures, now: now, perCard: per, maxCards: 12)
        let keys: [NearCardPick.Stop] = all.map { c in
            NearCardPick.Stop(id: c.id, first: c.departures.first.map { $0.leaves.timeIntervalSince(now) })
        }
        let ids: [String] = NearCardPick.order(keys, max: 3)
        return ids.compactMap { id in all.first { $0.id == id } }
    }
    /// The lists per leg this screen shows (0.20.7): your home board in the cards, else none of them.
    private var panelsShown: LiveStore.PanelNeed {
        cardSource == .homeBoard && !planOpen && !weekOpen ? .board : .none
    }

    private func metres(_ lat: Double, _ lon: Double, fallback: Double?) -> Double? {
        guard let p = near.position else { return fallback }
        return p.distance(from: CLLocation(latitude: lat, longitude: lon))
    }

    private func departure(_ d: BoardDeparture, rail: Bool) -> DepartureGroups.Departure {
        let train = rail || d.train
        return DepartureGroups.Departure(tripId: d.tripId, stopId: d.stopId, line: train ? Transit.trainLabel(d.line) : d.line, headsign: d.headsign,
                                         time: d.time, scheduled: d.scheduled, live: d.live, cancelled: d.cancelled, platform: d.platform,
                                         train: train, stopName: d.stopName, tripShort: d.tripShort)
    }

    /// (0.40) The ghost rules on the cards' departures (`DepartureGroups.cleaned`).
    private func ghostClean(_ deps: [DepartureGroups.Departure], now: Date) -> [DepartureGroups.Departure] {
        DepartureGroups.cleaned(deps, now: now, alsoLive: Set(LiveDelays.shared.seen.values.map(\.line)))
    }

    private var cardData: (cards: [DepartureGroups.Card], loading: Bool, asOf: Date?, note: String?) {
        let now = Date()
        switch cardSource {
        case .near:
            // (loading only until the boards near you have answered once for this question, even with nothing:
            // `panelsUpdated` is set when they're done, from anywhere)
            let stops = live.nearStops.map { DepartureGroups.Stop(id: $0.id, name: $0.name, rail: $0.rail, metres: metres($0.lat, $0.lon, fallback: $0.meters), lat: $0.lat, lon: $0.lon) }
            let rail = Set(live.nearStops.filter(\.rail).map(\.id))
            let deps = ghostClean(live.nearBoard.map { departure($0, rail: rail.contains($0.stopId)) }, now: now)
            return (pickCards(stops: stops, departures: deps, now: now), live.nearBoard.isEmpty && live.panelsUpdated == nil, live.nearAsOf, nil)
        case .homeBoard:
            let stops = stopsStore.boardStops.map { DepartureGroups.Stop(id: $0.id, name: $0.name, rail: false, metres: nil) }
            let deps = ghostClean(live.board.map { departure($0, rail: false) }, now: now)
            return (pickCards(stops: stops, departures: deps, now: now), live.panelsUpdated == nil, live.panelsAsOf, nil)
        case .own:
            let stops = nearDeps.stops.map { DepartureGroups.Stop(id: $0.id, name: $0.name, rail: $0.rail, metres: metres($0.lat, $0.lon, fallback: $0.meters), lat: $0.lat, lon: $0.lon) }
            let rail = Set(nearDeps.stops.filter(\.rail).map(\.id))
            let deps = ghostClean(nearDeps.board.map { departure($0, rail: rail.contains($0.stopId)) }, now: now)
            var note: String?
            if near.position == nil {
                note = trip.locationDenied ? "Turn on location for Haltewekker to see what leaves around you." : "Finding where you are…"
            } else if nearDeps.loaded && stops.isEmpty {
                note = "No stops found around you."
            }
            return (pickCards(stops: stops, departures: deps, now: now), near.position != nil && !nearDeps.loaded, nil, note)
        }
    }

    private var bottomCards: some View {
        let data = cardData
        return DepartureCardsView(cards: data.cards, loading: data.loading, asOf: data.asOf, note: data.note, nudge: nudge, trips: tripsCard,
                                  focused: $focusedCard, tap: { tapped = $0 }, openDay: { openDay() },
                                  detent: sheetState.detent, grabTap: grabTap, grabDrag: { sheetDrag = $0 }, grabEnd: grabEnd,
                                  openStop: openStop, pill: cardPill, pillLive: cardPillLive)
            .padding(.bottom, 8)
    }

    /// (0.53.0) The collapsed card's one line: the nearest stop and its next departure.
    private var cardPill: (stop: String, ride: String, when: String)? {
        guard let c = cardData.cards.first, let d = c.departures.first else { return nil }
        let stop: String = c.stop.rail ? Fmt.place(c.stop.name) : Fmt.stop(c.stop.name)
        return (stop: stop, ride: "\(d.line) \(Fmt.place(d.headsign))", when: DepartureGroups.countdown(d, now: Date(), clock: Fmt.hhmm))
    }
    private var cardPillLive: Bool {
        guard let d = cardData.cards.first?.departures.first else { return false }
        return DepartureRow.tone(d, now: Date()) == .live
    }

    /// (0.52.3) The grabber tapped: the card out of the way, or back (`AroundSheet.tap`).
    private func grabTap() {
        withAnimation(DS.move) { sheetState = AroundSheet.tap(sheetState); sheetDrag = 0 }
    }

    /// (0.52.3) The grabber let go: the height it was dragged to (`AroundSheet.drag`), with a spring.
    private func grabEnd(_ t: CGFloat, _ predicted: CGFloat) {
        withAnimation(DS.move) {
            sheetState = AroundSheet.drag(sheetState, translation: Double(t), predicted: Double(predicted))
            sheetDrag = 0
        }
    }

    /// (0.52.3) A card's stop header tapped: its departures (the stop's sheet), as its mark on the map does.
    private func openStop(_ s: DepartureGroups.Stop) {
        guard let la = s.lat, let lo = s.lon else { return }
        tapStop(Transit.NearStop(id: s.id, name: s.name, lat: la, lon: lo, rail: s.rail, meters: s.metres ?? 0))
    }

    /// The cards' ids as they show (the nudge, the stops, or the empty card, and off the corridor your next trips).
    private var cardIds: [String] {
        let c = cardData.cards.map(\.id)
        return (nudge == nil ? [] : ["nudge"]) + (c.isEmpty ? ["empty"] : c) + (tripsCard == nil ? [] : ["trips"])
    }

    /// Off the corridor (0.24): your next door-to-door trips between Home and School, as the last card, in place of the
    /// corridor's lists of trains and campus buses. Only from your usual start (at home, or at school going home).
    private var tripsCard: AnyView? {
        guard RoleSnapshot.corridor == nil, !live.anywhere, live.custom == nil, trip.phase == .idle else { return nil }
        let toSchool = trip.direction == .toSchool
        return AnyView(HomeTripsCard(trips: live.next, title: toSchool ? "Next to \(placeName(.school))" : "Next home",
                                     loading: live.updated == nil && live.nextError == nil, asOf: live.nextAsOf, note: live.nextError,
                                     open: { HomeActions.openGo(live: live, trip: trip, goStore: goStore, near: near) }))
    }

    /// A swipe to a stop's card moves the map there.
    private func moveTo(card id: String?) {
        guard let id, let s = cardData.cards.first(where: { $0.id == id })?.stop, let la = s.lat, let lo = s.lon else { return }
        setFollowing(false)
        withAnimation(DS.move) {
            camera = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: la, longitude: lo), latitudinalMeters: 900, longitudinalMeters: 900))
        }
    }

    /// When the school trip or a Be there by plan is due (the time `autoGo` opens Fastest trip by itself): one card
    /// with when to leave and Go, before the departures.
    /// Else, going to a place you picked (0.20.2: searched in Plan): its next trip, as Next trip first's big card, with
    /// the chip to pick another place or go back to your schedule.
    private var nudge: AnyView? {
        // (0.26.2) on a bus or train, or with a trip you ended to go on with: that, not a time to leave from elsewhere
        if trip.phase == .idle, nudgeOwnCard(Date()) {
            return AnyView(TimelineView(.periodic(from: .now, by: 15)) { tl in
                NextTripCard(content: heroContent(now: tl.date), now: tl.date, chip: AnyView(destinationChip), start: startHero,
                             otherTimes: heroOtherTimes, plan: { openPlan(to: nil, when: .now) }, notNow: { trip.forgetResumable() }, fromStop: fromStopPick,
                             wear: { sheet = .weather }, lookOff: lookOffAction)
            })
        }
        guard let d = HomeActions.due(trip: trip, planner: planner, now: Date()) else {
            guard live.custom != nil, trip.phase == .idle else { return nil }
            return AnyView(TimelineView(.periodic(from: .now, by: 15)) { tl in
                NextTripCard(content: heroContent(now: tl.date), now: tl.date, chip: AnyView(destinationChip), start: startHero,
                             otherTimes: heroOtherTimes, plan: { openPlan(to: nil, when: .now) }, notNow: { trip.forgetResumable() }, fromStop: fromStopPick,
                             wear: { sheet = .weather }, lookOff: lookOffAction)
            })
        }
        return AnyView(NudgeCard(leave: d.leave, ride: d.trip.first, sub: d.sub) {
            HomeActions.openPlanGo(school: d.school, trip: trip, planner: planner, goStore: goStore, near: near)
        })
    }

    /// Live around you: the big card instead of the nudge while the home found you on board, a trip you ended is
    /// offered to go on with, or the due trip leaves from somewhere you aren't while you move like a bus or train.
    private func nudgeOwnCard(_ now: Date) -> Bool {
        if HomeActions.onBoardTrip(live: live) != nil || resumeOffer(now) != nil { return true }
        if let d = HomeActions.due(trip: trip, planner: planner, now: now) { return leaveHidden(d.trip) }
        return false
    }

    /// What your places call a place (Home and School as you named them).
    private func placeName(_ p: Place) -> String {
        if p.key == Place.home.key { return places.home?.name ?? "Home" }
        if p.key == Place.school.key { return places.school?.name ?? p.short }
        return p.short
    }

    /// The card's trip: a due school or planned trip, else the first of your next trips toward where you're going,
    /// else nothing (`NextTrip.pick`).
    private func heroContent(now: Date) -> NextTripCard.Content {
        // on the bus or train already (0.20.5): when you're there, not a countdown to one you'd still have to catch
        if let ob = live.onBoard, let t = HomeActions.onBoardTrip(live: live) {
            return .onBoard(.init(vehicle: ob.vehicle, trip: t, destName: placeName(live.destination(trip.direction)),
                                  startsSoon: live.onBoardLooks == 1 && HomeActions.mayAutoStart(ob.vehicle)))
        }
        // a trip you ended by hand before its last leg, while you're still on the way (0.26.2): go on with it
        if let r = resumeOffer(now) {
            return .goOn(.init(destName: r.destName, next: r.next.title, from: r.from.short, train: r.next.mode == .train))
        }
        let due = HomeActions.due(trip: trip, planner: planner, now: now)
        let dest = live.destination(trip.direction).key
        // (0.40) the trip you're heading for stays the card's until it has left (`StickyTrips`)
        let liveIndex: Int? = live.onTheMove ? nil : live.shownIndex(at: near.position ?? trip.lastFix, now: now)
        let pick = NextTrip.pick(dest: dest, dueDest: due?.dest.key, schoolDue: due?.school == true, plannedDue: due.map { !$0.school } ?? false,
                                 liveDest: dest, liveIndex: liveIndex, now: now)
        switch pick.source {
        case .school, .planned:
            guard let d = due else { return .empty(note: nil) }
            if leaveHidden(d.trip) { return .empty(note: Self.onTheMoveNote) }
            return .trip(.init(title: d.sub, leave: d.leave, trip: d.trip, destName: placeName(d.dest), asOf: nil, toHome: d.dest.key == Place.home.key))
        case .live:
            guard let i = pick.index, let t = live.next[safe: i] else { return .empty(note: nil) }
            if leaveHidden(t) { return .empty(note: Self.onTheMoveNote) }
            let dest = placeName(live.destination(trip.direction))
            // (0.40) when to leave at your own walking speed, with 2 minutes spare; one that may not run says so.
            // (travel S6b, INV-27, plan-14) the one leave clock: the dock's own for the docked trip (`DockRead.leave`)
            let walk: WalkPlan.Shown = DockRead.walkShown(t)
            let here: String = Fmt.place(t.first.fromStop)
            let lines: Set<String> = Set(live.next.filter { Fmt.place($0.first.fromStop) == here }.map(\.first.line))
            return .trip(.init(title: "", leave: DockRead.leave(t), trip: t, destName: dest, asOf: live.nextAsOf,
                               startTitle: PlanPick.goTitle(time: Fmt.hhmm(t.first.departure), stop: ""),
                               walk: walk, mayNotRun: LiveStore.mayNotRun(t, among: live.next, now: now), lines: lines,
                               toHome: live.destination(trip.direction).key == Place.home.key))
        case .none:
            if live.onTheMove { return .empty(note: Self.onTheMoveNote) }
            if live.updated == nil && live.nextError == nil { return .loading }
            return .empty(note: live.nextError)
        }
    }

    static let onTheMoveNote = "You’re on the move: finding the bus or train you’re on."

    /// (0.43.5) "Keep looking with the screen off" on the card while you're on the move and nothing is found: the
    /// watching, docked at the bottom, going on in the background with its "Looking" Live Activity.
    private var lookOffAction: (() -> Void)? {
        guard live.onTheMove, trip.phase == .idle, goStore.lookingOff == nil else { return nil }
        return {
            if !goStore.isOpen { HomeActions.openGo(live: live, trip: trip, goStore: goStore, near: near, docked: true) }
            else { goStore.dock() }
            goStore.keepLookingOff()
        }
    }

    /// Moving like a bus or train and not at its first stop (0.26.2): no "time to leave" for this trip
    /// (`OnBoardRules.leaveCardHidden`).
    private func leaveHidden(_ t: DoorTrip) -> Bool {
        let f = t.first
        let at: CLLocation? = near.position ?? trip.lastFix
        let m: Double? = f.fromLat.flatMap { la in f.fromLon.flatMap { lo in at?.distance(from: CLLocation(latitude: la, longitude: lo)) } }
        return OnBoardRules.leaveCardHidden(onBoard: live.onBoard != nil, vehicleMovedAgo: live.vehicleMovedAgo, firstStopMetres: m)
    }

    /// The trip you ended by hand, while it's offered to go on with (`TripResume.offer`): moving like a bus or train, or
    /// near its next leg's stop, within half an hour.
    private func resumeOffer(_ now: Date) -> TripManager.Resumable? {
        guard let r = trip.resumable else { return nil }
        let moving: Bool = (live.vehicleMovedAgo ?? .infinity) < OnBoardRules.movedLately
        let at: CLLocation? = near.position ?? trip.lastFix
        let c = r.from.coordinate
        let m: Double? = at.map { $0.distance(from: CLLocation(latitude: c.latitude, longitude: c.longitude)) }
        return TripResume.offer(endedAt: r.endedAt, now: now, idle: trip.phase == .idle, moving: moving, metresToItsStop: m) ? r : nil
    }

    /// The due trip, when it goes where the card is going.
    private func dueHere(_ now: Date) -> DueTrip? {
        guard let d = HomeActions.due(trip: trip, planner: planner, now: now), d.dest.key == live.destination(trip.direction).key else { return nil }
        return d
    }

    /// The card's destination chip: where the live store's trips go; pick By your schedule (school or home, 0.20.2),
    /// Home, School or another of your places, or one of the last places you searched.
    private var destinationChip: some View {
        let dest = live.destination(trip.direction)
        let current = places.list.first(where: isCurrentDest)
        let scheduled: Place = trip.direction == .toSchool ? .school : .home
        let ids = HomeDest.recents(live.recents.map { (id: $0.id, lat: $0.lat, lon: $0.lon) }, saved: places.list.map { (lat: $0.lat, lon: $0.lon) })
        let recent = ids.compactMap { id in live.recents.first { $0.id == id } }
        return DestinationChip(title: NextTrip.destTitle(current?.name ?? placeName(dest)),
                               schedule: (name: placeName(scheduled), current: live.custom == nil),
                               places: places.list, recents: recent,
                               isCurrent: isCurrentDest, isCurrentRecent: { live.custom?.id == $0.id },
                               choose: chooseDest, chooseSchedule: chooseSchedule, chooseRecent: chooseRecent)
    }

    /// Back to your schedule: school or home, by the direction (as before you picked a place).
    private func chooseSchedule() {
        guard trip.phase == .idle, live.custom != nil else { return }
        live.go(to: nil)
        Task { await live.refresh(trip.direction, at: near.position, force: true) }
    }

    /// One of the last places you searched, as where the card goes.
    private func chooseRecent(_ d: Destination) {
        guard trip.phase == .idle, live.custom?.id != d.id else { return }
        live.go(to: d)
        Task { await live.refresh(trip.direction, at: near.position, force: true) }
    }

    private func isCurrentDest(_ p: SavedPlace) -> Bool {
        let key = places.place(p).key
        if key == Place.home.key || key == Place.school.key { return live.custom == nil && live.destination(trip.direction).key == key }
        guard let c = live.custom else { return false }
        return abs(c.lat - p.lat) < 1e-6 && abs(c.lon - p.lon) < 1e-6
    }

    /// Another destination for the card: the live store's own switch (your two trips' direction, or somewhere you
    /// picked, as the old home's destination list), then its trips there. Nothing else changes.
    private func chooseDest(_ p: SavedPlace) {
        guard trip.phase == .idle, !isCurrentDest(p) else { return }
        let key = places.place(p).key
        if key == Place.school.key {
            live.go(to: nil)
            if trip.direction != .toSchool { trip.pick(.toSchool) }
        } else if key == Place.home.key {
            live.go(to: nil)
            if trip.direction != .home { trip.pick(.home) }
        } else {
            live.go(to: Destination(id: p.stopIds.first ?? "\(p.lat),\(p.lon)", name: p.name, lat: p.lat, lon: p.lon))
        }
        Task { await live.refresh(trip.direction, at: near.position, force: true) }
    }

    /// Start: the hands-free Fastest trip, as Go (for the due trip with its plan; else to where you're going).
    private func startHero() {
        guard trip.phase == .idle else { return }
        if let t = HomeActions.onBoardTrip(live: live) {
            HomeActions.startOnThisOne(t, live: live, trip: trip)
        } else if resumeOffer(Date()) != nil {
            trip.resumeTrip()
        } else if let d = dueHere(Date()) {
            // (0.43.5) the next trip docks at the bottom, watched till you're on board
            HomeActions.openPlanGo(school: d.school, trip: trip, planner: planner, goStore: goStore, near: near, docked: true)
        } else {
            // (night fix, dock-17) "Take the 07:52": the card's own trip docks, not Fastest trip's own fastest
            var card: DoorTrip?
            if case .trip(let s) = heroContent(now: Date()), s.startTitle != nil { card = s.trip }
            HomeActions.openGo(live: live, trip: trip, goStore: goStore, near: near, docked: true, chosen: card)
        }
    }

    /// (0.40) A departure picked in the card's "From <stop>": Fastest trip on that one (one of your next trips that
    /// starts with it, else planned from that stop with it).
    private func fromStopPick(_ row: FromStop.Row, _ t: DoorTrip) {
        guard trip.phase == .idle else { return }
        let dest: Place = live.destination(trip.direction)
        if let mine = live.next.first(where: { $0.first.tripId == row.dep.tripId }) {
            withAnimation(.easeInOut(duration: 0.35)) { goStore.open(to: dest, from: near.position, seed: live.next, chosen: mine, docked: true) }
            return
        }
        HomeActions.openGo(live: live, trip: trip, goStore: goStore, near: near, docked: true)
        let stopId: String = t.first.fromId
        let walk: Int = t.first.walkBefore
        let g: GoStore = goStore
        Task { @MainActor in
            await g.chooseDeparture(tripId: row.dep.tripId, departure: row.dep.time, stopId: stopId, walk: walk)
        }
    }

    /// Other times: Plan to the card's place (to be there in time, for a due trip with a deadline).
    private func heroOtherTimes() {
        let now = Date()
        if let d = dueHere(now) {
            let when: PlanCompare.When = d.deadline.map { $0 > now ? .arrive($0) : .now } ?? .now
            openPlan(to: .place(d.dest, name: placeName(d.dest)), when: when)
        } else {
            let dest = live.destination(trip.direction)
            openPlan(to: .place(dest, name: placeName(dest)), when: .now)
        }
    }

    // MARK: actions

    private func openDay() { withAnimation(DS.move) { dayOpen = true } }

    /// Search anywhere (0.40): a sheet over this map, the map staying as it is (the same camera; the stops found and the
    /// way there drawn on it). Not Plan's own screen any more; its "more options" opens that.
    private func openSearch() {
        weekOpen = false
        plan.from = .here; plan.to = nil; plan.when = .now; plan.modes = nil; plan.clear()
        searchHits = []
        searchMoved = false
        withAnimation(DS.quick) { searchOpen = true }
    }

    /// (0.53.0) A place picked in the search: the results, Plan's own (with it as To, from your location, leaving now).
    private func searchToResults() {
        // (0.54.23) the search moved the map already: the camera before it is the one kept, not the search's way
        if searchMoved { camFramed = false; camGestured = false } else { rememberForPlan() }
        searchMoved = false
        planFromSearch = false
        withAnimation(DS.quick) {
            planOpen = true
            searchOpen = false
        }
    }

    /// (0.53.0) The search's predicted next trip: where the home's trips go, while no trip runs.
    private var searchNext: DoorTrip? {
        guard trip.phase == .idle, dockSlot == nil, !live.onTheMove, live.nextAsOf == nil else { return nil }
        return live.next.first { $0.start > Date().addingTimeInterval(-60) }
    }

    /// Take this trip · wake me: docked, as Take on the home's card.
    private func searchTake() {
        guard trip.phase == .idle else { return }
        let dest: Place = live.destination(trip.direction)
        let chosen: DoorTrip? = searchNext
        let from: CLLocation? = near.position
        let seed: [DoorTrip] = live.next
        searchOpen = false
        withAnimation(.easeInOut(duration: 0.35)) { goStore.open(to: dest, from: from, seed: seed, chosen: chosen, docked: true) }
    }

    /// Whether the search moved the map to show a way (it goes back when the search closes).
    @State private var searchMoved = false

    /// A stop the search found, tapped on the map: the ways there (Plan's results).
    private func pickHit(_ h: Transit.StopHit) {
        let d = Destination(id: h.id, name: h.name, lat: h.lat, lon: h.lon)
        PlanTripModel.remember(d)
        plan.from = .here; plan.when = .now
        plan.to = .place(d.place)
        searchToResults()
    }

    /// The way you look at in the search, on this map: moved there only when it isn't in view already.
    private func showRouteIfHidden() {
        let c = plan.route(plan.pickedId)
        guard c.count > 1 else { return }
        if let r = region {
            let inView: Bool = c.allSatisfy { p in
                abs(p.latitude - r.center.latitude) <= r.span.latitudeDelta / 2 && abs(p.longitude - r.center.longitude) <= r.span.longitudeDelta / 2
            }
            if inView { return }
        }
        if !searchMoved { rememberForPlan(); searchMoved = true }
        fitRoute()
    }

    /// The search sheet went: what it found goes from the map, and the map goes back if the search moved it.
    private func searchClosed() {
        searchHits = []
        guard !planOpen else { return }
        plan.clear()
        if searchMoved {
            searchMoved = false
            let back = planReturn
            planReturn = nil
            goBack(back, who: "search")
        }
    }

    /// "More options" in the search: the whole Plan over the map, with where to as picked.
    private func searchToPlan() {
        let moved: Bool = searchMoved
        searchMoved = false
        searchOpen = false
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            if !moved { rememberForPlan() }
            planFromSearch = false
            withAnimation(DS.quick) { planOpen = true }
        }
    }

    /// A place's chip: Plan from your location to there, leaving now.
    private func openPlan(to p: SavedPlace) {
        openPlan(to: .place(places.place(p), name: p.name), when: .now)
    }

    /// Plan from your location to there (nil: empty, to pick where to), leaving now or to be there by a time.
    private func openPlan(to end: PlanTripModel.End?, when: PlanCompare.When) {
        weekOpen = false
        rememberForPlan()
        plan.from = .here; plan.to = end; plan.when = when
        if end == nil { plan.clear() }
        planFromSearch = false
        withAnimation(DS.quick) { planOpen = true }
    }

    private func closePlan() {
        withAnimation(DS.quick) { planOpen = false }
        plan.clear()
        // the map back as it was before Plan (following you only if it was), at the zoom it had (`MapCameraPolicy`)
        let back = planReturn
        planReturn = nil
        goBack(back, who: "plan")
    }

    // MARK: Friends over the map (0.40.2)

    /// What Friends draws on this map while its sheet is up. (0.50.0, overhaul 3.4) Friends is a tab of its own: with
    /// friends, their faces stay on this map (travelling ones where they are, the ones on campus at school), without
    /// routes and without moving the map; a face tapped opens their page on the Friends tab. Not while planning or
    /// searching (that map is the way you pick).
    private var friendsLayer: FriendsOnMap.Layer {
        if friends.showing { return friendsMap.layer() }
        guard friends.hasFriends, !planOpen, !searchOpen else { return FriendsOnMap.Layer() }
        return FriendsOnMap.faces()
    }

    /// (0.53.0) A leg's line on the map: the bus orange, the train NS blue (0.54.22), a walk dotted grey.
    static func legInk(_ k: PlanTripModel.RouteLeg.Kind) -> Color {
        switch k {
        case .bus: return ResultsInk.bus
        case .train: return ResultsInk.train
        case .walk: return ResultsInk.secondary
        }
    }
    static func legStroke(_ k: PlanTripModel.RouteLeg.Kind) -> StrokeStyle {
        k == .walk ? StrokeStyle(lineWidth: 4, lineCap: .round, dash: [0.5, 8]) : StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round)
    }

    /// Plan's panels moved by more than a little (the cards came in, the pick bar grew): fit the way again.
    private var planFitKey: String {
        guard planOpen else { return "" }
        return "\(plan.pickedId ?? "")|\(Int(plan.chromeTop / 24))|\(Int(plan.chromeBottom / 24))"
    }

    /// The way you picked, on the map: (0.43.5) in the window Plan's panel at the top and its cards at the bottom leave
    /// free (`PlanMapFit`); it was centred on the whole screen with half as much again around it, so with the panels
    /// over most of the map a trip across Brabant showed from Haarlem to Sint-Truiden.
    private func fitRoute() {
        let c = plan.route(plan.pickedId)
        guard c.count > 1 else { return }
        var pts: [GeoPoint] = c.map { GeoPoint(lat: $0.latitude, lon: $0.longitude) }
        // (0.52.3) you too, when you're near where it starts (from your location: the walk to the first stop)
        if let me = near.position, let s = c.first,
           me.distance(from: CLLocation(latitude: s.latitude, longitude: s.longitude)) < 5000 {
            pts.append(GeoPoint(lat: me.coordinate.latitude, lon: me.coordinate.longitude))
        }
        let w: Double = Double(mapSize.width > 1 ? mapSize.width : 390)
        let h: Double = Double(mapSize.height > 1 ? mapSize.height : 844)
        let top: Double = plan.chromeTop > 1 ? Double(plan.chromeTop) : h * 0.2
        let bottom: Double = plan.chromeBottom > 1 && Double(plan.chromeBottom) < h ? h - Double(plan.chromeBottom) : h * 0.45
        // (a little room inside the panels too: MapKit fits a region to the safe area, not the whole screen)
        guard let r = PlanMapFit.fit(pts, width: w, height: h, top: top + 28, bottom: bottom + 28) else { return }
        setFollowing(false)
        let center = CLLocationCoordinate2D(latitude: r.lat, longitude: r.lon)
        let span = MKCoordinateSpan(latitudeDelta: r.latDelta, longitudeDelta: r.lonDelta)
        withAnimation(DS.move) { camera = .region(MKCoordinateRegion(center: center, span: span)) }
    }
}

/// Find a stop or station by name (Transitous's search), for a place or a trip's end; (0.42.19) an address or a named
/// place too (then saved at its spot, with no stops: `StopHit.stopIds`).
struct PlaceSearchSheet: View {
    let title: String
    let pick: (Transit.StopHit) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var hits: [Transit.StopHit] = []
    @State private var searching = false

    var body: some View {
        NavigationStack {
            List {
                if searching && hits.isEmpty {
                    HStack { ProgressView(); Text("Searching…").foregroundStyle(DS.secondary) }
                } else if hits.isEmpty && query.count >= 2 {
                    Text("Nothing found for “\(query)”").foregroundStyle(DS.secondary)
                }
                ForEach(hits) { h in
                    Button { pick(h); dismiss() } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(h.name).font(DS.bodyStrong).foregroundStyle(DS.text)
                            if let sub = h.sub { Text(sub).font(DS.footnote).foregroundStyle(DS.secondary) }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Stop, station, address or place")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task(id: query) {
                let q = query.trimmingCharacters(in: .whitespaces)
                guard q.count >= 2 else { hits = []; return }
                try? await Task.sleep(nanoseconds: 350_000_000)        // (while you type: one search when you pause)
                guard !Task.isCancelled else { return }
                searching = true
                let found = await Transit.findStopsAndPlaces(q)       // (0.42.19) addresses and places too
                searching = false
                guard !Task.isCancelled else { return }
                hits = found
                let streets = await Transit.withStreets(found)        // (0.54.4) then the places' streets
                guard !Task.isCancelled else { return }
                hits = streets
            }
        }
        .tint(DS.accentText)
    }
}

/// The next trip, due now: when to leave, the first ride, and Go (the hands-free screen; it also opens by itself).
struct NudgeCard: View {
    let leave: Date
    let ride: Ride
    let sub: String
    let go: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TimelineView(.everyMinute) { tl in
                HStack(spacing: 8) {
                    DSLinePill(line: ride.line, train: ride.isTrain)
                    Text("\(DepartureGroups.leaveText(leave: leave, now: tl.date) ?? "Leave now") · \(Fmt.hhmm(ride.departure))")
                        .font(DS.headline).monospacedDigit().foregroundStyle(DS.text)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            Text("\(sub) · from \(Fmt.place(ride.fromStop))").font(DS.sub).foregroundStyle(DS.secondary).lineLimit(2)
            Button(action: go) {
                Text("Go").font(DS.bodyStrong).foregroundStyle(DS.onAccent)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(DS.accent, in: Capsule())
            }
            .buttonStyle(DSPressStyle())
            .accessibilityHint("Opens the hands-free trip")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
        .overlay(RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous).stroke(DS.accent, lineWidth: 2))
    }
}

/// (0.54.16) Reports where an overlay's edge is on screen (global points), for `MapCenter`: its bottom edge (`bottom`
/// false: an overlay at the top) or its top edge; nil once it's gone.
private struct CoverEdge: ViewModifier {
    @Binding var edge: CGFloat?
    let bottom: Bool
    func body(content: Content) -> some View {
        content
            .background(GeometryReader { g in
                let f: CGRect = g.frame(in: .global)
                Color.clear
                    .onAppear { edge = bottom ? f.minY : f.maxY }
                    .onChange(of: f) { _, n in edge = bottom ? n.minY : n.maxY }
            })
            .onDisappear { edge = nil }
    }
}

private extension View {
    func coverEdge(_ edge: Binding<CGFloat?>, bottom: Bool) -> some View { modifier(CoverEdge(edge: edge, bottom: bottom)) }
}
