import CoreLocation
import SwiftUI

// The ride, the alarm, the change and the arrival in the new look (0.20, phase 2): the same content and controls as
// RideView, AlarmView, ArrivalView and ChangeBar, over the same TripManager. One main thing each, big where it matters.

// MARK: the ride

struct RideViewNew: View {
    @EnvironmentObject var trip: TripManager
    @EnvironmentObject var music: NowPlaying
    @EnvironmentObject var ns: NSStore
    @EnvironmentObject var planner: Planner
    @EnvironmentObject var lines: LineWatchStore
    @ObservedObject private var door = DoorSideStore.shared     // (0.42.11) which side you get out
    @Environment(\.scenePhase) private var scene
    @State private var earlier = false
    @State private var walkTo: WalkTarget?
    @State private var picking = false                  // the "I'm actually on…" sheet (0.20.5)
    @State private var stopsOpen = false                // (0.52.5) "N more stops ›" opened
    @State private var sharing = false                  // (0.54.12) the live link's sheet, from the bottom bar
    @ObservedObject private var live = LiveLinkStore.shared
    @ScaledMetric(relativeTo: .largeTitle) private var big: CGFloat = 96
    /// Make the ride smaller (0.26.1): to the home, the trip running on, with the ride bar to come back.
    var minimise: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            if let minimise { smallerRow(minimise) }
            ScrollView {
                VStack(alignment: .leading, spacing: DS.s16) {
                    if trip.waitingToBoard { boarding } else { riding }
                    // Friends (0.26): who sees this trip, friends on board, your coach (only with friends)
                    RideFriendsCard()
                    // (0.30) a live link for someone without the app (works without friends); (0.54.12) made from the
                    // bottom bar, its card here once it's shared
                    if !trip.demo && (live.link != nil || trip.waitingToBoard) { LiveLinkCard() }
                }
                .padding(.horizontal, DS.s16).padding(.top, DS.s8).padding(.bottom, DS.s16)
            }
            VStack(spacing: 10) {
                if trip.phase == .awake && !trip.waitingToBoard {
                    DSPrimaryButton(title: "I’m off, end this leg", icon: "figure.walk.departure") { trip.legDone() }
                }
                // (0.54.12, V2) Share a live link and Hold to end trip side by side, radius 14 (not pills)
                HStack(spacing: 10) {
                    if canShareLink {
                        Button { sharing = true } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "link").font(.body.weight(.semibold))
                                Text("Share a live link").font(DS.bodyStrong).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.center)
                            }
                            .foregroundStyle(DS.text)
                            .padding(.horizontal, DS.s12)
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .background(DS.surface, in: RoundedRectangle(cornerRadius: RideTabsLook.buttonRadius, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: RideTabsLook.buttonRadius, style: .continuous).stroke(DS.divider, lineWidth: 1))
                            .contentShape(RoundedRectangle(cornerRadius: RideTabsLook.buttonRadius, style: .continuous))
                        }
                        .buttonStyle(DSPressStyle())
                        .accessibilityHint("A web page with this trip’s live times, for someone without the app")
                    }
                    DSHoldButton(title: "Hold to end trip", icon: "stop.circle", fill: DS.surface, confirm: "End this trip?", confirmTitle: "End trip",
                                 radius: RideTabsLook.buttonRadius, height: 54, holdFill: DS.warning.opacity(0.28), holdInk: DS.text) { trip.endTrip(byHand: true) }
                }
            }
            .padding(.horizontal, DS.s16).padding(.top, 10).padding(.bottom, 6)
            .background(DS.page)
        }
        .background(DS.page.ignoresSafeArea())
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .fullScreenCover(item: $walkTo) { WalkGuideView(target: $0) { _ in walkTo = nil } }      // (0.42.4) Walk there: the arrows at once
        .sheet(isPresented: $picking) { RidePickSheet().presentationDetents([.medium, .large]) }
        .sheet(isPresented: $sharing) { LiveLinkSheet() }
        .animation(DS.quick, value: trip.waitingToBoard)
        .onAppear {
            music.setFast(scene == .active)
            if trip.pickAgain { trip.pickAgain = false; picking = true }
        }
        .onChange(of: trip.pickAgain) { _, p in if p { trip.pickAgain = false; picking = true } }
        .onDisappear { music.setFast(false) }
        .onChange(of: scene) { _, s in music.setFast(s == .active) }
        .task(id: trip.index) {
            while !Task.isCancelled {
                if trip.waitingToBoard { await trip.loadUpcoming() }
                try? await Task.sleep(nanoseconds: 20_000_000_000)
            }
        }
    }

    // MARK: the top

    /// "Home ⌄": the ride made smaller, the home in front (Friends from there), the trip running on.
    private func smallerRow(_ minimise: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            // (0.54.12, V2) on the left, radius 14, in the text colour (green is kept for the selected tab and live minutes)
            Button(action: minimise) {
                Label("Home", systemImage: "chevron.down")
                    .font(DS.subStrong).foregroundStyle(DS.text)
                    .padding(.horizontal, 14).frame(minHeight: DS.hit)
                    .background(DS.surface, in: RoundedRectangle(cornerRadius: RideTabsLook.buttonRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: RideTabsLook.buttonRadius, style: .continuous).stroke(DS.divider, lineWidth: 1))
                    .contentShape(RoundedRectangle(cornerRadius: RideTabsLook.buttonRadius, style: .continuous))
            }
            .buttonStyle(DSPressStyle())
            .accessibilityLabel("Make the ride smaller")
            .accessibilityHint("Opens the home screen. Your trip keeps running, with a bar at the bottom to come back.")
            Spacer(minLength: 0)
            if let w = legWord { Text(w).font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary) }
        }
        .padding(.horizontal, DS.s16).padding(.top, DS.s8)
    }

    /// (0.54.12) "Share a live link" goes in the bottom bar while there's none yet.
    private var canShareLink: Bool { !trip.demo && !trip.waitingToBoard && live.link == nil && FriendTravelShare.running(trip) }

    private var legWord: String? { trip.legs.count > 1 ? "Leg \(trip.index + 1) of \(trip.legs.count)" : nil }

    /// GPS, and how the trip started.
    private var gpsLine: some View {
        HStack(spacing: DS.s8) {
            Label(trip.accuracy.map { "GPS ±\(Int($0)) m" } ?? "Finding GPS…", systemImage: "location.fill")
                .font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary)
            Spacer(minLength: 4)
            if trip.demo { Text("Demo").font(DS.footnoteStrong).foregroundStyle(DS.warning) }
            else if trip.autoStarted { Text("Started by itself").font(DS.footnoteStrong).foregroundStyle(DS.accentText) }
        }
    }

    // MARK: still at the stop: what you can take

    private var boardingTitle: String {
        guard let l = trip.leg else { return "" }
        if trip.index == 0 && trip.route?.isFixed == true { return trip.direction == .toSchool ? "Next buses towards BUas" : "Next trains home" }
        return "Next \(trip.frameIsTrain ? "trains" : "buses") to \(l.to.short)"         // (travel S2a) the frame's kind
    }

    @ViewBuilder private var boarding: some View {
        let rail = trip.frameIsTrain                      // (travel S2a) the frame's kind (the planned ride's before a vehicle)
        let now = Date()
        let list = Array(trip.upcoming.filter { $0.trip.first.departure > now.addingTimeInterval(earlier ? -30 * 60 : -90) }.prefix(earlier ? 12 : 8))
        // Buses: the stop's own board, so cancelled ones and the ones that just left show too.
        let board = Array(trip.upcomingBoard.filter { d in
            earlier ? d.scheduled > now.addingTimeInterval(-30 * 60) || d.time > now.addingTimeInterval(-30 * 60)
                    : d.time > now.addingTimeInterval(-90) || (d.cancelled && d.scheduled > now.addingTimeInterval(-15 * 60))
        }.prefix(earlier ? 14 : 9))
        let mine = planner.chosen?.tripIds ?? []
        let what = rail ? "trains" : "buses"
        let emptyNote: String = trip.upcomingError ?? (trip.upcomingAsOf != nil && trip.upcomingAt != nil
                                                  ? "Couldn’t load the next \(what) just now. It tries again in a minute." : "Looking up the next \(what)…")
        VStack(alignment: .leading, spacing: 4) {
            Text([legWord, "Waiting to board"].compactMap { $0 }.joined(separator: " · ")).font(DS.subStrong).foregroundStyle(DS.secondary)
            Text(boardingTitle).font(DS.largeTitle).foregroundStyle(DS.text).accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
        }
        gpsLine
        if let o = trip.otherAtStop { OtherAtStopCard(alert: o) }  // (0.39.1)
        Text("It notices which one you get on by itself: your GPS against the live position of every \(rail ? "train" : "bus") nearby. Or tap the one you’re on.")
            .font(DS.sub).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
        if !trip.demo { RidePickButton { picking = true } }
        if let l = trip.leg, let r = toCatch(list) {
            // (0.20.4) after a change, walking to the next one: where to go for it, which one, the walk
            goToCard(r, leg: l, saved: trip.upcomingAsOf != nil)
        } else if let l = trip.leg {
            // (from a saved list: just the way there, without "Leave by … (in 5 min)")
            let first = trip.upcomingAsOf == nil ? list.first : nil
            DSQuietButton(title: "Show the way to \(l.from.short)", icon: "figure.walk", full: true) {
                walkTo = WalkTarget(name: l.from.short, lat: l.from.coordinate.latitude, lon: l.from.coordinate.longitude, rail: rail,
                                    catchText: first.map { "the \($0.trip.first.line) at \(Fmt.hhmm($0.trip.first.departure))" }, leaves: first?.trip.first.departure)
            }
        }
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                if let a = trip.upcomingAsOf, !(list.isEmpty && board.isEmpty) {
                    Text(Snapshots.asOf(a)).font(DS.footnoteStrong).monospacedDigit().foregroundStyle(DS.secondary)
                }
                Spacer()
                Button { withAnimation(DS.quick) { earlier.toggle() } } label: {
                    Text(earlier ? "Hide earlier ones" : "Show earlier ones").font(DS.subStrong).foregroundStyle(DS.accentText)
                        .frame(minWidth: DS.hit, minHeight: DS.hit).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if list.isEmpty && board.isEmpty {
                HStack(spacing: 10) {
                    if trip.upcomingError == nil && trip.upcomingAt == nil { ProgressView() }
                    Text(emptyNote).font(DS.sub).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, DS.s12)
            }
            if !rail && !board.isEmpty {
                ForEach(board) { d in
                    let p = trip.upcoming.first(where: { $0.trip.first.tripId == d.tripId })
                    let ride: BoardRide? = p.map { BoardRide(minutes: $0.trip.rideMinutes, station: $0.to.short, arrival: $0.trip.last.arrival, grade: $0.trip.first.grade) }
                    DSBoardRow(d: d, ride: ride, stopLabel: Fmt.place(d.stopName),
                               watched: lines.isWatched(stopId: d.stopId, stopName: d.stopName, line: d.line, headsign: d.headsign), saved: trip.upcomingAsOf != nil,
                               choose: { if !d.cancelled { trip.choose(board: d) } }) { // TC: hand S2b
                        lines.toggle(stopId: d.stopId, stopName: d.stopName, line: d.line, headsign: d.headsign, tripId: d.tripId, delay: d.live ? d.delay : nil)
                    }
                }
            } else {
                ForEach(list) { p in
                    let t = p.trip
                    Button { trip.choose(p) } label: { // TC: hand S2b
                        DSTripRow(trip: t, head: t.first.isTrain ? "\(t.first.name.isEmpty ? "Train" : t.first.name) to \(p.to.short)" : "To \(Fmt.place(t.last.toStop))",
                                  extra: "\(t.rideLabel) · arrives \(Fmt.hhmm(t.last.arrival))",
                                  info: t.first.isTrain ? ns.rail(t.first) : nil, mine: mine.contains(t.first.tripId), saved: trip.upcomingAsOf != nil)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Tap if you’re on this one")
                }
            }
            if !rail { Text("Tap the bell to get told when a bus runs late, leaves early or is cancelled.").font(DS.footnote).foregroundStyle(DS.secondary).padding(.top, DS.s8) }
            if let u = trip.upcomingAt, trip.upcomingAsOf == nil {
                Text("Updated at \(Fmt.hhmm(u)).").font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary).padding(.top, 4)
            }
        }
        .dsPanel()
    }

    /// After a change, on your way to the next one (or waiting for it): the one this leg was planned with while it's
    /// still to come, else the next that leaves.
    private func toCatch(_ list: [PanelTrip]) -> Ride? {
        guard trip.index > 0 else { return nil }
        let now = Date()
        let rides = list.map(\.trip.first).filter { !$0.cancelled && $0.departure > now.addingTimeInterval(-60) }
        if let id = trip.route?.planned?[safe: trip.index]?.tripId, let r = rides.first(where: { $0.tripId == id }) { return r }
        return rides.min { $0.departure < $1.departure }
    }

    private func goToCard(_ r: Ride, leg l: Leg, saved: Bool) -> some View {
        let stop = GoToCard.leavesFrom(r, or: l.from)
        return GoToCard(ride: r, info: r.isTrain ? ns.rail(r) : nil, stop: stop, here: trip.lastFix, findWalk: true, saved: saved,
                        toward: l.to.short, hereNote: "It notices which one you get on by itself.",
                        walk: {
                            walkTo = WalkTarget(name: Fmt.place(r.fromStop), lat: stop.latitude, lon: stop.longitude, rail: r.isTrain,
                                                catchText: saved ? nil : "the \(GoStore.what(r)) at \(Fmt.hhmm(r.departure))", leaves: saved ? nil : r.departure,
                                                spot: WalkTarget.spotOf(r, r.isTrain ? ns.rail(r) : nil))
                        })
    }

    // MARK: on board

    /// "Leg 1 of 3 · You're on"
    /// (travel S1c, match-16c) The frame's kicker ("Checking which train" on a train); before a vehicle is known the
    /// screen's own words.
    private var rideKicker: String {
        let k = trip.rideHero()?.kicker ?? (trip.handLock != nil ? "By your location" : "Now riding")
        // (0.54.12) "Leg 1 of 3" is in the top row when there is one
        return [minimise == nil ? legWord : nil, k].compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder private var riding: some View {
        let v = trip.vehicle
        let to = trip.leg?.to.short ?? ""
        let eta = trip.frameArrival                     // (travel S1c) the leg's one arrival, the frame's (INV-01)
        if let w = trip.wrongBus { WrongBusCard(alert: w) }        // (0.39.1)
        if let s = trip.stillOnAsk { StillOnCard(v: s) }
        // (0.54.28) it doesn't stop at your stop, or a faster way home from the one you're on: the main card
        if trip.frameNotCalling || trip.betterOffer?.offPlan == true { OffPlanCard() }
        else if let b = trip.betterOffer { BetterStopCard(offer: b) }      // (0.42.11)
        if trip.whichTrain.count == 2 { WhichTrainCard(trains: trip.whichTrain, to: trip.whichTrainTo) }
        VStack(alignment: .leading, spacing: 6) {
            Text(rideKicker).font(DS.subStrong).foregroundStyle(DS.secondary)
            // (0.42.11) by where it really goes ("Intercity to Zwolle"), and where you get off; never "… to <your stop>"
            // (travel S1c review, INV-07) the frame's vehicle: its own kind and title ("Bus" for the bus instead of a train)
            let fv: TC.RideFrame.Vehicle? = trip.legRide.flatMap { $0.known ? $0.vehicle : nil }
            let head = fv.map { TrainRules.headline(vehicle: $0.title, headsign: trip.headsign, legEnd: to, stayOnTo: trip.stayOnTo) }
            HStack(spacing: 10) {
                if let fv { DSLinePill(line: fv.kind == .train ? Transit.trainLabel(fv.line) : fv.line, train: fv.kind == .train) }
                Text(head?.title ?? (trip.leg?.title ?? "")).font(DS.title).foregroundStyle(DS.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            // (0.54.28) "This train doesn't stop at Eindhoven", in the warning colour, instead of "Get off at Eindhoven"
            // (travel S1c: the frame's words, the planned ride too; "This train ends at Tilburg today")
            if let d = trip.frameWords ?? head?.detail {
                Text(d).font(DS.subStrong).foregroundStyle(trip.frameWords != nil ? DS.warning : DS.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // (0.20.5) it picked the wrong one, or none yet: say which one you're on
            if !trip.demo { RidePickButton { picking = true } }
        }
        gpsLine
        if trip.reckoning {
            // (0.34) no good GPS (a tunnel, a dead zone): it goes on along the route meanwhile
            Text("No GPS here: following its route at its pace until GPS is back.").font(DS.sub).foregroundStyle(DS.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if trip.offline && trip.usingSaved {
            // (0.39) no network: the stops, times and road saved when the trip started
            Label("No network: going by the stops and times saved on your phone. It updates once the network is back.", systemImage: "icloud.slash")
                .font(DS.sub).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
        }
        if v == nil, trip.handLock != nil {
            Text("Going by your location: it wakes you by GPS for \(to).").font(DS.sub).foregroundStyle(DS.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else if v == nil {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Looking for the bus or train you’re on…").font(DS.sub).foregroundStyle(DS.secondary)
            }
        } else if trip.choosing.count > 1 {
            let c = trip.choosing
            let same = Set(c.map(\.line)).count == 1
            HStack(alignment: .top, spacing: 8) {
                ProgressView().controlSize(.small)
                Text(same ? "\(c.count == 2 ? "Two" : "\(c.count)") \(c[0].title)s were close together: it’s sure which one once there’s some distance between them."
                          : "On \(RideViewNew.choosingText(c)): it’s sure once their roads part.")
                    .font(DS.sub).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        // the one big thing: how long to your stop, and how far along you are
        TimelineView(.periodic(from: .now, by: 2)) { tl in
            // (0.54.28) on one that doesn't stop at your stop: to its own next stop, by its own time there
            if let own = ownNext(tl.date) {
                countdown(eta: own.at, to: own.name, now: tl.date, train: trip.frameIsTrain, own: own)
            } else {
                countdown(eta: eta, to: to, now: tl.date, train: trip.frameIsTrain)
            }
        }
        .id(trip.index)
        stats(eta: eta)
        // (0.37) on the last train of the trip: how many OV-fiets are left where it gets in
        // (travel S2a) the leg's station, not the vehicle's kind: it stays on a rail-replacement bus
        if let l = trip.leg, trip.lastTrainLeg {
            OVFietsLine(code: NSStore.code(l.to), station: l.to.short)
        }
        if trip.phase == .awake {
            DSNote(icon: "bell.and.waves.left.and.right.fill", tint: DS.warning,
                   text: trip.ringAtStop ? "You’re awake. A chime when you’re there." : "You’re awake. Get your things ready.")
        }
        BuzzOnlyNote()                                      // (0.43.4) "No headphones: the alarm will only buzz"
        // (0.54.12, V2) a tab per leg: its stops, what NS says, the change after it; the arrival under them
        RideTabsSection { currentStops }
            .onChange(of: trip.index) { _, _ in stopsOpen = false }
        if let line = howKnown { Text(line).font(DS.footnote).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true) }
        if let song = music.song { DSSongCard(song: song) }
    }

    /// (0.54.28) Its own next stop and when it's there, and its stop before (for the bar), while it doesn't stop at yours.
    struct OwnNext { let name: String; let at: Date; let from: Date? }
    private func ownNext(_ now: Date) -> OwnNext? {
        guard trip.frameNotCalling else { return nil }
        let all: [TripStop] = trip.ownCalls             // (travel S1c) up to where it ends today
        guard let i = all.firstIndex(where: { ($0.arrival ?? .distantPast) > now }), let at = all[i].arrival else { return nil }
        let from: Date? = i > 0 ? (all[i - 1].arrival ?? trip.legFrom) : trip.legFrom
        return OwnNext(name: Fmt.place(all[i].name), at: at, from: from)
    }

    /// The minutes to your stop, big (or the distance before the times are known), with how far along you are.
    /// `own`: to the next stop of the one you're on (it doesn't stop at yours): by the clock, no stops on the bar.
    private func countdown(eta: Date?, to: String, now: Date, train: Bool, own: OwnNext? = nil) -> some View {
        // (travel S1c) the dock's rule on the frame's arrival and metres (`TC.Project.rideHero`)
        let c = RideAhead.countdown(eta: eta, metres: own == nil ? trip.frameMetres : nil, now: now)
        let ownP: Double? = own.flatMap { o in o.from.map { f in now.timeIntervalSince(f) / max(60, o.at.timeIntervalSince(f)) } }
        let p = min(1, max(0, ownP ?? (own == nil ? trip.progress(at: now) : 0)))
        let thereAt = eta.flatMap { c?.unit == "min" ? ", there at \(Fmt.hhmm($0))" : nil } ?? ""
        let spoken = c.map { $0.unit.isEmpty ? "\($0.spoken) at \(to)" : "\($0.spoken) to \(to)\(thereAt)" } ?? "Finding how far it is to \(to)"
        return VStack(alignment: .leading, spacing: DS.s12) {
            Group {
                if let c {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        // (0.54.21) "Arriving" (never 0 min) is a word: a smaller size, so it fits beside its line
                        Text(c.value).font(DS.hero(c.unit.isEmpty ? min(big, 72) : min(big, 128))).monospacedDigit()
                            .foregroundStyle(RideTabs.greenMinutes(c.unit == "min" ? Int(c.value) : nil, live: own == nil && trip.frameLive) ? DS.accentText : DS.text)
                            .lineLimit(1).minimumScaleFactor(0.5)
                            .contentTransition(.numericText())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.unit.isEmpty ? "at \(to)" : "\(c.unit) to \(to)").font(DS.bodyStrong).foregroundStyle(DS.text).lineLimit(2)
                            if let eta, c.unit == "min" { Text("there at \(Fmt.hhmm(eta))").font(DS.sub).monospacedDigit().foregroundStyle(DS.secondary) }
                        }
                    }
                } else {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Finding how far it is to \(to)…").font(DS.title).foregroundStyle(DS.text).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            // the way along: done in the line's colour, the stops on the way as ticks, the bus or train where it is now
            GeometryReader { g in
                let w = g.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(DS.surface3).frame(height: 10)
                    Capsule().fill(RideTabsLook.fill(train: train)).frame(width: max(10, w * p), height: 10)
                    // (0.52.5) every stop still to come, by its time (it was the bigger ones only: a long empty bar)
                    ForEach(Array((own == nil ? barOf(now: now).dots : []).enumerated()), id: \.offset) { _, f in
                        Circle().fill(DS.surface).frame(width: 6, height: 6).offset(x: min(w - 6, max(0, w * f - 3)))
                    }
                    Image(systemName: train ? "tram.fill" : "bus.fill").font(.caption.weight(.bold)).foregroundStyle(RideTabsLook.onChip)
                        .frame(width: 28, height: 28).background(RideTabsLook.fill(train: train), in: Circle())
                        .overlay(Circle().stroke(DS.surface, lineWidth: 2.5))
                        .offset(x: min(w - 28, max(0, w * p - 14)))
                }
                .frame(height: 28)
                .animation(.easeInOut(duration: 2), value: p)
            }
            .frame(height: 28)
            .accessibilityElement()
            .accessibilityLabel("Trip \(Int(p * 100)) percent done")
            // (0.52.5) a long run with no stop at all (an express stretch): said, not left blank; (0.54.26) with its ends
            // ("Tilburg → Breda · no stops · 14 min"), by the same time as the big number
            if own == nil, let r = runOf(now: now, to: to) {
                Text(RideStops.runWords(r)).font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary)
            }
        }
        .padding(DS.s20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.surface, in: RoundedRectangle(cornerRadius: RideTabsLook.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: RideTabsLook.cardRadius, style: .continuous).stroke(DS.divider, lineWidth: 1))
    }

    /// (0.52.5) The bar's dots and long runs (`RideStops.bar`): the stops after where you got on, up to yours.
    private func barOf(now: Date) -> RideStops.Bar {
        guard let a = trip.legFrom, let b = trip.frameArrival else { return RideStops.Bar(dots: [], gaps: []) }   // (travel S1c)
        let times: [Double?] = trip.vehicleStops.dropFirst().map { $0.arrival?.timeIntervalSince1970 }
        let bar = RideStops.bar(stops: times, start: a.timeIntervalSince1970, end: b.timeIntervalSince1970, now: now.timeIntervalSince1970)
        // (0.54.21) the bar goes by the distance along the road: its stops too, where it has them
        guard trip.routeProgress != nil else { return bar }
        let p: Double = trip.progress(at: now)
        let dots: [Double] = trip.vehicleStops.dropFirst().dropLast().compactMap { trip.roadFraction($0.coordinate) }.filter { $0 > p }
        return RideStops.Bar(dots: dots, gaps: bar.gaps)
    }

    /// (0.54.26) The long run to say under the bar (`RideStops.run`): the stops still to come before yours, then yours
    /// at the time the big number says.
    private func runOf(now: Date, to: String) -> RideStops.Run? {
        guard let a = trip.legFrom, let b = trip.frameArrival else { return nil }       // (travel S1c)
        let calls: [TripStop] = Array(trip.vehicleStops.dropFirst().dropLast())
        let stops: [(name: String, at: Double?)] = calls.map { (name: Fmt.stop($0.name), at: $0.arrival?.timeIntervalSince1970) }
        return RideStops.run(stops: stops, endName: to, start: a.timeIntervalSince1970, end: b.timeIntervalSince1970, now: now.timeIntervalSince1970)
    }

    /// Small, under it: how far, how fast, the next stop.
    private func stats(eta: Date?) -> some View {
        let speed = trip.speed.flatMap { $0 > 1 ? "\(Int(($0 * 3.6).rounded())) km/h" : nil }
        let minutesShown = eta.map { $0 > Date().addingTimeInterval(-120) } ?? false
        return HStack(spacing: DS.s8) {
            // the big number shows the minutes: the distance goes here (or the other way round)
            if minutesShown, !trip.frameNotCalling, let d = trip.frameMetres {      // (0.54.28: not to a stop it skips)
                DSStat(value: Fmt.distance(d), label: "to go")
            } else if !minutesShown, trip.index + 1 >= trip.legs.count, let a = trip.frameTripEnd {   // (0.54.26; travel S3a: the frame's trip end)
                DSStat(value: Fmt.hhmm(a), label: "there around")
            }
            DSStat(value: speed ?? "–", label: speed == nil ? "standing still" : "speed")
        }
        .padding(.vertical, DS.s12)
        .background(DS.surface, in: RoundedRectangle(cornerRadius: DS.cardRadiusSmall, style: .continuous))
    }

    /// The leg you're on, in its tab's panel (0.54.12; 0.52.5's Stops ahead): every stop still to come, the next 3,
    /// "N more stops ›" (opens the rest), then yours; a tap on one makes it your stop (on the last leg), with Undo. When
    /// your own home stop isn't one of its stops, it says so. The next stop's minutes are green when live and 10 or fewer.
    @ViewBuilder private var currentStops: some View {
        if trip.frameNotCalling { ownStops } else { legStops }
    }

    /// (0.54.28) It doesn't stop at your stop: its own stops still to come, the next 3, "N more stops ›", then its last
    /// stop (never yours: it doesn't get there, and never the plan's time for it).
    @ViewBuilder private var ownStops: some View {
        let now = Date()
        let left: [TripStop] = trip.ownCalls.filter { ($0.arrival ?? .distantPast) > now }   // (travel S1c: to its end today)
        let ahead: [TripStop] = Array(left.dropLast())
        let l = RideStops.list(count: ahead.count, open: stopsOpen)
        let train: Bool = trip.frameIsTrain              // (travel S2a) the frame's kind (a rail-replacement bus is no train)
        let color: Color = RideTabsLook.fill(train: train)
        let live: Bool = trip.legLive
        ForEach(Array(ahead.prefix(l.rows).enumerated()), id: \.offset) { k, st in
            let mins: Int? = st.arrival.map { Int(($0.timeIntervalSince(now) / 60).rounded(.up)) }
            let tag = mins.map { RideTabs.nextTag(minutes: $0, live: live) }
            RideRailRow(name: Fmt.stop(st.name), time: st.arrival.map { Fmt.hhmm($0) }, tag: k == 0 ? tag?.text : nil,
                        tagColor: tag?.green == true ? DS.accentText : DS.secondary, strong: k == 0, first: k == 0, color: color)
        }
        if l.more > 0 {
            Button { withAnimation(DS.quick) { stopsOpen = true } } label: {
                HStack(spacing: 12) {
                    Rectangle().fill(color).frame(width: 4).padding(.horizontal, 5)
                    Text(RideStops.moreWords(l.more)).font(DS.subStrong).foregroundStyle(DS.text)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: DS.hit).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(l.more) more stops")
            .accessibilityHint("Shows every stop it still makes")
        }
        if let last = left.last {
            RideRailRow(name: Fmt.stop(last.name), time: last.arrival.map { Fmt.hhmm($0) }, tag: "last stop", tagColor: DS.secondary,
                        strong: true, end: true, first: ahead.isEmpty, last: true, color: color)
        }
    }

    @ViewBuilder private var legStops: some View {
        let now = Date()
        let all: [TripStop] = Array(trip.vehicleStops.dropFirst())
        let ahead: [TripStop] = all.dropLast().filter { ($0.arrival ?? .distantPast) > now && !isYourStop($0) }
        let l = RideStops.list(count: ahead.count, open: stopsOpen)
        let train: Bool = trip.frameIsTrain              // (travel S2a) the frame's kind (a rail-replacement bus is no train)
        let color: Color = RideTabsLook.fill(train: train)
        let live: Bool = trip.legLive                 // (0.54.26) its live times count too
        if let n = trip.exitNote {
            DSNote(icon: "mappin.slash", tint: DS.secondary, text: n).padding(.bottom, 6)
        }
        if let u = trip.yourStopUndo {
            DS.Toast(text: RideStops.setWords(Fmt.stop(u.name)), undo: { trip.undoYourStop() }, seconds: 8, done: { trip.dropYourStopUndo() })
                .id(u.name)
                .padding(.bottom, 6)
        }
        ForEach(Array(ahead.prefix(l.rows).enumerated()), id: \.offset) { k, st in
            stopRow(st, next: k == 0, color: color, live: live, now: now)
        }
        if l.more > 0 {
            Button { withAnimation(DS.quick) { stopsOpen = true } } label: {
                HStack(spacing: 12) {
                    Rectangle().fill(color).frame(width: 4).padding(.horizontal, 5)
                    Text(RideStops.moreWords(l.more)).font(DS.subStrong).foregroundStyle(DS.text)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: DS.hit).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(l.more) more stops")
            .accessibilityHint("Shows every stop before yours")
        }
        let off: String = ["get off", trip.arrivePlatform.map { train ? "platform \($0)" : "stop \($0)" }].compactMap { $0 }.joined(separator: " · ")
        RideRailRow(name: trip.leg?.to.short ?? "Your stop", sub: off, time: trip.frameArrival.map { Fmt.hhmm($0) }, tag: "your stop", tagColor: DS.text,
                    strong: true, end: true, first: ahead.isEmpty, last: true, color: color)
        // (0.42.11) "Exit on the left · platform 4"
        if let d = door.line(for: trip.leg?.to.name) {
            Label(d, systemImage: "door.left.hand.open").font(DS.footnoteStrong).foregroundStyle(DS.text)
                .padding(.leading, 26).padding(.bottom, 4).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The next stop is your stop: at its time, or within 300 m of it.
    private func isYourStop(_ n: TripStop) -> Bool {
        if let t = n.arrival, let mine = trip.frameArrival, t == mine { return true }
        guard let to = trip.leg?.to.coordinate else { return false }
        let here = CLLocation(latitude: n.coordinate.latitude, longitude: n.coordinate.longitude)
        return here.distance(from: CLLocation(latitude: to.latitude, longitude: to.longitude)) < 300
    }

    /// One stop still to come; on the last leg a tap makes it your stop.
    @ViewBuilder private func stopRow(_ st: TripStop, next: Bool, color: Color, live: Bool, now: Date) -> some View {
        let mins: Int? = st.arrival.map { Int(($0.timeIntervalSince(now) / 60).rounded(.up)) }
        let tag = mins.map { RideTabs.nextTag(minutes: $0, live: live) }
        let row = RideRailRow(name: Fmt.stop(st.name), time: st.arrival.map { Fmt.hhmm($0) }, tag: next ? tag?.text : nil,
                              tagColor: tag?.green == true ? DS.accentText : DS.secondary, strong: next, first: next, color: color)
        if trip.canSetYourStop {
            Button { withAnimation(DS.quick) { trip.setYourStop(st) } } label: { row.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityHint("Makes it your stop")
        } else {
            row
        }
    }

    /// How it knows the bus.
    private var howKnown: String? {
        if trip.pickedByHand, trip.handLock != nil { return trip.vehicle == nil ? nil : "You picked it yourself: it stays with this one for this leg." }
        if trip.pickedByHand { return "You picked it in the list." }
        // (travel S1c, match-14) by the frame's `vehicle.how`, never the legacy fields a switch leaves set
        return TravelSnap.howWords(trip.rideHero()?.how, live: trip.frameLive)
    }
}

// MARK: rows for the lists of what leaves

/// A bus on its stop's board: tap it if you're on it; the bell watches its line.
struct DSBoardRow: View {
    let d: BoardDeparture
    var ride: BoardRide? = nil
    var stopLabel: String? = nil
    var watched = false
    var saved = false
    let choose: () -> Void
    let bell: () -> Void
    var body: some View {
        let gone = !d.cancelled && d.time < Date().addingTimeInterval(-60)
        let late = d.cancelled || d.delay != 0
        HStack(alignment: .center, spacing: 10) {
            Button(action: choose) {
                HStack(alignment: .top, spacing: 10) {
                    DSLinePill(line: d.line, train: d.train).frame(width: 46, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Fmt.place(d.headsign)).font(DS.bodyStrong).foregroundStyle(DS.text).strikethrough(d.cancelled).lineLimit(2)
                        Text([stopLabel, BoardRow.status(d, saved: saved)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(DS.footnoteStrong).monospacedDigit().foregroundStyle(late ? DS.warning : d.live && !saved ? DS.accentText : DS.secondary)
                        if let r = ride, !d.cancelled {
                            Text("\(Fmt.rideText(r.minutes)) ride to \(r.station) station, arrives \(Fmt.hhmm(r.arrival))").font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary)
                        }
                    }
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(Fmt.hhmm(d.cancelled ? d.scheduled : d.time)).font(DS.bigNumber).monospacedDigit()
                            .foregroundStyle(d.cancelled ? DS.warning : DS.text).strikethrough(d.cancelled)
                        if !saved { Text(BoardRow.when(d)).font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary) }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint(d.cancelled ? "" : "Tap if you’re on this one")
            .accessibilityAction(named: "I’m on this one") { choose() }
            Button(action: bell) {
                Image(systemName: watched ? "bell.fill" : "bell").font(.body.weight(.semibold)).foregroundStyle(DS.accentText)
                    .frame(width: DS.hit, height: DS.hit).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(watched ? "Stop watching the \(d.line)" : "Watch the \(d.line): get told when it's late, early or cancelled")
        }
        .padding(.vertical, 10)
        .opacity(gone ? 0.55 : 1)
        .overlay(alignment: .top) { Rectangle().fill(DS.divider).frame(height: 1) }
    }
}

/// A trip in a list of what leaves (the next trains, or buses with their whole way): its line, rank and how it runs,
/// the train's length and how busy, and when.
struct DSTripRow: View {
    let trip: DoorTrip
    var head: String? = nil
    var extra: String? = nil
    var info: RailInfo? = nil
    var watched = false
    var mine = false
    var saved = false
    var body: some View {
        let r = trip.first, last = trip.last
        let st = RideText.status(r, info, saved: saved)
        let gone = r.cancelled || info?.cancelled == true
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 6) {
                DSLinePill(line: r.isTrain ? Transit.trainLabel(r.line) : r.line, train: r.isTrain)
                if let c = info?.crowd, c > 0 { DSCrowd(level: c, words: false) }
            }
            .frame(width: 46, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    DSGrade(grade: trip.rides.count == 1 ? r.grade : last.grade, size: 20)
                    Text(head ?? (r.isTrain ? "\(r.name) to \(Fmt.place(last.toStop))" : "From \(Fmt.place(r.fromStop))")).font(DS.bodyStrong).foregroundStyle(DS.text).lineLimit(2)
                }
                if mine || watched {
                    HStack(spacing: 6) {
                        if mine { tag("Your plan", icon: "checkmark") }
                        if watched { tag("Watching", icon: "bell.fill") }
                    }
                }
                if !st.text.isEmpty {
                    Text(st.text).font(DS.footnoteStrong).monospacedDigit().foregroundStyle(st.warn ? DS.warning : st.ok ? DS.accentText : DS.secondary)
                }
                TrainNoticeLines(rides: trip.rides, action: false, limit: 2)          // (0.52.1)
                Text(extra ?? "\(trip.rideLabel) · arrives \(Fmt.hhmm(last.arrival))").font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary)
                if r.isTrain, let s = info?.size {
                    Text(s.text).font(DS.footnote).foregroundStyle(s.warn ? DS.warning : DS.secondary)
                    if let l = s.layout { ConsistView(layout: l) }
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                Text(Fmt.hhmm(r.departure)).font(DS.bigNumber).monospacedDigit().foregroundStyle(DS.text).strikethrough(gone)
                if !saved { Text(Self.when(r.departure)).font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary) }
            }
        }
        .padding(.vertical, 10)
        .opacity(!gone && r.departure < Date().addingTimeInterval(-60) ? 0.55 : 1)
        .contentShape(Rectangle())
        .overlay(alignment: .top) { Rectangle().fill(DS.divider).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    private func tag(_ t: String, icon: String) -> some View {
        Label(t, systemImage: icon).font(DS.caption).foregroundStyle(DS.accentSoftText)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(DS.accentSoft, in: Capsule())
    }

    static func when(_ d: Date) -> String {
        let m = Int((d.timeIntervalSinceNow / 60).rounded())
        if m <= -1 { return "left \(-m) min ago" }
        return m == 0 ? "now" : "in \(m) min"
    }
}

// MARK: the alarm

/// Wake up / get off now: the stop, how far, and one thing to do, hold to stop the alarm.
struct AlarmViewNew: View {
    @EnvironmentObject var trip: TripManager
    @ObservedObject private var door = DoorSideStore.shared     // (0.42.11)
    @ScaledMetric(relativeTo: .largeTitle) private var big: CGFloat = 64
    var approach: Bool { if case .alarm(let a) = trip.phase { return a }; return true }
    /// The warning colour as a fill, the same in light and dark (white text on it 5.9:1).
    private let alarmFill = Color(hex: 0xA84219)

    var body: some View {
        // the words scroll at large text; the one thing to do stays on screen
        ScrollView {
            VStack(alignment: .leading, spacing: DS.s16) {
                Image(systemName: "bell.and.waves.left.and.right.fill").font(.system(size: 44, weight: .bold))
                    .foregroundStyle(.white)
                    .symbolEffect(.pulse, options: .repeating)
                    .padding(.top, DS.s24)
                    .accessibilityHidden(true)
                Text(approach ? "Wake up" : "Get off now").font(DS.hero(min(big, 96))).foregroundStyle(.white)
                    .lineLimit(2).minimumScaleFactor(0.6)
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: DS.s8) {
                    Text(trip.leg?.to.name ?? "").font(DS.title).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                    Text(approach ? "\(Fmt.distance(trip.distance ?? 0)) to go. Get ready to get off." : "You’re at \(trip.leg?.to.short ?? "your stop").")
                        .font(DS.body).monospacedDigit().foregroundStyle(.white.opacity(0.92)).fixedSize(horizontal: false, vertical: true)
                    if let n = trip.nextText { Text(n).font(DS.callout).monospacedDigit().foregroundStyle(.white.opacity(0.92)).fixedSize(horizontal: false, vertical: true) }
                    // (0.42.11) which side you get out (asked before: nothing is asked while it rings)
                    if let d = door.line(for: trip.leg?.to.name) {
                        Text(d).font(DS.bodyStrong).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.horizontal, DS.s20).padding(.bottom, DS.s16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .safeAreaInset(edge: .bottom) {
            DSHoldButton(title: "Hold to stop alarm", seconds: 1.2, icon: "bell.slash.fill", fill: DS.surface) { trip.stopAlarm() }
                .padding(.horizontal, DS.s20).padding(.top, DS.s8).padding(.bottom, DS.s8)
                .background(alarmFill)
        }
        .background(alarmFill.ignoresSafeArea())
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}

/// (0.54.21) The wake-up while you're clearly awake (the app in front): no alarm, a strong haptic and this card. One
/// thing to do, Got it (it stops the wake-up for this stop); not tapped within a minute, the alarm rings as usual.
/// The calm page with the warning colour only on its icon: attention without the alarm's full red (that one means it
/// rings).
struct GentleArriveView: View {
    @EnvironmentObject var trip: TripManager
    @ObservedObject private var door = DoorSideStore.shared
    @ScaledMetric(relativeTo: .largeTitle) private var big: CGFloat = 40

    var body: some View {
        let stop: String = trip.leg?.to.short ?? "your stop"
        ScrollView {
            VStack(alignment: .leading, spacing: DS.s16) {
                Image(systemName: "bell.badge.fill").font(.system(size: 40, weight: .bold))
                    .foregroundStyle(DS.warning)
                    .symbolEffect(.bounce, options: .nonRepeating)
                    .padding(.top, DS.s24)
                    .accessibilityHidden(true)
                Text(ArrivalAlert.cardTitle(stop: stop)).font(DS.hero(min(big, 56))).foregroundStyle(DS.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: DS.s8) {
                    if let a = trip.frameArrival {          // (travel S1c) the frame's arrival and metres
                        Text("There at \(Fmt.hhmm(a)) · \(Fmt.distance(trip.frameMetres ?? 0)) to go").font(DS.body).monospacedDigit()
                            .foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("\(Fmt.distance(trip.frameMetres ?? trip.distance ?? 0)) to go").font(DS.body).monospacedDigit().foregroundStyle(DS.secondary)
                    }
                    if let d = door.line(for: trip.leg?.to.name) {
                        Text(d).font(DS.bodyStrong).foregroundStyle(DS.text).fixedSize(horizontal: false, vertical: true)
                    }
                    Text("No alarm while you’re on your phone. Not tapped within a minute, it rings as usual.")
                        .font(DS.footnote).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, DS.s20).padding(.bottom, DS.s16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .safeAreaInset(edge: .bottom) {
            DSPrimaryButton(title: ArrivalAlert.gotIt, icon: "checkmark") { trip.stopAlarm() }
                .padding(.horizontal, DS.s20).padding(.top, DS.s8).padding(.bottom, DS.s8)
                .background(DS.page)
        }
        .background(DS.page.ignoresSafeArea())
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}

// MARK: a change, and the end of the trip

struct ArrivalViewNew: View {
    @EnvironmentObject var trip: TripManager
    @EnvironmentObject var ns: NSStore
    var browse: (() -> Void)? = nil             // to the map and the boards, while the change stays open
    @State private var pop = false
    @State private var walkTo: WalkTarget?
    @ScaledMetric(relativeTo: .largeTitle) private var big: CGFloat = 52
    private var nextLeg: Leg? { trip.phase == .transfer ? trip.legs[safe: trip.index + 1] : nil }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.s16) {
                    if let n = nextLeg { change(n) } else { arrived }
                }
                .padding(.horizontal, DS.s16).padding(.top, DS.s8).padding(.bottom, DS.s16)
            }
            // (0.46.1) the status bar keeps the page behind it: what scrolls up goes under it, never over the clock
            // (field, 1 December: "You're at 's-He…" over 18:53)
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear.frame(height: 0).background(DS.page, ignoresSafeAreaEdges: .top)
            }
            VStack(spacing: 6) {
                if nextLeg != nil {
                    // (travel S2b, SPEC 4.6 rule 8) by hand through the start gate's `byHand`: at a change, a ride runs (near)
                    DSPrimaryButton(title: "Start next leg", icon: "play.fill") { if trip.nextLegByHand() { trip.nextLeg() } } // TC: hand S2b
                    Button { trip.endTrip(byHand: true) } label: {
                        Text("End trip here").font(DS.bodyStrong).foregroundStyle(DS.secondary)
                            .frame(maxWidth: .infinity, minHeight: DS.hit).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    DSPrimaryButton(title: "Done", icon: "checkmark") { trip.endTrip() }
                }
            }
            .padding(.horizontal, DS.s16).padding(.top, 10).padding(.bottom, 6)
            .background(DS.page)
        }
        .background(DS.page.ignoresSafeArea())
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .fullScreenCover(item: $walkTo) { WalkGuideView(target: $0) { _ in walkTo = nil } }      // (0.42.4) Walk there: the arrows at once
        .onAppear { withAnimation(.spring(response: 0.45, dampingFraction: 0.6)) { pop = true } }
        .task(id: trip.index) {
            while !Task.isCancelled {
                if nextLeg != nil { await trip.loadUpcoming() }
                try? await Task.sleep(nanoseconds: 20_000_000_000)
            }
        }
    }

    /// You're there: a tick, where, and how the trip went.
    @ViewBuilder private var arrived: some View {
        Image(systemName: "checkmark.circle.fill").font(.system(size: 64, weight: .bold)).foregroundStyle(DS.accentText)
            .scaleEffect(pop ? 1 : 0.6).opacity(pop ? 1 : 0)
            .padding(.top, DS.s24)
            .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 4) {
            Text(trip.route?.isFixed == false ? "You’re at \(trip.arrivedAt ?? trip.route?.station.short ?? "your stop")" : trip.direction == .home ? "You’re home" : "You’re in \(RoleWords.current.toSchoolWord)")
                .font(DS.hero(min(big, 64))).foregroundStyle(DS.text).lineLimit(3).minimumScaleFactor(0.6)
                .accessibilityAddTraits(.isHeader)
            Text("Trip finished.").font(DS.body).foregroundStyle(DS.secondary)
        }
        if let s = trip.lastScore { DSScoreCard(result: s) }
    }

    /// A change: where you are, the next bus or train big, and what else leaves.
    @ViewBuilder private func change(_ n: Leg) -> some View {
        if let browse {
            DSQuietButton(title: "Map", icon: "chevron.left", action: browse)
                .accessibilityLabel("Back to the map. Your change stays open.")
        }
        VStack(alignment: .leading, spacing: 4) {
            Text("You’re at \(trip.arrivedAt ?? trip.leg?.to.short ?? "")").font(DS.subStrong).foregroundStyle(DS.secondary)
            Text("Change at \(trip.leg?.to.short ?? "")").font(DS.largeTitle).foregroundStyle(DS.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
        if let o = trip.otherAtStop { OtherAtStopCard(alert: o) }  // (0.39.1)
        if let g = trip.frameGuide {
            // (0.39) the platforms, the walk, the minutes; missed: the one you make instead, one tap to switch
            // (travel S3a, INV-13) the guide made from the frame's next ride
            ChangeGuideRows(guide: g, at: trip.leg?.to.short ?? n.from.short).dsPanel()
        }
        if let f = trip.changeFaster, trip.changeShown {
            // (0.46.1) another bus gets there clearly sooner: quietly, one tap to take it (travel S3b, INV-16: while the
            // change is shown)
            DSFasterNote(offer: f).dsPanel()
        }
        if let r = trip.frameNextRide, let c = trip.changeChoices.first(where: { $0.tripId == r.tripId }), c.origin, c.delayMinutes >= 5 {
            // (0.46.1) field, 1 December: the 306 "+21" at the stop its trip starts from left at 18:59 after all
            Label("It starts here: the \(c.delayMinutes) min late is only a guess. Be at \(ChangeChoices.fromWords(letter: c.letter, stop: Fmt.place(c.stop))) by \(Fmt.hhmm(Date(timeIntervalSince1970: c.scheduled))).",
                  systemImage: "exclamationmark.circle")
                .font(DS.subStrong).monospacedDigit().foregroundStyle(DS.warning)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let r = trip.frameNextRide {
            // (0.20.4) where to go for the next one, which one, the walk there (travel S3a, INV-13: the frame's next ride,
            // its own departure; a missed one never: the first ride offered instead)
            let stop = GoToCard.leavesFrom(r, or: n.from)
            GoToCard(ride: r, info: r.isTrain ? ns.rail(r) : nil, stop: stop, here: trip.lastFix, findWalk: true, toward: n.to.short,
                     footer: changeFooter,
                     walk: {
                         walkTo = WalkTarget(name: Fmt.place(r.fromStop), lat: stop.latitude, lon: stop.longitude, rail: r.isTrain,
                                             catchText: "the \(GoStore.what(r)) at \(Fmt.hhmm(r.departure))", leaves: r.departure,
                                             spot: WalkTarget.spotOf(r, r.isTrain ? ns.rail(r) : nil))
                     })
        } else {
            VStack(alignment: .leading, spacing: DS.s12) {
                DSHeader(title: "Next", sub: trip.frameTripEnd.map { "\(trip.finalName) around \(Fmt.hhmm($0))" })
                Text("\(n.mode.title) to \(n.to.short)").font(DS.bodyStrong).foregroundStyle(DS.text)
                Text("It starts by itself once you’re on board.").font(DS.footnote).foregroundStyle(DS.secondary)
            }
            .dsPanel()
        }
        let dest: String = n.mode == .train || !RoleWords.current.onCorridor ? n.to.short : "Veghel"
        if n.mode == .bus && !trip.changeChoices.isEmpty && trip.changeShown {
            // (0.46.1) every stop letter's buses that get there, the first there on top (`ChangeChoices`)
            DSChangeChoiceList(choices: trip.changeChoices, dest: dest, mine: trip.plannedRide(trip.index + 1)?.tripId ?? trip.frameChange?.ride.key,
                               run: trip.choicesRun)
                .dsPanel()
        } else {
            DSTransferList(all: trip.upcoming, updated: trip.upcomingAt, error: trip.upcomingError, mode: n.mode,
                           dest: dest, asOf: trip.upcomingAsOf)
                .dsPanel()
        }
    }

    /// Under the Go to card at a change: "Breda around 16:40. It starts by itself once you're on board."
    private var changeFooter: String {
        let around: String? = trip.frameTripEnd.map { "\(trip.finalName) around \(Fmt.hhmm($0))." }      // (travel S3a, INV-36)
        return [around, "It starts by itself once you’re on board."].compactMap { $0 }.joined(separator: " ")
    }

    static func inMinutes(_ d: Date, now: Date) -> String {
        let m = Int((d.timeIntervalSince(now) / 60).rounded())
        return m <= -1 ? "left \(-m) min ago" : m == 0 ? "now" : "in \(m) min"
    }
}

/// The trip's score out of 500, its rank and what it means.
struct DSScoreCard: View {
    let result: ScoreResult
    var body: some View {
        let e = result.entry
        VStack(alignment: .leading, spacing: DS.s12) {
            HStack(alignment: .center, spacing: DS.s16) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(e.score)").font(DS.hero(44)).monospacedDigit().foregroundStyle(DS.text)
                    Text("of 500").font(DS.footnoteStrong).foregroundStyle(DS.secondary)
                }
                DSGrade(grade: e.grade, size: 48)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Score \(e.score) of 500, \(e.grade) rank")
            Text("\(Int(e.mins.rounded())) min\(e.est ? ". Your next trips on this route are compared with this one." : ". The fastest possible is about \(e.ref) min.")")
                .font(DS.sub).monospacedDigit().foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
            if let f = result.flag { Text(f).font(DS.headline).foregroundStyle(DS.accentText) }
        }
        .dsPanel()
    }
}

/// The next buses or trains for your next leg (at a change): tap a train to be told about its platform.
struct DSTransferList: View {
    @State private var earlier = false
    let all: [PanelTrip]
    let updated: Date?
    let error: String?
    let mode: Mode
    let dest: String
    var asOf: Date? = nil
    @EnvironmentObject var ns: NSStore
    @EnvironmentObject var watch: WatchStore
    @EnvironmentObject var planner: Planner
    var body: some View {
        let what = mode == .train ? "trains" : "buses"
        let mine = planner.chosen?.tripIds ?? []
        let list = Array(all.filter { $0.trip.first.departure > Date().addingTimeInterval(earlier ? -30 * 60 : -60) }.prefix(earlier ? 10 : 6))
        let emptyNote: String = error ?? (updated == nil ? "Looking up the next \(what)…"
                                     : asOf != nil ? "Couldn’t load the next \(what) just now. It tries again in a minute." : "No \(what) to \(dest) coming up.")
        VStack(alignment: .leading, spacing: 0) {
            DSHeader(title: "Next \(what) to \(dest)", sub: asOf.map { Snapshots.asOf($0) } ?? updated.map { "updated \(Fmt.hhmm($0))" })
                .padding(.bottom, 6)
            if list.isEmpty {
                HStack(spacing: 10) {
                    if updated == nil && error == nil { ProgressView() }
                    Text(emptyNote).font(DS.sub).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, DS.s8)
            }
            ForEach(list) { p in
                let t = p.trip, f = t.first, rail = f.isTrain, info = ns.rail(f)
                let plat = info?.track ?? f.platform
                let row = DSTripRow(trip: t, head: rail ? "\(f.name.isEmpty ? "Train" : f.name) to \(f.headsign.isEmpty ? p.to.short : Fmt.place(f.headsign))" : "To \(Fmt.place(t.last.toStop))",
                                    extra: "\(t.rideLabel) · arrives \(Fmt.hhmm(t.last.arrival))\(plat.map { " · platform \($0)" } ?? "")",
                                    info: info, watched: rail && watch.isWatched(f, from: p.from), mine: mine.contains(f.tripId), saved: asOf != nil)
                if rail {
                    Button { _ = watch.toggle(t, from: p.from, to: p.to) } label: { row }
                        .buttonStyle(.plain)
                        .accessibilityHint(watch.isWatched(f, from: p.from) ? "Tap to stop watching it" : "Tap to be told if its platform changes or it runs late")
                } else {
                    row
                }
            }
            Button { withAnimation(DS.quick) { earlier.toggle() } } label: {
                Text(earlier ? "Hide earlier ones" : "Show earlier ones").font(DS.subStrong).foregroundStyle(DS.accentText)
                    .frame(minWidth: DS.hit, minHeight: DS.hit).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if mode == .train { Text("Tap a train to be told if its platform changes or it runs late.").font(DS.footnote).foregroundStyle(DS.secondary) }
        }
    }
}

// (0.45.0) The change bar (`ChangeBarNew`) and the ride bar (`RideBarNew`) went: the trip dock is both now
// (`TripDockBar`: `DockChange`, `DockRide`).

// MARK: the change guide (0.39)

/// The change ahead, guided (`ChangeGuide`): "Platform 5 → 7 · 3 min walk", "4 min to change"; when your ride's live
/// times have you there too late for the planned one: "You’ll miss the 08:12 — take the 08:27 from platform 4", and one
/// tap to switch the rest of the trip to it.
struct ChangeGuideRows: View {
    @EnvironmentObject var trip: TripManager
    let guide: ChangeGuide.Guide
    let at: String

    var body: some View {
        let g = guide
        let line: String = [g.platforms, g.walk].compactMap { $0 }.joined(separator: " · ")
        VStack(alignment: .leading, spacing: DS.s8) {
            if let m = g.missText {
                Label(m, systemImage: "exclamationmark.triangle.fill")
                    .font(DS.bodyStrong).monospacedDigit().foregroundStyle(DS.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .firstTextBaseline, spacing: DS.s8) {
                Image(systemName: "arrow.triangle.swap").foregroundStyle(g.tight ? DS.warning : DS.accentText)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(g.countdown) at \(at)").font(DS.subStrong).monospacedDigit()
                        .foregroundStyle(g.tight ? DS.warning : DS.text).fixedSize(horizontal: false, vertical: true)
                    if let n = g.note {
                        // (0.42.3) "Look out for it" (no live time, it may have left), "Tight — run"
                        Text(n).font(DS.sub).foregroundStyle(g.tight ? DS.warning : DS.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if !line.isEmpty {
                        Text(line).font(DS.sub).monospacedDigit().foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            if trip.canSwitchChange {
                DSQuietButton(title: trip.switchingChange ? "Planning the rest…" : "Switch to the \(Fmt.hhmm(g.target.departure))",
                              icon: "arrow.triangle.branch", full: true) {
                    Task { await trip.switchChange() }
                }
                .disabled(trip.switchingChange)
                .accessibilityHint("Plans the rest of your trip from \(at) with this one")
            }
        }
    }
}

/// (0.43.4) No headphones while this leg's wake-up is armed: "No headphones: the alarm will only buzz", with "Out loud
/// this ride" (this ride only, never stored; the rest of the train hears it then). Gone when headphones come in.
struct BuzzOnlyNote: View {
    @EnvironmentObject var trip: TripManager
    var body: some View {
        if trip.buzzOnly {
            VStack(alignment: .leading, spacing: DS.s8) {
                Label { Text(RingRule.buzzOnlyText).font(DS.subStrong).foregroundStyle(DS.text).fixedSize(horizontal: false, vertical: true) }
                    icon: { Image(systemName: "speaker.slash.fill").foregroundStyle(DS.warning) }
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { trip.loudThisRide = true }
                } label: {
                    Label(RingRule.loudThisRideTitle, systemImage: "speaker.wave.2.fill")
                        .font(DS.subStrong).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered).tint(DS.warning)
                .accessibilityHint("The alarm rings out of the speaker on this ride only")
            }
            .padding(DS.s12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: DS.inner(DS.cardRadius, padding: DS.s8), style: .continuous))
            .transition(.opacity)
        }
    }
}

extension RideViewNew {
    /// "one of two Bus 306s or the Bus 60" (the same line twice is two of them close together, not two lines).
    static func choosingText(_ c: [Vehicle]) -> String {
        var order: [String] = [], count: [String: Int] = [:], title: [String: String] = [:]
        for v in c {
            if count[v.line] == nil { order.append(v.line); title[v.line] = v.title }
            count[v.line, default: 0] += 1
        }
        return order.map { l in
            let n = count[l] ?? 1
            return n > 1 ? "one of \(n == 2 ? "two" : "\(n)") \(title[l] ?? l)s" : "the \(title[l] ?? l)"
        }.joined(separator: " or ")
    }
}
