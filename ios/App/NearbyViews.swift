import CoreLocation
import MapKit
import SwiftUI

/// A stop picked on "Fastest trip, zoomed out" (its `Nearby.Group` id).
struct NearbyPick: Identifiable, Hashable { let id: String }

/// "Fastest trip, zoomed out" (0.42, concept N5): Fastest trip's overview. The map zooms out to the stops you could
/// walk to (one plan from where you are, walking up to 1.6 km, 3 km while fewer than 3 have a way, framed on the
/// useful ones; grey dots for stops to tap and check); 0.42.15: each stop with a way a mini card by its dot (its line,
/// leave and walk, arrive, how sure, FASTEST and SUREST), never on top of another, of you or of a dot
/// (`NearbyCards.layout`), the walk line from you solid gold or green to a tagged one. Leave now / in 10 / in 20 min.
/// Under it the stops, tagged Fastest and Surest. Tap one: its times with each one's whole trip, what's on the line now,
/// and Take. "Your trip and other times" (or ‹ at the top) shows Fastest trip's own cards as before.
/// (0.49.0, overhaul 3.3) A page inside the open trip's sheet (`SheetPages`), built from DS parts; a stop opens in this
/// page, under the same map, in place of the list (‹ All stops), never as a sheet over the sheet.
struct NearbyOverview: View {
    @Environment(\.scenePhase) private var scene             // (power P2, 1.4) its loop only while seen
    @EnvironmentObject var go: GoStore
    @EnvironmentObject var trip: TripManager
    @EnvironmentObject var live: LiveStore
    @StateObject private var store = NearbyStore()
    @StateObject private var line = NearbyLineModel()
    @ObservedObject private var busy = BusyStore.shared         // (0.42.18) "Often full", from your own answers
    @State private var camera: MapCameraPosition = .automatic
    /// The stop open in this page (the open trip's `SheetPages`: "stop" over "stops").
    @Binding var picked: NearbyPick?
    /// (0.42.24) What the map shows now (its centre and spans, from MapKit as it moves): the dots' cards and walk lines
    /// are put on the screen by it (`NearbyMapFit.screen`), never by asking MapKit while the view is drawn.
    @State private var seen: Nearby.Frame?
    /// (0.42.20) What the map was last fitted to (`NearbyMapFit.key`), and how often it was fitted again for that
    /// because it settled without showing every stop in the list.
    @State private var fitKey: String?
    @State private var heals: Int = 0
    @State private var settleTask: Task<Void, Never>?
    /// (0.43.1) The map's size above its bottom 24 (what MapKit frames), for the cards' room when it's fitted.
    @State private var mapSize: CGSize = .zero
    /// Show Fastest trip's own cards.
    let onClose: () -> Void
    /// A stop's departure was made your trip (it docks, the sheet closes).
    var onTaken: () -> Void = {}

    private var here: CLLocation? { go.here ?? trip.lastFix }

    /// (0.42.18) A way's bus is often full then (your "Was it full?" answers).
    private func oftenFull(_ id: String) -> Bool {
        guard !busy.reports.isEmpty, let t = store.bestTrip(id) else { return false }
        return busy.level(t) { _ in 0 } == .full
    }
    private var destWord: String { go.dest.short }

    /// Fastest trip opens on this (not on board, not there yet, not a planned trip, not the demo).
    @MainActor static func opensOn(_ go: GoStore) -> Bool {
        let riding: Bool = go.movingUnknown || go.atVehicleSpeed           // (0.42.4: at bus speed, not the stops around you)
        return go.isOpen && !go.arrived && !go.demo && go.onBoard == nil && !riding && go.deadline == nil
            && go.best?.first.fromId != "onboard"
    }

    /// It can be opened by hand (from Fastest trip's cards).
    @MainActor static func canOpen(_ go: GoStore) -> Bool {
        go.isOpen && !go.arrived && !go.demo && go.onBoard == nil && go.best?.first.fromId != "onboard"
    }

    var body: some View {
        GeometryReader { g in
            let mapH: CGFloat = max(240, g.size.height * 0.46)
            VStack(spacing: 0) {
                mapView(width: g.size.width, height: mapH + 24)
                    .frame(height: mapH + 24)               // (the last 24 under the list's round corners)
                    .onAppear { mapSize = CGSize(width: g.size.width, height: mapH) }
                    .onChange(of: g.size) { _, s in mapSize = CGSize(width: s.width, height: max(240, s.height * 0.46)) }
                panelBox
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, -24)
            }
            .overlay(alignment: .top) { topBar.padding(.top, DS.s12) }      // (0.48.0) under the sheet's handle
        }
        // (0.49.0) a stop closed (‹ All stops, back): the map on every stop again
        .onChange(of: picked) { _, p in if p == nil { line.stopFollowing(); refit(.force) } }
        .background(DS.page.ignoresSafeArea())
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .task(id: startKey) { start() }
        .onChange(of: go.best?.id) { _, _ in store.absorb(seed) }
        // (0.42.8) Fastest trip's fresher live times freshen the same trips here (by trip id, at any of their stops)
        .onChange(of: go.updated) { _, u in store.freshen(from: seed, asOf: u ?? Date()) }
        .onChange(of: frameKey) { _, _ in refit(.changed) }
        // (power P2, 1.4) only while it can be seen (`ScreenPace`); back on screen at once (review): "Leave now" and the
        // asks catch up, and the buses on the line of the stop open here start again (`NearbyLineModel.seen`)
        .task(id: ScreenPace.shown(active: scene == .active)) {
            let seen: Bool = ScreenPace.runs(.display, shown: ScreenPace.shown(active: scene == .active))
            line.seen(seen)
            guard seen else { return }
            store.tick()
            // once a minute: "Leave now" moves on with the clock, and it asks again after a few minutes
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                if Task.isCancelled { return }
                store.tick()
            }
        }
        .onDisappear { store.stop(); line.stopFollowing() }
    }

    /// "home", "at BUas": what "sooner" is about.
    private var destPhrase: String { go.dest == .home ? "home" : "at \(destWord)" }

    private var seed: [DoorTrip] { [go.best].compactMap { $0 } + go.others }

    /// Asked again for another destination, or when you've moved (about 200 m steps).
    private var startKey: String {
        guard let h = here else { return go.dest.key }
        let c = h.coordinate
        return "\(go.dest.key)|\(Int((c.latitude * 500).rounded())),\(Int((c.longitude * 300).rounded()))"
    }

    private func start() {
        guard let h = here else { return }
        store.open(here: h, dest: go.dest, seed: seed)
        store.freshen(from: seed, asOf: go.updated ?? Date())
    }

    // MARK: the map

    /// A stop's dot on the map: tagged (gold, green), with a way (grey), or not planned from yet (`NearbyStopMark`).
    private struct Mark: Identifiable {
        let id: String
        let name: String
        let coordinate: CLLocationCoordinate2D
        let state: NearbyStopMark.Look
        let edge: NearbyCards.Edge
        let spoken: String
    }

    /// (0.42.15) Every stop as a small dot; the ones with a way get a mini card by it (`NearbyCards.layout`, over the map).
    /// (0.42.20) Every row of the list has its marker (`NearbyMapFit.markers`): where its stop is, else found by its id
    /// or name; a stop without a usable place is never drawn at 0,0.
    private func marks() -> [Mark] {
        var out: [Mark] = []
        var placeOf: [String: GeoPoint] = [:]
        for m in fitMarkers { placeOf[m.id] = m.point }
        for w in store.ways {
            let g: Nearby.Group = w.group
            let name: String = Fmt.stop(g.name)
            if let o = store.option(w.id) {
                guard let p = placeOf[w.id] else { continue }
                let c = CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon)
                let e: NearbyCards.Edge = NearbyCards.edge(store.badges[w.id])
                out.append(Mark(id: w.id, name: name, coordinate: c, state: .ready, edge: e, spoken: spoken(o, name: name)))
                continue
            }
            guard let p = NearbyMapFit.valid(g.lat, g.lon) else { continue }
            let c = CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon)
            let st: NearbyStopMark.Look
            let said: String
            switch w.check {
            case .asking: st = .pending; said = "\(name): asking"
            case .done: st = .none; said = "\(name): no way from here in this time"
            case .unasked: st = .unasked; said = "\(name): not checked. Tap to check it"
            case .failed: st = .unasked; said = "\(name): couldn’t check it. Tap to try again"
            }
            out.append(Mark(id: w.id, name: name, coordinate: c, state: st, edge: .plain, spoken: said))
        }
        return out
    }

    /// (0.42.20) The list's rows, in its order, as `NearbyMapFit` takes them.
    private var fitRows: [NearbyMapFit.Row] {
        Nearby.ordered(store.options).map { (o: Nearby.Option) -> NearbyMapFit.Row in
            guard let g = store.way(o.id)?.group else { return NearbyMapFit.Row(id: o.id, name: "", lat: nil, lon: nil) }
            return NearbyMapFit.Row(id: o.id, name: g.name, lat: g.lat, lon: g.lon)
        }
    }

    /// Each row's marker (its stop's place, else found by `lookup`).
    private var fitMarkers: [NearbyMapFit.Marker] {
        NearbyMapFit.markers(fitRows) { id, name in lookup(id, name) }
    }

    /// A stop's place by its id or name: a stop around with that id or name, else where its best trip gets on.
    private func lookup(_ id: String, _ name: String) -> GeoPoint? {
        let k: String = Nearby.key(name)
        for w in store.ways {
            let g: Nearby.Group = w.group
            let same: Bool = g.id == id || g.ids.contains(id) || (!k.isEmpty && Nearby.key(g.name) == k)
            if same, let p = NearbyMapFit.valid(g.lat, g.lon) { return p }
        }
        guard let f = store.bestTrip(id)?.first else { return nil }
        return NearbyMapFit.valid(f.fromLat, f.fromLon)
    }

    /// What the frame shows: you and the rows' markers (with no row, the stops around).
    private var fitPoints: [GeoPoint] {
        var pts: [GeoPoint] = fitMarkers.map(\.point)
        if pts.isEmpty { pts = store.ways.compactMap { NearbyMapFit.valid($0.group.lat, $0.group.lon) } }
        if let h = here { pts.append(GeoPoint(lat: h.coordinate.latitude, lon: h.coordinate.longitude)) }
        return pts
    }

    private func spoken(_ o: Nearby.Option, name: String) -> String {
        let tags: [Nearby.Tag] = store.badges[o.id]?.tags ?? []
        let tagWords: String = tags.map { ", " + $0.rawValue }.joined()
        let sure: String = o.sure.map { ", on time \($0.percent)%" + (NearbyCards.estimateWord($0).map { " (\($0))" } ?? "") } ?? ""
        return "\(name)\(tagWords): leave \(Fmt.hhmm(o.departure)), \(o.walk) minutes walk, there at \(Fmt.hhmm(o.arrival))\(sure)"
    }

    private var lineColor: Color { DS.mode(train: line.routeTrain, line: line.routeLine) }

    private var vehicles: [NearbyLineModel.Coming] { line.coming.filter { $0.spot != nil } }

    private struct Spot: Identifiable {
        let coming: NearbyLineModel.Coming
        let coordinate: CLLocationCoordinate2D
        var id: String { coming.tripId }
    }

    /// The vehicles on the line with their own GPS, where it puts them.
    private var spots: [Spot] {
        line.coming.compactMap { c in c.spot.map { Spot(coming: c, coordinate: $0.coordinate) } }
    }

    /// (0.42.24) No `MapReader`: 0.42.15–0.42.23 read its `MapProxy` while the screen was drawn (for the cards), a loop
    /// SwiftUI cut by never updating the map's contents again ("AttributeGraph: cycle detected"). The map kept its
    /// first, empty contents: the rows came in, no dot, card or walk line ever did (Breda, Veghel). North up (no
    /// rotating), so the cards' places hold.
    private func mapView(width: CGFloat, height: CGFloat) -> some View {
        let ms: [Mark] = marks()
        let following: Bool = picked != nil
        return Map(position: $camera, interactionModes: [.pan, .zoom]) {
            if following && line.route.count >= 2 {
                MapPolyline(coordinates: line.route).stroke(lineColor, lineWidth: 5)
            }
            if let h = here {
                Annotation("You", coordinate: h.coordinate, anchor: .center) { youDot }
                    .annotationTitles(.hidden)
            }
            ForEach(ms) { m in
                Annotation(m.name, coordinate: m.coordinate, anchor: .center) {
                    Button { picked = NearbyPick(id: m.id) } label: {
                        NearbyStopMark(state: m.state, fill: Color(hex: NearbyCards.color(m.edge)), selected: picked?.id == m.id)
                    }
                    .buttonStyle(.plain)
                    .disabled(m.state == .pending)
                    .accessibilityLabel(m.spoken)
                }
                .annotationTitles(.hidden)
            }
            if following {
                ForEach(spots) { p in
                    Annotation(p.coming.line, coordinate: p.coordinate, anchor: .center) { vehicleChip(p.coming) }
                        .annotationTitles(.hidden)
                }
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        // (0.42.16) Apple's logo and Legal stay above the list's round corners (they'd be under them), and the
        // cards keep off them (`credits`)
        .safeAreaPadding(.bottom, 24)
        .onMapCameraChange(frequency: .continuous) { ctx in
            let r: MKCoordinateRegion = ctx.region
            seen = Nearby.Frame(lat: r.center.latitude, lon: r.center.longitude,
                                latDelta: r.span.latitudeDelta, lonDelta: r.span.longitudeDelta)
            // (0.42.20) once it's settled: fitted again when it doesn't show you and every stop in the list
            settleTask?.cancel()
            settleTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 450_000_000)
                if Task.isCancelled { return }
                settled(r)
            }
        }
        .task {
            // (0.42.20) and once it's on screen (a frame set before MapKit was ready can be lost)
            try? await Task.sleep(nanoseconds: 600_000_000)
            if !Task.isCancelled { refit(.again) }
        }
        .overlay {
            if !following {
                cards(drawn(marks: ms, width: width, height: height), width: width, height: height)
            }
        }
        .onChange(of: drawnLine(marks: ms, width: width, height: height)) { _, line in FieldLog.shared.add(.net, line) }
    }

    /// The map's part the cards may use: under the top bar, above the list's round corners, off the edges.
    /// (0.43.1) `NearbyCards.room`: 12 in from the edges, under the top bar, 12 above the list's top.
    private func cardBounds(width: CGFloat, height: CGFloat) -> NearbyCards.Rect {
        NearbyCards.room(width: Double(width), height: Double(height), top: 4 + Double(DS.hit), bottom: Double(height) - 24)
    }

    /// (0.42.16) Where the map's credits are (Apple's logo bottom left, Legal bottom right, over the last 24 under
    /// the list), with room around them: no card goes there.
    private func credits(width: CGFloat, height: CGFloat) -> [NearbyCards.Rect] {
        NearbyCards.credits(width: Double(width), bottom: Double(height) - 24)
    }

    /// (0.42.24) A place on the map's screen, by what the map shows now (`seen`); nil before it showed anything. MapKit's
    /// view is of the map above its bottom 24 (`.safeAreaPadding`), so that's the height it's put on.
    private func screen(_ c: CLLocationCoordinate2D, width: CGFloat, height: CGFloat) -> NearbyCards.Point? {
        guard let v = seen else { return nil }
        return NearbyMapFit.screen(GeoPoint(lat: c.latitude, lon: c.longitude), view: v, width: Double(width), height: Double(height) - 24)
    }

    /// What the map draws over itself for the list: each row's stop on the screen, you, the other dots, and where the
    /// cards go (`NearbyCards.layout`: never on top of each other, of you, of a dot, of the top bar or of the list).
    private struct Drawn {
        var items: [NearbyCards.Item] = []
        var placed: [NearbyCards.Placed] = []
        var you: NearbyCards.Point?
        var rows = 0
        var markers = 0
    }

    private func drawn(marks ms: [Mark], width: CGFloat, height: CGFloat) -> Drawn {
        var d = Drawn()
        let opts: [Nearby.Option] = Nearby.ordered(store.options)
        d.rows = opts.filter { store.way($0.id) != nil }.count
        var spotOf: [String: NearbyCards.Point] = [:]
        var placeOf: [String: GeoPoint] = [:]
        let fit: [NearbyMapFit.Marker] = fitMarkers
        d.markers = fit.count
        for m in fit { placeOf[m.id] = m.point }
        for o in opts {
            guard let g = placeOf[o.id] else { continue }
            let c = CLLocationCoordinate2D(latitude: g.lat, longitude: g.lon)
            guard let p = screen(c, width: width, height: height) else { continue }
            spotOf[o.id] = p
            let tagged: Bool = (store.badges[o.id]?.tagged ?? false) || oftenFull(o.id) || behindWords(o) != nil
            d.items.append(NearbyCards.Item(id: o.id, at: p, tagged: tagged))
        }
        let others: [NearbyCards.Point] = ms.filter { spotOf[$0.id] == nil }.compactMap { screen($0.coordinate, width: width, height: height) }
        d.you = here.flatMap { screen($0.coordinate, width: width, height: height) }
        let bounds: NearbyCards.Rect = cardBounds(width: width, height: height)
        d.placed = NearbyCards.layout(d.items, bounds: bounds, you: d.you, dots: others, avoid: credits(width: width, height: height),
                                      walks: true)
        return d
    }

    /// (0.42.24) "nearby map · rows 2 · markers 2 · cards 2 · hidden reason none", in the field log each time it changes.
    private func drawnLine(marks ms: [Mark], width: CGFloat, height: CGFloat) -> String {
        let d: Drawn = drawn(marks: ms, width: width, height: height)
        let bounds: NearbyCards.Rect = cardBounds(width: width, height: height)
        let onScreen: Int = d.items.filter { bounds.contains($0.at) }.count
        let cards: Int = d.placed.filter { $0.kind != .hidden }.count
        let why: String = NearbyMapFit.hiddenReason(rows: d.rows, markers: d.markers, onScreen: onScreen, cards: cards,
                                                    mapReady: seen != nil, sheetOpen: picked != nil)
        return NearbyMapFit.logLine(rows: d.rows, markers: d.markers, cards: picked == nil ? cards : 0, hidden: why)
    }

    /// The mini cards (and pills), the walk lines from you to each stop with a way (solid gold or green when tagged,
    /// dashed grey else) and the leader lines, all at their screen places.
    private func cards(_ d: Drawn, width: CGFloat, height: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            NearbyCardLines(you: d.you, items: d.items, placed: d.placed, edges: edges(d.items))
                .allowsHitTesting(false)
            ForEach(d.placed.filter { $0.kind != .hidden }, id: \.id) { p in
                if let o = store.option(p.id) {
                    cardButton(p, o)
                }
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
    }

    private func edges(_ items: [NearbyCards.Item]) -> [String: NearbyCards.Edge] {
        var out: [String: NearbyCards.Edge] = [:]
        for i in items { out[i.id] = NearbyCards.edge(store.badges[i.id]) }
        return out
    }

    private func cardButton(_ p: NearbyCards.Placed, _ o: Nearby.Option) -> some View {
        let name: String = store.way(o.id).map { Fmt.stop($0.group.name) } ?? ""
        let badge: NearbyCards.Badge = store.badges[o.id] ?? NearbyCards.Badge()
        // (0.43.1) the same lines as its row: the way's own first, "+1" for the others ("158 +1" by "158 157")
        let set: (shown: [(String, Bool)], more: Int) = cardLines(o.id)
        let lines: [(String, Bool)] = set.shown
        let day: String? = Nearby.dayWord(o.arrival, now: Date(), calendar: Calendar.current)
        let arrive: String = (day.map { $0 + " " } ?? "") + Fmt.hhmm(o.arrival)
        let w: CGFloat = CGFloat(p.rect.w), h: CGFloat = CGFloat(p.rect.h)
        let cx: CGFloat = CGFloat(p.rect.x) + w / 2, cy: CGFloat = CGFloat(p.rect.y) + h / 2
        return Button { picked = NearbyPick(id: o.id) } label: {
            if p.kind == .card {
                NearbyMiniCard(lines: lines, more: set.more, leave: NearbyCards.leaveWords(Fmt.hhmm(o.departure), walk: o.walk), arrive: arrive,
                               sure: o.sure, badge: badge, ranked: o.ranked, oftenFull: oftenFull(o.id), behind: behindWords(o))
                    .frame(width: w, height: h)
            } else {
                NearbyMiniPill(line: lines.first, text: Fmt.hhmm(o.arrival), edge: NearbyCards.edge(badge))
                    .frame(width: w, height: h)
            }
        }
        .buttonStyle(DSPressStyle())
        .contentShape(Rectangle().inset(by: p.kind == .pill ? -8 : 0))
        .position(x: cx, y: cy)
        .accessibilityLabel(spoken(o, name: name))
    }

    /// (0.43.1) A row's lines (each departure's first ride, as the row shows them), as labels with train or not.
    private func rowLines(_ id: String) -> [Ride] {
        var seen = Set<String>()
        return store.departures(id).map(\.first).filter { seen.insert($0.line).inserted }
    }

    /// The card's lines: the way's own first, then "+N" for the row's others (`NearbyCards.cardLines`).
    private func cardLines(_ id: String) -> (shown: [(String, Bool)], more: Int) {
        let own: Ride? = store.bestTrip(id)?.first
        let rides: [Ride] = (own.map { [$0] } ?? []) + rowLines(id)
        let label: (Ride) -> String = { $0.isTrain ? Transit.trainLabel($0.line) : $0.line }
        let set = NearbyCards.cardLines(first: own.map(label), all: rides.map(label))
        let shown: [(String, Bool)] = set.shown.map { l in (l, rides.first { label($0) == l }?.isTrain ?? false) }
        return (shown, set.more)
    }

    /// (0.43.1) "+84 min": how much later than the fastest a way gets you there (nil for the fastest itself).
    private func behindWords(_ o: Nearby.Option) -> String? {
        guard store.badges[o.id]?.fastest != true,
              let f = store.options.first(where: { store.badges[$0.id]?.fastest == true }) else { return nil }
        return NearbyCards.behindWords(NearbyCards.behind(o.arrival, fastest: f.arrival))
    }

    /// (0.43.1) Under Fastest: "home 1 h 24 min sooner" than the next way.
    private var soonerLine: (id: String, text: String)? {
        guard let l = NearbyCards.lead(store.options, badges: store.badges),
              let t = NearbyCards.soonerWords(l.minutes, dest: destPhrase) else { return nil }
        return (l.id, t)
    }

    private var youDot: some View {
        ZStack {
            Circle().fill(Color(hex: 0x2F8CFF).opacity(0.18)).frame(width: 40, height: 40)
            Circle().fill(Color(hex: 0x2F8CFF)).frame(width: 16, height: 16)
                .overlay(Circle().stroke(Color.white, lineWidth: 3))
        }
        .accessibilityLabel("You")
    }

    private func vehicleChip(_ v: NearbyLineModel.Coming) -> some View {
        Text(v.train ? Transit.trainLabel(v.line) : v.line)
            .font(DS.caption).monospacedDigit()
            .foregroundStyle(DS.onMode(train: v.train, line: v.line))
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(DS.mode(train: v.train, line: v.line), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.white, lineWidth: 2))
            .accessibilityLabel("\(v.train ? "Train" : "Bus") \(v.line) on its way")
    }

    /// What the frame follows: the stops with a way (else every stop), and with a stop open, it and its vehicles.
    private var frameKey: String {
        let ids: String = store.options.map(\.id).sorted().joined(separator: ",")
        let v: String = picked == nil ? "" : vehicles.map(\.tripId).joined(separator: ",")
        return "\(ids)|\(store.ways.count)|\(picked?.id ?? "")|\(v)|\(Int(store.radius))"
    }

    /// Why the frame is set: the rows changed (only when they did, and the map wasn't moved by hand), again as the
    /// map is on screen (unless moved by hand), or always (a stop's sheet closed, the map settled off the stops).
    private enum Fit { case changed, again, force }

    private func refit(_ why: Fit) {
        let you: GeoPoint? = here.map { GeoPoint(lat: $0.coordinate.latitude, lon: $0.coordinate.longitude) }
        if let p = picked, let w = store.way(p.id) {
            guard let centre = you ?? NearbyMapFit.valid(w.group.lat, w.group.lon) else { return }
            let pts: [GeoPoint] = [w.group.point] + vehicles.compactMap(\.spot)
            apply(Nearby.frame(you: centre, stops: pts, minMetres: 600))
            return
        }
        let ms: [NearbyMapFit.Marker] = fitMarkers
        let others: [GeoPoint] = store.ways.compactMap { NearbyMapFit.valid($0.group.lat, $0.group.lon) }
        let key: String = ms.isEmpty ? "around:\(others.count)|\(Int(store.radius))" : NearbyMapFit.key(ms)
        let byHand: Bool = camera.positionedByUser
        switch why {
        case .changed: if !NearbyMapFit.shouldFit(last: fitKey, key: key, byHand: byHand) { return }
        case .again: if byHand { return }
        case .force: break
        }
        guard let f0 = NearbyMapFit.frame(you: you, markers: ms, others: others, radius: store.radius) else { return }
        // (0.43.1) with room for the cards by the dots at its edges
        let f: Nearby.Frame = NearbyMapFit.padded(f0, width: Double(mapSize.width), height: Double(mapSize.height), insets: NearbyMapFit.cardInsets)
        if key != fitKey { heals = 0 }
        fitKey = key
        apply(f)
    }

    private func apply(_ f: Nearby.Frame) {
        let centre = CLLocationCoordinate2D(latitude: f.lat, longitude: f.lon)
        let region = MKCoordinateRegion(center: centre, span: MKCoordinateSpan(latitudeDelta: f.latDelta, longitudeDelta: f.lonDelta))
        withAnimation(.easeInOut(duration: 0.5)) { camera = .region(region) }
    }

    /// The map settled at `r`: fitted again when it doesn't show you and every stop in the list (not moved by hand,
    /// a few times at most for the same stops).
    private func settled(_ r: MKCoordinateRegion) {
        guard picked == nil else { return }
        let view = Nearby.Frame(lat: r.center.latitude, lon: r.center.longitude,
                                latDelta: r.span.latitudeDelta, lonDelta: r.span.longitudeDelta)
        let byHand: Bool = camera.positionedByUser
        guard NearbyMapFit.needsHeal(view: view, points: fitPoints, byHand: byHand, heals: heals) else { return }
        heals += 1
        refit(.force)
    }

    // MARK: the top

    /// (0.49.0) ‹ back to your trip (this is a page in the open trip's sheet; a swipe down still docks it).
    private var topBar: some View {
        HStack(spacing: DS.s8) {
            Button(action: onClose) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left").font(DS.icon(DS.iconS).weight(.bold))
                    Text("Your trip").font(DS.subStrong)
                }
                .foregroundStyle(DS.text)
                .padding(.horizontal, 14).frame(minHeight: DS.hit)
                .background(DS.surface, in: Capsule())
                .dsFloat()
            }
            .buttonStyle(DSPressStyle())
            .accessibilityLabel("Your trip")
            .accessibilityHint("Back to Fastest trip's own cards, and its other times")
            Spacer(minLength: 4)
        }
        .padding(.horizontal, DS.edge)
    }

    // MARK: the list

    /// The list under the map, or (0.49.0) the stop you tapped in its place: the map stays, showing that stop and what's
    /// on its line now.
    private var panelBox: some View {
        ZStack(alignment: .top) {
            if let p = picked {
                NearbyDetailSheet(store: store, line: line, stopId: p.id, destWord: destWord, destPhrase: destPhrase,
                                  onBack: { withAnimation(DS.move) { picked = nil } }, onChosen: onTaken)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                panel.transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .animation(DS.move, value: picked)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: DS.cardRadius, topTrailingRadius: DS.cardRadius, style: .continuous))
        // (the surface down to the screen's edge; the stop's Take button stays above the home indicator)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: DS.cardRadius, topTrailingRadius: DS.cardRadius, style: .continuous)
                .fill(DS.surface)
                .shadow(color: .black.opacity(0.18), radius: 12, y: -2)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private var panel: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: DS.s12) {
                DS.Section(title: "Stops around you")
                goalSwitch
                leaveSwitch
                status
                VStack(spacing: 0) {
                    ForEach(Nearby.ordered(store.options)) { o in
                        if let w = store.way(o.id) {
                            Button { picked = NearbyPick(id: o.id) } label: { row(o, w) }
                                .buttonStyle(DSPressStyle())
                        }
                    }
                }
                DSQuietButton(title: "Your trip and other times", icon: "list.bullet", full: true, action: onClose)
                    .padding(.top, DS.s4)
            }
            .padding(.horizontal, DS.s16).padding(.top, DS.s16).padding(.bottom, 32)
        }
    }

    /// (0.43.1) Where it's going, plain to see and one tap to switch: Home ⇄ school (and the other place, when it's
    /// somewhere else).
    private var goalSwitch: some View {
        let home: Place = .home, school: Place = .school
        var goals: [Goal] = [Goal(place: home, title: "Home", icon: "house.fill"), Goal(place: school, title: school.short, icon: "graduationcap.fill")]
        if go.dest != home && go.dest != school { goals.append(Goal(place: go.dest, title: destWord, icon: "mappin")) }
        return VStack(alignment: .leading, spacing: 6) {
            Text("GOING TO").font(DS.caption).tracking(0.8).foregroundStyle(DS.secondary).accessibilityHidden(true)
            HStack(spacing: DS.s8) {
                ForEach(goals) { g in
                    let on: Bool = go.dest == g.place
                    Button { goTo(g.place) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: g.icon).font(.footnote.weight(.semibold))
                            Text(g.title).font(DS.bodyStrong).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .foregroundStyle(on ? DS.onAccent : DS.text)
                        .padding(.horizontal, 14).frame(minHeight: DS.hit)
                        .background(on ? AnyShapeStyle(DS.accent) : AnyShapeStyle(DS.surface3), in: Capsule())
                    }
                    .buttonStyle(DSPressStyle())
                    .accessibilityLabel(on ? "Going to \(g.title)" : "Go to \(g.title) instead")
                    .accessibilityAddTraits(on ? [.isSelected, .isHeader] : [])
                }
                Spacer(minLength: 0)
            }
        }
    }

    private struct Goal: Identifiable {
        let place: Place
        let title: String
        let icon: String
        var id: String { place.key }
    }

    private func goTo(_ p: Place) {
        guard p != go.dest else { return }
        live.go(to: nil)
        if p == .home || p == .school {
            let d: Direction = p == .school ? .toSchool : .home
            if trip.direction != d { trip.pick(d) }
        }
        go.retarget(p)
    }

    /// (0.49.0) Leave now / in 10 / in 20 min: the DS segmented control.
    private var leaveSwitch: some View {
        let all: [Nearby.Leave] = Nearby.Leave.allCases
        let picked: Binding<Int> = Binding(get: { all.firstIndex(of: store.leave) ?? 0 }, set: { i in
            if all.indices.contains(i) { store.choose(all[i]) }
        })
        return DS.Segmented(options: all.map(\.title), selected: picked)
    }

    private var rangeWord: String {
        let km: Double = store.radius / 1000
        return km == km.rounded() ? "\(Int(km)) km" : String(format: "%.1f km", km)
    }

    /// What the line over the list says (`Nearby.statusLine`): never "No bus or train" while the planner didn't
    /// answer, or while your trip has a way.
    private var statusText: (text: String, asking: Bool)? {
        var sit: Nearby.Situation = store.situation
        sit.located = here != nil
        return Nearby.statusLine(sit, range: rangeWord)
    }

    @ViewBuilder private var status: some View {
        if let line = statusText {
            statusLine(spinner: line.asking, line.text)
        }
    }

    private func statusLine(spinner: Bool, _ text: String) -> some View {
        HStack(spacing: DS.s8) {
            if spinner { ProgressView().controlSize(.small).tint(DS.accentText) }
            Text(text).font(DS.footnote).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ o: Nearby.Option, _ w: NearbyStore.Way) -> some View {
        let name: String = Fmt.stop(w.group.name)
        let tg: [Nearby.Tag] = store.badges[o.id]?.tags ?? []
        let deps: [DoorTrip] = store.departures(o.id)
        var seen = Set<String>()
        let lines: [Ride] = deps.map(\.first).filter { seen.insert($0.line).inserted }
        let behind: String? = behindWords(o)
        let sooner: String? = soonerLine.flatMap { $0.id == o.id ? $0.text : nil }
        let sureText: String = o.sure.map(NearbyCards.onTimeWords) ?? ""
        let estimate: String? = o.sure.flatMap(NearbyCards.estimateWord)
        // (0.42.2) a way overnight or much later: with its day, no tags
        let day: String? = Nearby.dayWord(o.arrival, now: Date(), calendar: Calendar.current)
        let arriveText: String = (day.map { $0 + " " } ?? "") + Fmt.hhmm(o.arrival)
        let tagWords: String = tg.map { $0.rawValue + ", " }.joined()
        let lead: String = (sooner.map { ", " + $0 } ?? "") + (behind.map { ", \($0) later than the fastest" } ?? "")
        let spoken: String = "\(name), \(tagWords)\(o.walk) minutes walk, leaves \(Fmt.hhmm(o.departure)), there \(arriveText), \(sureText)\(estimate.map { ", " + $0 } ?? "")\(lead)"
        return HStack(alignment: .center, spacing: DS.s12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(name).font(DS.bodyStrong).foregroundStyle(DS.text).lineLimit(1).minimumScaleFactor(0.8)
                    ForEach(tg, id: \.self) { NearbyTagChip(tag: $0) }
                    // (0.43.1) "+84 min" (later than the fastest) instead of a bare "later"
                    if let b = behind {
                        Text(b).font(DS.caption).monospacedDigit().foregroundStyle(DS.secondary).lineLimit(1).fixedSize()
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(DS.surface3, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    } else if !o.ranked {
                        Text("later").font(DS.caption).foregroundStyle(DS.secondary)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(DS.surface3, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
                HStack(spacing: 4) {
                    Text(NearbyCards.walkWords(o.walk) + " ·").font(DS.footnote).foregroundStyle(DS.secondary).lineLimit(1).fixedSize()
                    ForEach(Array(lines.prefix(3).enumerated()), id: \.offset) { _, r in
                        DSLinePill(line: r.isTrain ? Transit.trainLabel(r.line) : r.line, train: r.isTrain)
                    }
                    Text("· leaves \(Fmt.hhmm(o.departure))").font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    // (0.42.8) how late it leaves, by live times
                    if let f = store.bestTrip(o.id)?.first {
                        let sh: NearbyLive.Shown = NearbyLive.shown(departure: f.departure, scheduled: f.scheduledDeparture, live: f.live, cancelled: f.cancelled)
                        if sh.late {
                            Text(sh.word).font(DS.footnoteStrong).monospacedDigit().foregroundStyle(DS.warning).lineLimit(1).fixedSize()
                        }
                    }
                }
                if let s = sooner {
                    Text(s).font(DS.footnoteStrong).monospacedDigit().foregroundStyle(DS.accentText).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                if let d = day {
                    Text(d).font(DS.footnoteStrong).foregroundStyle(DS.secondary)
                }
                Text(Fmt.hhmm(o.arrival)).font(DS.bigNumber).monospacedDigit().foregroundStyle(o.ranked ? DS.text : DS.secondary)
                if !sureText.isEmpty {
                    Text(sureText).font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary).lineLimit(1).fixedSize()
                }
                if let e = estimate {
                    Text(e).font(DS.caption).foregroundStyle(DS.secondary).lineLimit(1).fixedSize()
                }
            }
            .layoutPriority(1)
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .overlay(alignment: .top) { Rectangle().fill(DS.divider).frame(height: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.isButton)
    }
}

/// A stop on the map (0.42.15): a small dot, gold or green when it's tagged and grey else (its card is by it, over the
/// map); a small grey ring while it's asked, a grey dot for a stop not planned from yet (tap it to check), a smaller
/// one when there's no way from it.
struct NearbyStopMark: View {
    enum Look: Equatable { case ready, pending, unasked, none }
    let state: Look
    let fill: Color
    var selected = false

    var body: some View {
        ZStack {
            switch state {
            case .ready:
                Circle().fill(fill).frame(width: 12, height: 12)
                    .overlay(Circle().stroke(Color(hex: 0x0B0C0E), lineWidth: 2))
            case .pending:
                Circle().fill(DS.surface3).frame(width: 14, height: 14)
                Circle().stroke(DS.legQuiet, lineWidth: 2).frame(width: 14, height: 14)
            case .unasked:
                Circle().fill(DS.legQuiet.opacity(0.7)).frame(width: 12, height: 12)
                    .overlay(Circle().stroke(DS.surface, lineWidth: 1.5))
            case .none:
                Circle().fill(DS.legQuiet.opacity(0.7)).frame(width: 9, height: 9)
            }
        }
        .frame(width: 14, height: 14)
        .scaleEffect(selected ? 1.3 : 1)
        .contentShape(Circle().inset(by: -6))
    }
}

/// "Fastest" (gold), "Surest" (green).
struct NearbyTagChip: View {
    let tag: Nearby.Tag
    static let gold = Color(hex: NearbyCards.color(.fastest))
    static let green = Color(hex: NearbyCards.color(.surest))
    var body: some View {
        let fill: Color = tag == .fastest ? Self.gold : tag == .surest ? Self.green : DS.surface3
        let ink: Color = tag == .slower ? DS.secondary : Color(hex: 0x10140F)
        Text(tag.rawValue)
            .font(DS.caption)
            .foregroundStyle(ink)
            .lineLimit(1)
            .fixedSize()                     // (0.42.8) never "Fastes / t": the row's other text gives way first
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(fill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .layoutPriority(2)
    }
}

/// (0.42.15) A stop's mini card on the map (design M4b): its lines and "leave 10:41 · 9 min walk", "arrive 12:07"
/// with how sure beside it ("92% on time", "estimate" when it isn't from your own rides), and the tags row (FASTEST,
/// SUREST; both when one way is both). Fixed sizes (`NearbyCards.cardWidth` and heights), so the layout's boxes hold:
/// the walk words give way first (cut off), the time and the % never.
struct NearbyMiniCard: View {
    let lines: [(String, Bool)]
    /// (0.43.1) Its row's other lines: "+1".
    var more: Int = 0
    let leave: String
    let arrive: String
    let sure: Nearby.Sure?
    let badge: NearbyCards.Badge
    let ranked: Bool
    /// (0.42.18) Its bus is often full then: OFTEN FULL in the tags row (FULL when all three wouldn't fit).
    var oftenFull = false
    /// (0.43.1) "+84 min": how much later than the fastest it gets you there, in the tags row.
    var behind: String? = nil

    var body: some View {
        let edge: NearbyCards.Edge = NearbyCards.edge(badge)
        let stroke: Color = Color(hex: NearbyCards.color(edge))
        let radius: CGFloat = 10
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                    Text(l.0).font(.system(size: 10, weight: .bold)).monospacedDigit()
                        .foregroundStyle(DS.onMode(train: l.1, line: l.0)).lineLimit(1).fixedSize()
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(DS.mode(train: l.1, line: l.0), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                if more > 0 {
                    Text("+\(more)").font(.system(size: 10, weight: .bold)).monospacedDigit().foregroundStyle(DS.secondary)
                        .lineLimit(1).fixedSize()
                        .accessibilityLabel("and \(more) more line\(more > 1 ? "s" : "")")
                }
                Text(leave).font(.system(size: 10.5)).monospacedDigit().foregroundStyle(DS.secondary)
                    .lineLimit(1).truncationMode(.tail).layoutPriority(-1)
            }
            HStack(alignment: .center, spacing: 6) {
                Text("arrive " + arrive).font(.system(size: 15, weight: .bold)).monospacedDigit()
                    .foregroundStyle(ranked ? DS.text : DS.secondary)
                    .lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 6)
                if let s = sure {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(NearbyCards.onTimeWords(s)).font(.system(size: 10, weight: .medium)).monospacedDigit()
                            .foregroundStyle(DS.secondary).lineLimit(1)
                        if let e = NearbyCards.estimateWord(s) {
                            Text(e).font(.system(size: 9)).foregroundStyle(DS.secondary).lineLimit(1)
                        }
                    }
                    .fixedSize()
                }
            }
            if badge.tagged || oftenFull || behind != nil {
                ViewThatFits(in: .horizontal) {
                    tags(full: "OFTEN FULL")
                    tags(full: "FULL")
                }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DS.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(stroke, lineWidth: CGFloat(NearbyCards.edgeWidth(edge))))
        .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
        .dynamicTypeSize(.large)            // (fixed sizes: the boxes the layout made hold)
    }
}

extension NearbyMiniCard {
    /// The tags row: FASTEST, SUREST, and (0.42.18) the busy tag.
    fileprivate func tags(full: String) -> some View {
        HStack(spacing: 4) {
            if let b = behind { NearbyMiniTag(text: b.uppercased(), fill: DS.surface3, ink: DS.text) }
            if badge.fastest { NearbyMiniTag(text: "FASTEST", fill: NearbyTagChip.gold) }
            if badge.surest { NearbyMiniTag(text: "SUREST", fill: NearbyTagChip.green) }
            if oftenFull { NearbyMiniTag(text: full, fill: NearbyMiniTag.busy) }
        }
    }
}

/// FASTEST / SUREST on a mini card: one line, never cut.
struct NearbyMiniTag: View {
    /// (0.42.18) OFTEN FULL: a soft amber, the dark text on it as on the others.
    static let busy = Color(hex: 0xF3C08A)
    let text: String
    let fill: Color
    var ink: Color = Color(hex: 0x10140F)
    var body: some View {
        Text(text).font(.system(size: 9, weight: .heavy)).monospacedDigit().foregroundStyle(ink)
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(fill, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

/// A stop's card folded to its line and arrival ("158 19:47") where there's no room for the card (0.43.1: never a card
/// jammed against the edge).
struct NearbyMiniPill: View {
    var line: (String, Bool)? = nil
    let text: String
    let edge: NearbyCards.Edge
    var body: some View {
        HStack(spacing: 4) {
            if let l = line {
                Text(l.0).font(.system(size: 10, weight: .bold)).monospacedDigit()
                    .foregroundStyle(DS.onMode(train: l.1, line: l.0)).lineLimit(1).fixedSize()
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(DS.mode(train: l.1, line: l.0), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            Text(text).font(.system(size: 13, weight: .bold)).monospacedDigit().foregroundStyle(DS.text)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(DS.surface, in: Capsule())
            .overlay(Capsule().stroke(Color(hex: NearbyCards.color(edge)), lineWidth: CGFloat(NearbyCards.edgeWidth(edge))))
            .shadow(color: .black.opacity(0.25), radius: 4, y: 1)
            .dynamicTypeSize(.large)
    }
}

/// The lines under the cards: from you to each stop with a way (solid in its colour when tagged, dashed grey else),
/// stopping short of your dot and of the stop's; and each card's leader line to its dot.
struct NearbyCardLines: View {
    let you: NearbyCards.Point?
    let items: [NearbyCards.Item]
    let placed: [NearbyCards.Placed]
    let edges: [String: NearbyCards.Edge]

    var body: some View {
        Canvas { ctx, _ in
            if let y = you {
                // (0.43.1) one walk line to each place on the screen (two rows at one spot: one line)
                var drawnTo = Set<String>()
                for i in items where drawnTo.insert("\(Int(i.at.x.rounded())),\(Int(i.at.y.rounded()))").inserted { walk(ctx, from: y, to: i) }
            }
            for p in placed {
                guard let l = p.leader, let i = items.first(where: { $0.id == p.id }) else { continue }
                // (0.43.1) short, from the card's nearest point to the edge of its dot (never over the dot)
                let dx: Double = i.at.x - l.x, dy: Double = i.at.y - l.y
                let d: Double = (dx * dx + dy * dy).squareRoot()
                guard d > NearbyCards.dotRadius + 1 else { continue }
                let k: Double = (d - NearbyCards.dotRadius) / d
                var path = Path()
                path.move(to: CGPoint(x: l.x, y: l.y))
                path.addLine(to: CGPoint(x: l.x + dx * k, y: l.y + dy * k))
                let e: NearbyCards.Edge = edges[p.id] ?? .plain
                ctx.stroke(path, with: .color(Color(hex: NearbyCards.color(e))), lineWidth: 1.5)
            }
        }
    }

    private func walk(_ ctx: GraphicsContext, from y: NearbyCards.Point, to i: NearbyCards.Item) {
        let dx: Double = i.at.x - y.x, dy: Double = i.at.y - y.y
        let d: Double = (dx * dx + dy * dy).squareRoot()
        let start: Double = NearbyCards.youRadius * 0.45, end: Double = NearbyCards.dotRadius
        guard d > start + end + 2 else { return }
        let ux: Double = dx / d, uy: Double = dy / d
        var path = Path()
        path.move(to: CGPoint(x: y.x + ux * start, y: y.y + uy * start))
        path.addLine(to: CGPoint(x: i.at.x - ux * end, y: i.at.y - uy * end))
        let e: NearbyCards.Edge = edges[i.id] ?? .plain
        let c: Color = Color(hex: NearbyCards.color(e))
        if NearbyCards.walkDashed(e) {
            ctx.stroke(path, with: .color(c.opacity(0.8)), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [4, 4]))
        } else {
            ctx.stroke(path, with: .color(c), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
    }
}

/// On Fastest trip's cards: back to the stops around you.
struct NearbyOpenButton: View {
    let action: () -> Void
    var body: some View {
        DSQuietButton(title: "All stops around you", icon: "map.circle", full: true, action: action)
            .accessibilityHint("Every stop you could walk to, with when you’d be there from each")
    }
}
