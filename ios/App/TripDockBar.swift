import CoreLocation
import SwiftUI

/// (0.45.0) Where the one dock is and what it holds: the trip you picked (idle, docked), the ride made smaller, or the
/// change while you look around. The root sets it (`RootView`); every sheet that keeps the dock in its bottom inset
/// (`tripDockInset`) reads it, so the dock stays in sight over Settings, What to wear, a stop and Friends. Nil: no dock.
struct TripDockSlot {
    /// (0.47.0) `planned`: a trip planned for later (by a train's time, Be there by), waiting as Picked (`DockPlanned`).
    enum Mode: Equatable { case trip, ride, change, planned }
    var mode: Mode
    /// The ride screen again (the ride made smaller), and the change screen again (looking around at a change).
    var openRide: () -> Void = {}
    var openChange: () -> Void = {}
    /// (0.47.0) The planned trip, open (Planned trips).
    var openPlanned: () -> Void = {}
}

private struct TripDockSlotKey: EnvironmentKey {
    static let defaultValue: TripDockSlot? = nil
}

extension EnvironmentValues {
    var tripDock: TripDockSlot? {
        get { self[TripDockSlotKey.self] }
        set { self[TripDockSlotKey.self] = newValue }
    }
}

/// (0.48.0) The sheets on screen that keep the dock in sight (`TripDockInset` in a presented sheet), and the ask to close
/// them: a sheet the root puts up (the open trip, the planned trip) waits until they have gone (`OpenTrip.step`), so a
/// tap on the dock in a stop's sheet opens the trip instead of doing nothing.
@MainActor
final class DockSheets: ObservableObject {
    static let shared = DockSheets()
    @Published private(set) var up = 0
    @Published private(set) var closeAsk = 0
    func appeared() { up += 1 }
    func gone() { up = max(0, up - 1) }
    func closeAll() { closeAsk += 1 }
}

/// (0.52.4) The trip dock's height, opened in place over the home map (`DockSheet`): the dock, medium, large; and the
/// grabber's drag while the finger is down. Presentation only: the watching stays `GoStore`'s.
@MainActor
final class DockSheetStore: ObservableObject {
    static let shared = DockSheetStore()
    @Published var state = DockSheet.State()
    @Published var drag: CGFloat = 0
    var detent: DockSheet.Detent { state.detent }

    func open() { withAnimation(DS.move) { state = DockSheet.open(state); drag = 0 } }
    func tap() { withAnimation(DS.move) { state = DockSheet.tap(state); drag = 0 } }
    func dragged(_ t: CGFloat) { drag = t }
    func let_go(_ t: CGFloat, _ predicted: CGFloat) {
        withAnimation(DS.move) { state = DockSheet.drag(state, translation: Double(t), predicted: Double(predicted)); drag = 0 }
    }
    func reset() { if state != DockSheet.reset() || drag != 0 { withAnimation(DS.move) { state = DockSheet.reset(); drag = 0 } } }
}

/// (0.48.0) × in the dock: "07:12 trip cleared · Undo" for a few seconds (`OpenTrip.undoOnClear`); Undo docks the same
/// trip again, watched as before.
@MainActor
final class DockUndo: ObservableObject {
    static let shared = DockUndo()
    struct Pending: Identifiable {
        let id = UUID()
        let text: String
        let snap: GoStore.Snapshot
    }
    @Published private(set) var pending: Pending?
    func offer(_ text: String, _ snap: GoStore.Snapshot) { pending = Pending(text: text, snap: snap) }
    func undo() {
        guard let p = pending else { return }
        pending = nil
        withAnimation(DS.move) { GoStore.shared.reopen(p.snap) }
    }
    func done(_ id: UUID) { if pending?.id == id { pending = nil } }
    func drop() { pending = nil }
}

/// (0.45.0) The dock in a sheet's bottom inset (one shared inset): the sheet's content ends above it, nothing under it.
/// (0.48.0) Over the dock, the Undo toast after ×. In a presented sheet it counts itself (`DockSheets`) and closes when
/// the root asks (to open the trip or the planned trip over the tabs: never a sheet over a sheet).
struct TripDockInset: ViewModifier {
    /// A sheet's root (not a tab's): it counts itself and closes when asked.
    var inSheet = true
    /// (0.52.4) The Trips tab's own: the dock opens in place here, over its map (`DockSheet`).
    var inPlace = false
    @Environment(\.tripDock) private var slot
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var go: GoStore
    @EnvironmentObject private var trip: TripManager
    @ObservedObject private var sheets = DockSheets.shared
    @ObservedObject private var undo = DockUndo.shared
    @State private var counted = false

    init(inSheet: Bool = true, inPlace: Bool = false) { self.inSheet = inSheet; self.inPlace = inPlace }

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: DS.s8) {
                if let p = undo.pending, !go.isOpen, trip.phase == .idle {
                    DS.Toast(text: p.text, undo: { undo.undo() }, seconds: OpenTrip.undoSeconds, done: { undo.done(p.id) })
                        .padding(.horizontal, DS.edge)
                        .id(p.id)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if slot != nil { TripDockBar(inPlaceHere: inPlace).transition(.move(edge: .bottom).combined(with: .opacity)) }
            }
        }
        .animation(DS.move, value: slot?.mode)
        .animation(DS.quick, value: undo.pending?.id)
        .onAppear { if inSheet && !counted { counted = true; sheets.appeared() } }
        .onDisappear { if counted { counted = false; sheets.gone() } }
        .onChange(of: sheets.closeAsk) { _, _ in if counted { dismiss() } }
    }
}

extension View {
    /// Keeps the trip dock in sight at the bottom of this sheet (`TripDockInset`). (0.48.0) `inSheet: false` for a tab's
    /// own page (it isn't a sheet that closes for the open trip).
    func tripDockInset(inSheet: Bool = true, inPlace: Bool = false) -> some View { modifier(TripDockInset(inSheet: inSheet, inPlace: inPlace)) }
}

/// (0.43.5) The trip dock: the trip you picked, in one bar at the bottom, like a music app's mini player. Fastest trip
/// made small: its watching runs on behind it (`GoStore`), the ride screen takes over by itself once you're on board,
/// "I'm on it" starts it by hand, a tap (or a swipe up) opens the whole trip, × lets it go. What it says is `TripDock`'s.
/// (0.45.0) The one bar for the whole trip: it is also the ride made smaller (it replaces the ride bar) and the change
/// while you look around (it replaces the change bar). Over the home and every sheet that keeps it (`tripDockInset`).
struct TripDockBar: View {
    @EnvironmentObject var go: GoStore
    @EnvironmentObject var trip: TripManager
    @EnvironmentObject var ns: NSStore
    @EnvironmentObject var live: LiveStore
    @EnvironmentObject var near: NearMe
    @Environment(\.tripDock) private var slot
    /// (0.48.0) Walk there (the arrows), from the dock.
    @State private var walkTo: WalkTarget?
    /// (0.52.5) "I'm on another bus": the short list, opened by hand (for this trip).
    @State private var picking: String?
    @ObservedObject private var nearby = DockNearby.shared
    @ObservedObject private var sheet = DockSheetStore.shared
    @ObservedObject private var sheets = DockSheets.shared
    /// (0.54.9) Each new position redraws the dock (the walker moves with it), on every way into the dock.
    @ObservedObject private var walker = DockWalker.shared
    /// (travel S6a) Each new dock frame redraws it (the at-stop bit, the state and the ask are the core's).
    @ObservedObject private var travel: TravelHost = TravelHost.shared
    /// (0.52.4) This dock is the Trips tab's: it opens in place here (elsewhere it stays the dock and opens on Trips).
    var inPlaceHere = false

    /// (0.52.4) The trip in the dock, opened in place (medium or large): the stop card or the whole trip over the home map.
    private var openInPlace: Bool { inPlaceHere && (slot?.mode ?? .trip) == .trip && sheet.detent != .dock }

    var body: some View {
        Group {
            if openInPlace { inPlace } else { docked }
        }
        .onChange(of: slot?.mode) { _, m in if m != .trip { sheet.reset() } }
        .onChange(of: go.isOpen && go.docked) { _, d in if !d { sheet.reset() } }
        .fullScreenCover(item: $walkTo) { WalkGuideView(target: $0) { _ in walkTo = nil } }
        // (0.54.9) a dock that opens (after a restart, from Take, from the chosen trip page) starts from the newest fix
        .onAppear { for l in [go.here, near.position, trip.lastFix].compactMap({ $0 }) { walker.seen(l) } }
        .onChange(of: go.here) { _, l in if let l { walker.seen(l) } }
    }

    private var docked: some View {
        TimelineView(.periodic(from: .now, by: 15)) { tl in
            switch slot?.mode {
            case .ride?: DockRide(open: slot?.openRide ?? {}, now: tl.date)
            case .change?: DockChange(open: slot?.openChange ?? {}, now: tl.date)
            case .planned?: DockPlanned(open: slot?.openPlanned ?? {}, now: tl.date)
            default: bar(now: tl.date)
            }
        }
        // (0.43.5, big text) the bar takes its whole height (the safe-area inset reserves it, the home moves up), and its
        // words stop growing where three short lines still fit
        .fixedSize(horizontal: false, vertical: true)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.horizontal, DS.edge)
        .padding(.top, 6).padding(.bottom, 4)
        .offset(y: sheet.drag < 0 ? sheet.drag * 0.3 : 0)
        .gesture(DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { v in if (slot?.mode ?? .trip) == .trip { sheet.dragged(v.translation.height) } }
            .onEnded { v in
                if (slot?.mode ?? .trip) == .trip {
                    if v.predictedEndTranslation.height < -40 || v.translation.height < -40 { prepareInPlace() }
                    sheet.let_go(v.translation.height, v.predictedEndTranslation.height)
                } else if v.translation.height < -40 { open() }
            })
    }

    /// (0.52.4) The dock opened in place: medium (the stop card, its wait and options) or large (the whole trip), over the
    /// same home map. Its grabber: a tap back to the dock (and again open), a drag between the heights; down from medium,
    /// the dock.
    private var inPlace: some View {
        let h: CGFloat = CGFloat(DockSheet.fraction(sheet.detent) ?? 0.382) * UIScreen.main.bounds.height
        return VStack(spacing: 0) {
            Capsule().fill(DS.secondary.opacity(0.6)).frame(width: 36, height: 5)
                .frame(maxWidth: .infinity, minHeight: DS.hit)
                .contentShape(Rectangle())
                .onTapGesture { sheet.tap() }
                .accessibilityElement()
                .accessibilityLabel("Back to the dock")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { sheet.tap() }
                .accessibilityAdjustableAction { d in
                    switch d {
                    case .increment: sheet.let_go(-60, -60)
                    case .decrement: sheet.let_go(60, 60)
                    @unknown default: break
                    }
                }
                .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .global)
                    .onChanged { v in sheet.dragged(v.translation.height) }
                    .onEnded { v in sheet.let_go(v.translation.height, v.predictedEndTranslation.height) })
            GoViewNew(inPlace: sheet.detent)
        }
        .frame(height: max(200, h - (sheet.drag > 0 ? sheet.drag : sheet.drag * 0.3)))
        // (0.55.0, T2) all the way up it is the chosen trip page, on its own surface; (0.54.17) half open too
        .background(sheet.detent == .large && go.best != nil || chosenInPlace ? DS.surface : DS.page,
                    in: UnevenRoundedRectangle(topLeadingRadius: DS.dockRadius, topTrailingRadius: DS.dockRadius, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 12, y: -2)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    /// (0.54.17) Medium shows the chosen trip page as large does (`GoViewNew.showsChosen`): a trip, not arrived, not on board.
    private var chosenInPlace: Bool {
        guard let b = go.best, !go.arrived else { return false }
        return b.first.fromId != "onboard"
    }

    /// (0.52.4) Opening in place from another tab or a sheet: the Trips tab first (its map is the one under it).
    private func prepareInPlace() {
        if sheets.up > 0 { sheets.closeAll() }
        if TabStore.shared.tab != .trips { TabStore.shared.open(.trips) }
    }

    /// (0.48.0) Walk there from the dock: to the first stop, with the arrows, while it's time to go.
    private func walkTarget(_ t: DoorTrip) -> WalkTarget? {
        let f: Ride = t.first
        guard f.walkBefore > 0, f.fromId != "onboard", let a = f.fromLat, let o = f.fromLon else { return nil }
        let saved: Bool = go.asOf != nil
        // (0.54.9) the stop by its own name ("Veghel, Busstation", not "Veghel"), as the dock's button says it
        return WalkTarget(name: DockLine.stopName(f.fromStop), lat: a, lon: o, rail: f.isTrain,
                          catchText: saved ? nil : "the \(GoStore.what(f)) at \(Fmt.hhmm(f.departure))", leaves: saved ? nil : f.departure,
                          spot: WalkTarget.spotOf(f, f.isTrain ? ns.rail(f) : nil))
    }

    /// A tap or a swipe up: the whole trip (`GoStore.expand`), the ride screen, or the change screen.
    private func open() {
        switch slot?.mode {
        case .ride?: slot?.openRide()
        case .change?: slot?.openChange()
        case .planned?: slot?.openPlanned()
        // (0.52.4) in place, over the home map (it was the whole trip as a sheet with a map of its own)
        default: prepareInPlace(); sheet.open()
        }
    }

    private func state(_ t: DoorTrip?, now: Date) -> TripDock.State {
        var i = TripDock.Input(docked: go.docked, leave: t?.start.timeIntervalSince1970,
                               departure: (go.dockedDeparture ?? t?.first.departure)?.timeIntervalSince1970, now: now.timeIntervalSince1970)
        i.seen = go.seen != nil || go.onBoard != nil
        i.riding = trip.phase != .idle
        i.ended = go.arrived || !go.watching
        // (travel S6a, SPEC 4.12) at the stop, may be late, gone and no location are the dock machine's (`frame.dock`),
        // the one the chosen page reads too (dock-14, INV-26), while it watches (stopped: ended, as `i.ended`); before
        // its first look: no at-stop, no "may be late", and never gone by the clock alone (INV-25)
        if !i.riding, go.docked, let d = DockRead.frame(t) { return DockRead.shown(d) }
        let own: TripDock.State = TripDock.state(i)
        return !i.riding && go.docked ? DockLook.beforeLook(own) : own
    }

    /// (0.52.5) What the dock asks now (`BoardAsk`): nothing new, "On the 306 now?", or the short list.
    private func askInput(_ t: DoorTrip, _ s: TripDock.State, now: Date) -> BoardAsk.Input {
        let f: Ride = t.first
        let own = BoardAsk.Vehicle(tripId: f.tripId, line: f.line, isTrain: f.isTrain, headsign: f.headsign)
        var i = BoardAsk.Input(own: own, departure: (go.dockedDeparture ?? f.departure).timeIntervalSince1970, now: now.timeIntervalSince1970)
        i.riding = trip.phase != .idle
        let asks: [TripDock.State] = [.watching, .boarding, .leaveSoon, .atStop]
        i.docked = go.docked && asks.contains(s)
        i.standing = go.standing != nil
        if let a = f.fromLat, let o = f.fromLon, let h = go.here ?? near.position {
            i.stopMetres = h.distance(from: CLLocation(latitude: a, longitude: o))
        }
        // (travel S6a) at its stop as the dock machine has it (enter 120 m, leave 200 m; INV-26)
        i.atStop = DockRead.frame(t)?.atStop ?? (s == .atStop)
        i.seen = go.seen != nil || go.onBoard != nil
        i.moving = nearby.freshMoving(now: now)
        i.vehicles = nearby.freshVehicles(now: now)
        // (travel S3a, dock-11, Android parity) the vehicle the gate sees you board (`GoStore.seen`, its boardingVehicle):
        // another trip than the docked one asks which one with it first, never "On the <planned line> now?"
        i.boarding = go.seen.map { BoardAsk.Vehicle(tripId: $0.tripId, line: $0.line, isTrain: $0.isTrain) }
        return i
    }

    private func askNow(_ t: DoorTrip?, _ i: BoardAsk.Input?) -> BoardAsk.Prompt {
        guard let t, let i else { return .nothing }
        return shownAsk(i, t)
    }

    private func shownAsk(_ i: BoardAsk.Input, _ t: DoorTrip) -> BoardAsk.Prompt {
        guard i.docked, !i.riding, !i.standing else { return .nothing }
        if picking == t.id || !go.gateAsk.isEmpty { return .pick }      // (travel S2a) the start gate asks "Which one?"
        // (travel S6a) the dock machine's ask, the one the chosen page shows
        if let d = DockRead.frame(t) { return DockRead.ask(d) }
        return BoardAsk.prompt(i)
    }

    /// (travel S2a) The rows of the list: the start gate's "Which one?" (`GoStore.gateAsk`, in its order) while it asks,
    /// else the buses and trains around you (`BoardAsk.rows`).
    private func askRows(_ i: BoardAsk.Input, _ t: DoorTrip) -> [BoardAsk.Row] {
        guard !go.gateAsk.isEmpty else { return BoardAsk.rows(i) }
        return go.gateAsk.map { v in
            BoardAsk.Row(vehicle: BoardAsk.Vehicle(tripId: v.tripId, line: v.line, isTrain: v.isTrain), yours: v.tripId == t.first.tripId)
        }
    }

    /// "Yes, I'm on it", or a row of the list: its own bus starts the trip by hand (as "I'm on it"); another one starts
    /// from on board, planned on from it (as "I'm on this one" on the map). (travel S2a) A row of the gate's "Which one?"
    /// is the gate's answer (`GoStore.pickGate`).
    /// (travel S2b, SPEC 4.6 rule 8, dock-12) Every row through the gate's `byHand`: your trip's row is near only when its
    /// bus is near you (`BoardAsk.near`; 0.54.3 took it as near always, so "Start anyway?" never came, whatever its stop's
    /// distance); another one is listed within `BoardAsk.around` of you, so near, and planned on from where you are.
    private func startOn(_ r: BoardAsk.Row, _ t: DoorTrip) {
        picking = nil
        let v = r.vehicle
        let own: Bool = r.yours || v.tripId == t.first.tripId
        // TC: hand S2b
        if own { go.startByHand(t, seen: BoardAsk.near(metres: v.metres, isTrain: v.isTrain)); return }
        guard StartLook.byHand(key: v.tripId, line: v.line, isTrain: v.isTrain, near: true) else { return }
        HomeActions.startOnBoardByHand(Vehicle(tripId: v.tripId, line: v.line, isTrain: v.isTrain), live: live, trip: trip, near: near)
    }

    @ViewBuilder private func bar(now: Date) -> some View {
        let t: DoorTrip? = go.best
        let s: TripDock.State = state(t, now: now)
        let input: BoardAsk.Input? = t.map { askInput($0, s, now: now) }
        let ask: BoardAsk.Prompt = askNow(t, input)
        // (0.54.0, D6) while you wait for it: the ring, the line and one button (`DockWait`)
        if let t, Self.waits.contains(s) {
            wait(t, s, input: input, ask: ask, now: now)
        } else {
            oldBar(t, s, input: input, ask: ask, now: now)
        }
    }

    /// (0.54.0) The states the D6 dock shows (the rest keep the bar: gone, ended, still finding it).
    private static let waits: [TripDock.State] = [.picked, .watching, .leaveSoon, .atStop, .boarding]

    /// (0.54.0, D6) The trip dock while you wait: the countdown ring ("Bus 305 at 14:05", "Leave in 15 min · home
    /// 15:34"), the trip as one line, and one green button for the next step (walk to the stop, or "Yes, I'm on it"
    /// once it asks), ⋯ for the rest, ×.
    @ViewBuilder private func wait(_ t: DoorTrip, _ s: TripDock.State, input: BoardAsk.Input?, ask: BoardAsk.Prompt, now: Date) -> some View {
        let f: Ride = t.first
        let line: String = f.isTrain ? Transit.trainLabel(f.line) : f.line
        let dep: Date = f.departure
        // (0.54.9) at the stop you board at: the walker waits at the end of the walk, the words and the ring are the
        // stop's ("At Veghel, Busstation", the minutes to the departure), the button never "Walk to …"
        // (travel S6a, SPEC 4.12) the at-stop bit, the ring's target, may be late and no location are the dock machine's
        // (`frame.dock`): the chosen page shows the same (dock-14, INV-26)
        let machine: TC.DockFrame? = DockRead.frame(t)
        let here: Bool = machine?.atStop ?? false
        let walkState: DockLine.Walk = Self.walkShown(walkNow(t, now: now), atStop: here)
        let shown: TripDock.State = s
        let target: Double = machine?.ring.map { Double($0.target) }
            ?? DockLine.ringTarget(state: shown, leave: t.start.timeIntervalSince1970, departure: dep.timeIntervalSince1970)
        let mins: Int = DockLine.minutes(target: target, now: now.timeIntervalSince1970)
        let atStop: Bool = shown == .atStop || shown == .boarding
        let noLocation: Bool = machine?.state == "needsLocation"
        let arrive: String = DockLine.arriveWord(home: go.dest == .home && live.custom == nil, place: go.dest.short)
        let leave: String = TripDock.leaveWords(leave: t.start.timeIntervalSince1970, now: now.timeIntervalSince1970, time: Fmt.hhmm(t.start))
        // (0.54.1) the stop by its own name ("Veghel, Busstation"), and where to stand there on the button ("Stop C")
        let info: RailInfo? = f.isTrain ? ns.rail(f) : nil
        let at: StopLabel.Where = StopLabel.make(kind: StopLabel.kind(isTrain: f.isTrain, line: f.line), stop: f.fromStop,
                                                 track: StopLabel.clean(info?.track) ?? f.platform,
                                                 planned: StopLabel.clean(info?.plannedTrack) ?? f.plannedPlatform)
        let stopName: String = DockLine.stopName(at.place.isEmpty ? f.fromStop : at.place)
        // (0.54.18) the button says only "Walk to Stop C": the stop's full name is in the words above it
        let walkWords: Bool = DockLine.primary(state: s, ask: ask, canWalk: go.standing == nil && walkTarget(t) != nil, hasNext: false,
                                               planned: false, atStop: here) == .walk
        // (0.54.24) "Bus 5 due · may be late", the later trip kept as the fallback ("· else 18:38")
        // (travel S6a) when the dock machine says may be late (never with a fresh live time, never gone meanwhile: INV-25)
        // ("At <stop>" only with the machine's at-stop bit: on the way it says where to go, INV-26)
        let late: Bool = machine?.state == "mayBeLate"
        let later: String? = go.others.first.map { Fmt.hhmm($0.first.departure) }
        let sub: String = late ? DockLook.lateSub(stop: stopName, arrive: arrive, time: Fmt.hhmm(trip.doorEnd(of: t)), next: later,
                                                  atStop: here)
            : DockLine.sub(state: shown, leave: leave, stop: stopName, arrive: arrive, time: Fmt.hhmm(trip.doorEnd(of: t)),
                           from: walkWords ? DockLine.stopName(stopName, spot: at.chip) : nil)
        let heading: String = late ? DueLeft.title(name: DockLine.name(line: line, isTrain: f.isTrain))
            : DockLine.title(line: line, isTrain: f.isTrain, time: Fmt.hhmm(dep))
        let chips: [DockWait.Chip] = t.rides.map { r in
            let l: String = r.isTrain ? Transit.trainLabel(r.line) : r.line
            let m: DSWords.Mode = DS.chipMode(train: r.isTrain, line: l)
            return DockWait.Chip(ride: DockLine.Ride(departure: r.departure.timeIntervalSince1970, arrival: r.arrival.timeIntervalSince1970,
                                                     label: DSWords.chipText(l, mode: m), isTrain: r.isTrain),
                                 fill: DS.mode(train: r.isTrain, line: l), ink: DS.onMode(train: r.isTrain, line: l), time: Fmt.hhmm(r.departure))
        }
        let spoken: String = DockLine.spoken(walk: f.walkBefore, stop: stopName,
                                             rides: t.rides.map { (line: $0.isTrain ? Transit.trainLabel($0.line) : $0.line, isTrain: $0.isTrain) },
                                             firstTime: Fmt.hhmm(dep), arrive: arrive, arriveTime: Fmt.hhmm(trip.doorEnd(of: t)))
        let walk: WalkTarget? = go.standing == nil ? walkTarget(t) : nil
        let p: DockLine.Primary = DockLine.primary(state: s, ask: ask, canWalk: walk != nil, hasNext: false, planned: false,
                                                   atStop: here)
        let title: String? = {
            // (travel S6a, dock-10, INV-28) no location: "Allow location", never "Stopped watching"
            if noLocation && p != .pick && p != .board { return DockRead.allowLocation }
            switch p {
            case .walk: return DockLine.walkTitle(stopName, spot: at.chip)
            case .board: return BoardAsk.yes
            case .onIt: return "I’m on the \(BoardAsk.name(line: line, isTrain: f.isTrain))"
            case .wait: return DockLine.waitTitle(line: line, isTrain: f.isTrain)
            default: return nil
            }
        }()
        let icon: String? = {
            if noLocation && p != .pick && p != .board { return "location" }
            switch p {
            case .walk: return "figure.walk"
            case .board: return f.isTrain ? "tram.fill" : "bus.fill"
            case .wait: return "clock"
            default: return nil
            }
        }()
        DockWait(minutes: mins, ringLabel: DockLine.ringSpoken(mins, atStop: atStop, time: Fmt.hhmm(Date(timeIntervalSince1970: target))),
                 ringTime: Fmt.hhmm(Date(timeIntervalSince1970: target)), ringAtStop: atStop,
                 title: heading, sub: sub, titleWarn: late,
                 leave: t.start.timeIntervalSince1970, end: trip.doorEnd(of: t).timeIntervalSince1970, endTime: Fmt.hhmm(trip.doorEnd(of: t)), now: now,
                 chips: chips, walk: walkState, lineLabel: spoken,
                 question: p == .board ? BoardAsk.question(line: line, isTrain: f.isTrain) : nil,
                 primaryTitle: title,
                 primaryIcon: icon,
                 primaryQuiet: p == .wait && !noLocation,
                 primary: {
                     if noLocation && p != .pick && p != .board { Self.openSettings(); return }
                     switch p {
                     case .walk: walkTo = walk
                     case .board, .onIt: go.startByHand(t) // TC: hand S2b
                     default: break
                     }
                 },
                 menu: menuItems(t, s, ask: ask, waiting: p == .wait),
                 open: open, clear: { clear(s) },
                 extra: hasExtra(t) ? AnyView(waitExtra(t)) : nil,
                 pick: p == .pick ? pickBlock(t, input) : nil)
            .animation(DS.quick, value: ask)
    }

    /// (travel S6a) The walker waits at the stop exactly when the dock machine says you are at it (one at-stop, INV-26):
    /// otherwise it walks (at the end of the walk, not waiting, when the walk alone would have put it there).
    static func walkShown(_ w: DockLine.Walk, atStop: Bool) -> DockLine.Walk {
        if atStop { return DockLine.Walk(walked: 1, ready: false, byPlace: w.byPlace, waiting: true) }
        guard w.waiting else { return w }
        return DockLine.Walk(walked: w.walked, ready: false, byPlace: w.byPlace, waiting: false)
    }

    /// (travel S6a, dock-10) "Allow location": the app's own page in Settings.
    @MainActor static func openSettings() {
        if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
    }

    /// (0.54.1) The walker: by how much of the distance to the first stop you've covered (the position the app already
    /// has; the start is the farthest seen for this trip), else by the clock; ready at the start before you leave.
    /// (0.54.9) The newest fix the app has (`DockWalker`, it redraws the dock), not the watching's last one; at the
    /// stop you board at, it waits there.
    private func walkNow(_ t: DoorTrip, now: Date) -> DockLine.Walk {
        let f: Ride = t.first
        let stop: GeoPoint? = f.fromLat.flatMap { a in f.fromLon.map { GeoPoint(lat: a, lon: $0) } }
        return walker.walk(trip: t.id, stop: stop, now: now.timeIntervalSince1970, leave: t.start.timeIntervalSince1970,
                           departure: f.departure.timeIntervalSince1970)
    }

    /// ⋯ : keep looking with the screen off (or stop it), "I'm on another bus", clear (with Undo).
    private func menuItems(_ t: DoorTrip, _ s: TripDock.State, ask: BoardAsk.Prompt, waiting: Bool = false) -> [DockWait.MenuItem] {
        var m: [DockWait.MenuItem] = []
        // (0.54.9) waiting at the stop: "I'm on the 305" stays one tap away (the button says it waits)
        if waiting {
            let f: Ride = t.first
            let line: String = f.isTrain ? Transit.trainLabel(f.line) : f.line
            m.append(.init(title: "I’m on the \(BoardAsk.name(line: line, isTrain: f.isTrain))", icon: f.isTrain ? "tram.fill" : "bus.fill") {
                go.startByHand(t) // TC: hand S2b
            })
        }
        if go.lookingOff != nil {
            m.append(.init(title: "Stop looking with the screen off", icon: "lock.open") { go.stopLookingOff() })
        } else if BackgroundLook.offers(watching: go.watching, riding: trip.phase != .idle, looking: false), s != .picked {
            m.append(.init(title: BackgroundLook.buttonTitle, icon: "lock.iphone") { go.keepLookingOff() })
        }
        if go.standing == nil, go.docked, ask != .pick {
            m.append(.init(title: BoardAsk.another(isTrain: t.first.isTrain), icon: t.first.isTrain ? "tram" : "bus") {
                withAnimation(DS.quick) { picking = t.id }
            })
        }
        m.append(.init(title: "Clear this trip", icon: "xmark.circle", role: .destructive) { clear(s) })
        return m
    }

    private func pickBlock(_ t: DoorTrip, _ input: BoardAsk.Input?) -> AnyView? {
        guard let i = input else { return nil }
        return AnyView(BoardAskBlock(prompt: .pick, own: i.own, rows: askRows(i, t), yes: { go.startByHand(t, seen: BoardAsk.ownNear(i)) }, // TC: hand S2b
                                     pick: { go.gateAsk.isEmpty ? startOn($0, t) : go.pickGate($0.vehicle.tripId) }, another: {},
                                     back: { withAnimation(DS.quick) { picking = nil } }, ink: DS.text))
    }

    private func hasExtra(_ t: DoorTrip) -> Bool {
        if go.standing != nil || go.lookingOff != nil { return true }
        return t.rides.contains { $0.isTrain && !ns.noticeLines($0, exit: Fmt.place($0.toStop)).isEmpty }
    }

    /// Under the line: "Looks like you're on the 305 · Yes / No" (`StandingWith`), the background look, NS's notices.
    @ViewBuilder private func waitExtra(_ t: DoorTrip) -> some View {
        VStack(alignment: .leading, spacing: DS.s8) {
            TrainNoticeLines(rides: t.rides, action: false, limit: 2)
            TrainNoticeLines(rides: t.rides, onlyAction: true)
            if let st = go.standing {
                let f: Ride = st.first
                HStack(spacing: 8) {
                    Text(StandingWith.question(line: f.isTrain ? Transit.trainLabel(f.line) : f.line, leaves: Fmt.hhmm(f.departure)))
                        .font(DS.subStrong).monospacedDigit().foregroundStyle(DS.text).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    pill("Yes", hint: "Starts the ride on it now") { go.standingYes() }
                    Button("No") { go.standingNo() }
                        .font(DS.subStrong).foregroundStyle(DS.text).frame(minWidth: DS.hit, minHeight: DS.hit)
                }
            } else if go.lookingOff != nil {
                Label(BackgroundLook.lookingTitle, systemImage: "lock.iphone").font(DS.footnote).foregroundStyle(DS.secondary)
            }
        }
    }

    @ViewBuilder private func oldBar(_ t: DoorTrip?, _ s: TripDock.State, input: BoardAsk.Input?, ask: BoardAsk.Prompt, now: Date) -> some View {
        // (0.44.0) drawn in the DS dock's shape (DS.Dock). (0.52.4, the colour rule) no green dock: filled green is for
        // the one primary action (its pill), the words say leave now
        let fill: Bool = false
        DS.Dock(tone: .plain, onClear: { clear(s) }) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 3) {
                    if let t {
                        Text("\(Fmt.hhmm(t.first.departure)) → \(Fmt.hhmm(trip.doorEnd(of: t)))").font(DS.bodyStrong).monospacedDigit()
                            .foregroundStyle(fill ? DS.onAccent : DS.text).lineLimit(1).minimumScaleFactor(0.8)
                        PickLines(trip: t, ink: fill ? DS.onAccent : DS.secondary)
                        Text(statusText(s, t, now: now)).font(DS.footnoteStrong).monospacedDigit()
                            .foregroundStyle(statusInk(s))
                            .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                        // (0.52.1) NS: a train of it ends early, is shorter, … ("Find another way" is under the bar)
                        TrainNoticeLines(rides: t.rides, ink: fill ? DS.onAccent : nil, action: false, limit: 2)
                        if s == .picked, t.first.walkBefore > 0 {
                            Text(walkWords(t)).font(DS.footnote).monospacedDigit()
                                .foregroundStyle(DS.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(go.error ?? "Finding your trip to \(go.dest.short)…").font(DS.sub).foregroundStyle(DS.text).lineLimit(2)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(minHeight: DS.hit)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the whole trip")
        } control: {
            if ask == .nothing { control(s, t) }
        } extra: {
            if let t, let i = input, ask != .nothing {
                BoardAskBlock(prompt: ask, own: i.own, rows: askRows(i, t), yes: { go.startByHand(t, seen: BoardAsk.ownNear(i)) }, // TC: hand S2b
                              pick: { go.gateAsk.isEmpty ? startOn($0, t) : go.pickGate($0.vehicle.tripId) }, another: { withAnimation(DS.quick) { picking = t.id } },
                              back: picking == t.id ? { withAnimation(DS.quick) { picking = nil } } : nil)
                    .transition(.opacity)
            } else {
                extra(s)
            }
        }
        .animation(DS.quick, value: ask)
    }

    /// × : the trip goes and its watching stops (as before); (0.48.0) with Undo for a few seconds while there was still a
    /// trip to watch (`OpenTrip.undoOnClear`).
    private func clear(_ s: TripDock.State) {
        let snap: GoStore.Snapshot? = OpenTrip.undoOnClear(s) ? go.snapshot() : nil
        let time: String? = go.best.map { Fmt.hhmm($0.first.departure) }
        withAnimation(.easeInOut(duration: 0.35)) { go.close(.cross) }
        if let snap { DockUndo.shared.offer(OpenTrip.clearedWords(time: time), snap) }
    }

    private func statusInk(_ s: TripDock.State) -> Color {
        // (0.54.0, D6) no green words in the dock: green fills only its one button
        return s == .gone || s == .boarding ? DS.warning : DS.text
    }

    private func walkWords(_ t: DoorTrip) -> String { "\(t.first.walkBefore) min walk to \(Fmt.place(t.first.fromStop))" }

    /// (0.43.5) Under the bar: "Looks like you're on the 305 (leaves 07:34) · Yes / No" (`StandingWith`), else the
    /// background look ("Keep looking with the screen off", or "Looking in the background · Stop").
    @ViewBuilder private func extra(_ s: TripDock.State) -> some View {
        let fill: Bool = false          // (0.52.4) no green dock
        let ink: Color = fill ? DS.onAccent : DS.accentText
        let text: Color = fill ? DS.onAccent : DS.text
        let walk: WalkTarget? = (s == .watching || s == .leaveSoon) && go.standing == nil ? go.best.flatMap { walkTarget($0) } : nil
        if let t = go.best { TrainNoticeLines(rides: t.rides, ink: fill ? ink : nil, onlyAction: true) }
        if let w = walk, let t = go.best {
                // (0.48.0) Walk there is in the dock: the arrows to the stop, one tap
                Button { walkTo = w } label: {
                    Label(s == .leaveSoon ? "Walk there" : "Walk there · \(walkWords(t))", systemImage: "figure.walk")
                        .font(DS.subStrong).monospacedDigit().foregroundStyle(ink)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: DS.hit, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Walk there: \(walkWords(t))")
                .accessibilityHint("The arrows to the stop")
        }
        extraLook(s, fill: fill, ink: ink, text: text)
    }

    @ViewBuilder private func extraLook(_ s: TripDock.State, fill: Bool, ink: Color, text: Color) -> some View {
        if let st = go.standing {
            let f: Ride = st.first
            HStack(spacing: 8) {
                Text(StandingWith.question(line: f.isTrain ? Transit.trainLabel(f.line) : f.line, leaves: Fmt.hhmm(f.departure)))
                    .font(DS.subStrong).monospacedDigit().foregroundStyle(text).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                pill("Yes", hint: "Starts the ride on it now", tone: fill ? .fill : .plain) { go.standingYes() }
                Button("No") { go.standingNo() }
                    .font(DS.subStrong).foregroundStyle(ink).frame(minWidth: DS.hit, minHeight: DS.hit)
            }
            .padding(.trailing, 10)
        } else if go.lookingOff != nil {
            HStack(spacing: 8) {
                Image(systemName: "lock.iphone").foregroundStyle(ink)
                Text(BackgroundLook.lookingTitle).font(DS.footnoteStrong).foregroundStyle(text)
                Spacer(minLength: 4)
                Button("Stop") { go.stopLookingOff() }
                    .font(DS.subStrong).foregroundStyle(ink).frame(minWidth: DS.hit, minHeight: DS.hit)
                    .accessibilityHint("Stops looking with the screen off")
            }
            .padding(.trailing, 10)
        } else if s == .watching || s == .boarding || s == .leaveSoon || s == .atStop,
                  BackgroundLook.offers(watching: go.watching, riding: trip.phase != .idle, looking: false) {
            Button { go.keepLookingOff() } label: {
                Label(BackgroundLook.buttonTitle, systemImage: "lock.iphone").font(DS.subStrong).foregroundStyle(ink)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: DS.hit, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Lock your phone: it keeps looking and starts the ride by itself")
        }
    }

    private func statusText(_ s: TripDock.State, _ t: DoorTrip, now: Date) -> String {
        let leave: String = TripDock.leaveWords(leave: t.start.timeIntervalSince1970, now: now.timeIntervalSince1970, time: Fmt.hhmm(t.start))
        let f: Ride = t.first
        // (travel S2b, INV-11, dock-11) "On the 158? Checking…" names the one it sees you with (`GoStore.seen`: the gate's
        // `boardingVehicle`, E2 or higher near the stop), never the planned line in its place
        let seenOn: Vehicle? = s == .boarding ? (go.seen ?? go.onBoard) : nil
        let line: String = seenOn.map { $0.isTrain ? Transit.trainLabel($0.line) : $0.line } ?? (f.isTrain ? Transit.trainLabel(f.line) : f.line)
        let departed: String = go.dockedDeparture.map { Fmt.hhmm($0) } ?? Fmt.hhmm(f.departure)
        let next: String? = t.first.departure > (go.dockedDeparture ?? .distantPast) ? Fmt.hhmm(t.first.departure) : nil
        let walk: String? = f.walkBefore > 0 ? walkWords(t) : nil
        let due: String = TripDock.dueWords(departure: f.departure.timeIntervalSince1970, now: now.timeIntervalSince1970, time: Fmt.hhmm(f.departure))
        let there: String? = go.arrived ? go.dest.short : nil
        return TripDock.status(s, leave: leave, line: line, departed: departed, next: next,
                               walk: walk, stop: Fmt.place(f.fromStop), due: due, there: there)
    }

    @ViewBuilder private func control(_ s: TripDock.State, _ t: DoorTrip?) -> some View {
        switch s {
        case .gone:
            if let t, t.first.departure > (go.dockedDeparture ?? .distantPast) {
                pill("Take \(Fmt.hhmm(t.first.departure))", hint: "Docks the next one of this way") { go.takeNext() }
            }
        case .ended:
            pill("Watch again", hint: "Looks for your trip again") { go.again() }
        case .picked, .watching, .boarding, .leaveSoon, .atStop:
            if let t {
                pill("I’m on it", hint: "Starts the ride now, with the alarm", tone: .plain) { go.startByHand(t) } // TC: hand S2b
            }
        case .empty, .riding, .change:
            EmptyView()
        }
    }

    private func pill(_ title: String, hint: String, tone: DS.DockTone = .plain, _ tap: @escaping () -> Void) -> some View {
        DS.DockPill(title: title, hint: hint, tone: tone, action: tap)
    }
}

/// (0.45.0) The dock while you ride, the ride screen made smaller (it was the ride bar, `RideBarNew`): the line, where
/// to, the next stop and the minutes, and where the wake-up stands (`RideBar`'s words). A tap opens the ride. No ×: the
/// ride is stopped on the ride screen, never by a stray tap here.
struct DockRide: View {
    @EnvironmentObject var trip: TripManager
    /// (travel S1b) The frame the row shows (`TC.Project.dockRide`).
    @ObservedObject private var travel: TravelHost = TravelHost.shared
    let open: () -> Void
    let now: Date

    var body: some View {
        let v: Vehicle? = trip.vehicle
        // (travel S1b, SPEC 4.5) the title, the countdown, the next stop and the arrival from the frame: the leg's one
        // time, the same as the Live Activity's; none to a stop the vehicle doesn't call at ("Next stop X" only)
        let d: TC.Project.DockRide? = TC.Project.dockRide(travel.frame, now: now.timeIntervalSince1970, stopName: Fmt.stop)
        let w: RideBar.Wake = RideBar.wake(awake: trip.phase == .awake, waitingToBoard: trip.waitingToBoard, vehicleKnown: v != nil,
                                           byLocation: trip.handLock != nil, asked: trip.stillOnAsk != nil)
        let wake: String = RideBar.wakeText(w, ringAtStop: trip.ringAtStop)
        // (no ride in the frame yet: the vehicle's own title, else "Your trip"; never the leg's planned stop)
        let title: String = d?.title ?? RideBar.title(vehicle: v?.title, to: "")
        let detail: String = d?.detail ?? ""
        let spoken: String = RideBar.spoken(title: title, next: d?.next, yours: d?.yours ?? false, countdown: d?.countdown, wake: wake)
        DS.Dock {
            Button(action: open) {
                HStack(spacing: DS.s12) {
                    badge(v)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(DS.bodyStrong).foregroundStyle(DS.text).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        if !detail.isEmpty {
                            Text(detail).font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary)
                                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        }
                        Label(wake, systemImage: icon(w)).font(DS.footnoteStrong).foregroundStyle(tint(w))
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        // (0.52.3) the song playing now, where the chevron was (it did only what this tap does)
                        DockSongLine(music: trip.music)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: DS.hit)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityHint("Opens your ride")
            .accessibilityAddTraits(.isButton)
        } control: {
            EmptyView()
        } extra: {
            EmptyView()
        }
    }

    @ViewBuilder private func badge(_ v: Vehicle?) -> some View {
        if let v {
            DSLinePill(line: v.isTrain ? Transit.trainLabel(v.line) : v.line, train: v.isTrain)
        } else {
            let train: Bool = trip.leg?.mode == .train
            Image(systemName: train ? "tram.fill" : "bus.fill").font(.body.weight(.bold)).foregroundStyle(DS.onAccent)
                .frame(width: 36, height: 36).background(DS.mode(train: train), in: Circle())
        }
    }

    private func icon(_ w: RideBar.Wake) -> String {
        switch w {
        case .question: return "questionmark.circle.fill"
        case .boarding: return "clock"
        case .finding: return "location.magnifyingglass"
        case .sleeping: return "bell.fill"
        case .awake: return "bell.and.waves.left.and.right.fill"
        }
    }

    private func tint(_ w: RideBar.Wake) -> Color {
        switch w {
        case .question, .awake: return DS.warning
        case .boarding, .finding, .sleeping: return DS.accentText
        }
    }
}

/// (0.52.3) The song playing now in the ride dock (`DockSong.pick`): a small cover when there is one, the title and
/// artist on one line. Only read from the ride's player reading and Listening now; nothing when neither has a song.
struct DockSongLine: View {
    @ObservedObject var music: NowPlaying
    @ObservedObject private var share = MusicShareStore.shared
    @ScaledMetric(relativeTo: .footnote) private var thumb: CGFloat = 24

    var body: some View {
        let p: Song? = music.song
        let player: DockSong.Seen? = p.map { DockSong.Seen(title: $0.title, artist: $0.artist, playing: $0.playing, age: nil) }
        let c: MusicNow? = share.current
        let shared: DockSong.Seen? = c.map { DockSong.Seen(title: $0.title, artist: $0.artist, playing: $0.playing, age: Date().timeIntervalSince($0.seen)) }
        if let shown = DockSong.pick(player: player, shared: shared) {
            HStack(spacing: DS.s8) {
                cover(shown.from == "player" ? p : nil, url: shown.from == "shared" ? MusicShare.cover(c?.coverUrl).flatMap(URL.init(string:)) : nil)
                Text(shown.line).font(DS.footnote).foregroundStyle(DS.secondary).lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Playing \(shown.title)\(shown.artist.isEmpty ? "" : " by \(shown.artist)")")
        }
    }

    @ViewBuilder private func cover(_ song: Song?, url: URL?) -> some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        if let img = song?.image {
            Image(uiImage: img).resizable().scaledToFill().frame(width: thumb, height: thumb).clipShape(shape)
        } else if let u = song?.artURL ?? url {
            AsyncImage(url: u) { $0.resizable().scaledToFill() } placeholder: { DS.surface3 }
                .frame(width: thumb, height: thumb).clipShape(shape)
        } else {
            Image(systemName: "music.note").font(DS.footnote.weight(.semibold)).foregroundStyle(DS.accentText)
                .frame(width: thumb, height: thumb)
        }
    }
}

/// (0.45.0) The dock at a change while you look around (it was the change bar): "Change at Eindhoven", "IC 08:19 ·
/// platform 3 · 4 min walk". A tap goes back to the change screen.
struct DockChange: View {
    @EnvironmentObject var trip: TripManager
    let open: () -> Void
    let now: Date

    var body: some View {
        let at: String = trip.leg?.to.short ?? "your stop"
        let title: String = TripDock.status(.change, leave: "", line: "", departed: "", next: nil, stop: at)
        let r: Ride? = trip.demo ? trip.next : trip.frameNextRide       // (travel S3a, INV-13: the frame's next ride)
        let sub: String? = r.map { n in
            TripDock.changeWords(line: n.isTrain ? (n.name.isEmpty ? Transit.trainLabel(n.line) : n.name) : "Bus \(n.line)",
                                 time: Fmt.hhmm(n.departure), platform: n.platform, walk: n.walkBefore)
        }
        DS.Dock {
            Button(action: open) {
                HStack(spacing: DS.s12) {
                    Image(systemName: "arrow.triangle.swap").font(.body.weight(.bold)).foregroundStyle(DS.onAccent)
                        .frame(width: 36, height: 36).background(DS.accent, in: Circle()).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(DS.bodyStrong).foregroundStyle(DS.text).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        if let sub {
                            Text(sub).font(DS.footnoteStrong).monospacedDigit().foregroundStyle(DS.accentText)
                                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        }
                        if let r { TrainNoticeLines(rides: [r], action: false, limit: 1) }          // (0.52.1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: DS.hit)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Back to your change")
        } control: {
            Image(systemName: "chevron.up").font(.body.weight(.bold)).foregroundStyle(DS.accentText)
                .frame(minWidth: DS.hit, minHeight: DS.hit).accessibilityHidden(true)
        } extra: {
            EmptyView()
        }
    }
}

/// (0.43.5) "Was the 305 full?" on screen: its notification's body was tapped (during a ride too). Over whatever is open.
struct BusyAskCard: View {
    let prompt: BusyStore.Prompt
    @ObservedObject private var busy = BusyStore.shared

    var body: some View {
        let w = BusyBus.ask(line: prompt.line)
        VStack(alignment: .leading, spacing: DS.s12) {
            Text(w.title).font(DS.headline).foregroundStyle(DS.text).accessibilityAddTraits(.isHeader)
            Text(w.body).font(DS.sub).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: DS.s8) {
                ForEach([BusyBus.Level.full, .busy, .fine], id: \.self) { l in
                    Button { withAnimation(DS.quick) { busy.answer(l) } } label: {
                        Text(l.word).font(DS.bodyStrong).foregroundStyle(l == .full ? DS.onAccent : DS.text)
                            .frame(maxWidth: .infinity, minHeight: DS.hit)
                            .background(l == .full ? DS.accent : DS.surface3, in: Capsule())
                    }
                    .buttonStyle(DSPressStyle())
                }
            }
            Button("Not now") { withAnimation(DS.quick) { busy.answer(nil) } }
                .font(DS.subStrong).foregroundStyle(DS.accentText).frame(maxWidth: .infinity, minHeight: DS.hit)
        }
        .padding(DS.s16)
        .background(DS.surface, in: RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous))
        .dsFloat()
        .padding(.horizontal, DS.edge)
    }
}

extension DockWalker {
    /// (0.54.9) A position from CoreLocation: only a usable one (an accuracy it gives, under 100 m).
    func seen(_ l: CLLocation) {
        guard l.horizontalAccuracy >= 0, l.horizontalAccuracy < 100 else { return }
        seen(Fix(point: GeoPoint(lat: l.coordinate.latitude, lon: l.coordinate.longitude), time: l.timestamp.timeIntervalSince1970))
    }
}
