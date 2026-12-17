import CoreLocation
import SwiftUI

/// Fastest trip in the new look (0.20, phase 2): the map with your way, one big card with when to leave and what to
/// take, the watching, the other ways, and "I'm on it". It does all the old `GoView` does, over the same `GoStore`.
/// (0.48.0, overhaul 3.2) The trip dock, open: a large sheet over the tabs (`RootView`), no longer a screen of its own.
/// Swipe it down (or its chevron) and the trip is in the dock again, still watched; a tap on another way takes it.
struct GoViewNew: View {
    @EnvironmentObject var go: GoStore
    @EnvironmentObject var trip: TripManager
    @EnvironmentObject var live: LiveStore
    @EnvironmentObject var ns: NSStore
    @State private var walkTo: WalkTarget?
    /// (0.49.0, overhaul 3.3) The pages inside this sheet (`SheetPages`): the stops around you and a stop in them, a ride's
    /// route, How steady, Somewhere else. A sheet never opens a sheet: they push inside it, ‹ back to the trip.
    @State private var pages: [String] = []
    @State private var route: LiveTrackTarget?
    @State private var stopPick: NearbyPick?
    @ObservedObject private var ask = OpenTripAsk.shared
    /// (travel S6a) The dock machine (`frame.dock`): its at-stop bit, may be late and hurry are the ones the dock and the
    /// chosen page show (dock-14, INV-26); a new frame redraws this card.
    @ObservedObject private var travel: TravelHost = TravelHost.shared
    @State private var mapFocus = 0                 // the Go to card's On the map: the map shows the stop and the walk
    @State private var walkMetres: Double?          // the walk to the stop on foot, from the map
    @State private var gpsLater: (trip: String, at: Date)?      // the later time its GPS allows at your stop, from the map (0.24.5)
    @ScaledMetric(relativeTo: .largeTitle) private var big: CGFloat = 52
    /// (0.52.4) Open in place in the dock, over the home map (`DockSheet`): no map of its own, no chevron; medium shows
    /// the stop card (the wait and its options), large the whole trip. Nil: the sheet over the tabs, with its map.
    var inPlace: DockSheet.Detent? = nil
    /// (0.54.0) The floating button's height in the dock (its fade included): the cards' bottom inset.
    @State private var footHeight: CGFloat = 0
    /// (power P3, 2.8, D3) The watching bell pulses a few seconds when watching starts, then stays still (`CalmMotion`).
    @State private var bellPulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationStack(path: screens) {
            Group {
                // (0.55.0, concept T2 "Leave-in hero") the trip, opened all the way: the chosen trip page. (0.54.17, field:
                // half open it still showed the old Go to card) medium too: the same page made small (`DockDetent`)
                if showsChosen { chosenPage } else if inPlace != nil { inPlacePage } else { tripPage }
            }
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: String.self) { page($0) }
        }
        .tint(DS.accentText)
        // (0.42.4: not while you ride: it planned the stops around you again every 250 m, and its requests queued in
        // front of the look at what you got on)
        .onChange(of: go.atVehicleSpeed) { _, fast in if fast { pages = SheetPages.drop(pages, "stops") } }
        .onChange(of: NearbyOverview.canOpen(go)) { _, can in if !can { pages = SheetPages.drop(pages, "stops") } }
        // (0.49.0) the Trips tab's "Stops around you": this sheet on that page
        .onAppear { takeAsk() }
        .onChange(of: ask.stops) { _, _ in takeAsk() }
        .fullScreenCover(item: $walkTo) { WalkGuideView(target: $0) { _ in walkTo = nil } }      // (0.42.4) Walk there: the arrows at once
        // (0.54.3) "Start anyway", over the open trip's sheet (in place, the root asks)
        .modifier(FarStartAlert(go: go, enabled: inPlace == nil))
    }

    /// The navigation stack's path: the pages with a screen of their own. Its own back (‹, a swipe from the edge) pops them
    /// here too (a stop inside the stops goes with them).
    private var screens: Binding<[String]> {
        Binding(get: { SheetPages.screens(pages) }, set: { n in
            var p: [String] = pages
            while SheetPages.screens(p).count > n.count { p = SheetPages.back(p).pages }
            pages = p
        })
    }

    private func push(_ p: String) { withAnimation(DS.move) { pages = SheetPages.push(pages, p) } }

    private func openRoute(_ t: LiveTrackTarget) {
        route = t
        push("route")
    }

    private func takeAsk() {
        guard ask.stops > ask.taken else { return }
        ask.taken = ask.stops
        if NearbyOverview.canOpen(go) && !go.atVehicleSpeed && !go.movingUnknown { pages = SheetPages.push([], "stops") }
    }

    /// A stop in the stops around you (drawn in their page, under their map).
    private var stopBinding: Binding<NearbyPick?> {
        Binding(get: { pages.contains("stop") ? stopPick : nil }, set: { v in
            if let v {
                stopPick = v
                withAnimation(DS.move) { pages = SheetPages.push(pages, "stop") }
            } else {
                withAnimation(DS.move) { pages = SheetPages.drop(pages, "stop") }
            }
        })
    }

    @ViewBuilder private func page(_ p: String) -> some View {
        switch p {
        case "stops":
            // (‹ Your trip: back to the trip, the stop open in it too)
            NearbyOverview(picked: stopBinding, onClose: { withAnimation(DS.move) { pages = SheetPages.drop(pages, "stops") } }, onTaken: {
                // (0.49.0) the one you took is your trip: back in the dock, the sheet closed (where you were)
                pages = []
                withAnimation(.easeInOut(duration: 0.35)) { GoStore.back(go) }
            })
            .toolbar(.hidden, for: .navigationBar)
        case "route":
            if let r = route {
                LiveBusSheet(target: r, embedded: true)
            }
        case "steady":
            SteadySheetNew(embedded: true)
        case "elsewhere":
            DestinationSheetNew(embedded: true) { d in live.go(to: d); go.retarget(d.place) }
        default:
            EmptyView()
        }
    }

    private var tripPage: some View {
        GeometryReader { g in
            let bar: CGFloat = 64                                   // the buttons along the top (under the sheet's handle)
            let foot: CGFloat = 136                                 // the buttons along the bottom (0.43.5: two rows)
            let window = max(200, (g.size.height - bar) * 0.40)     // the map you see above the cards
            ZStack(alignment: .top) {
                GoMap(ride: go.arrived ? nil : go.best?.first, here: go.here,
                      top: g.safeAreaInsets.top + bar, bottom: g.safeAreaInsets.top + bar + window, saved: go.asOf != nil,
                      focus: mapFocus, onWalk: { walkMetres = $0 }, onLater: { id, at in gpsLater = at.map { (trip: id, at: $0) } })
                    .ignoresSafeArea()
                // (the map takes your hand in its window (0.20.1): the cards scroll below it, not over it)
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: DS.s12) {
                        content
                    }
                    .padding(.horizontal, DS.edge).padding(.top, 10).padding(.bottom, foot + 16)
                }
                .mask {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 12)
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 28)
                        Color.clear.frame(height: foot - 18)
                    }
                }
                .padding(.top, bar + window - 16)
                VStack(spacing: 0) {
                    // (0.48.0) the sheet's own swipe down docks it (`RootView.closedByHand`)
                    topBar(close: true).padding(.top, DS.s8).frame(height: bar)
                    Spacer(minLength: 0)
                    bottom
                }
            }
        }
        .background(DS.page.ignoresSafeArea())
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    /// (0.52.4) In the dock, over the home map: the cards and the buttons, nothing drawn twice.
    private var inPlacePage: some View {
        VStack(spacing: 0) {
            if inPlace == .large { topBar(close: false).padding(.bottom, DS.s8) }
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: DS.s12) {
                    content
                }
                // (0.54.0) the last card scrolls fully clear of the button floating over it
                .padding(.horizontal, DS.edge).padding(.top, 2).padding(.bottom, DS.s12 + footHeight)
            }
            // (0.54.0, field: "the grey around it looks weird", "the hard line") the button floats over the cards: no
            // band and no edge behind it, only a soft fade into the sheet's own colour above it
            .overlay(alignment: .bottom) {
                bottom
                    .padding(.top, 24)
                    .background(alignment: .top) {
                        LinearGradient(stops: [.init(color: DS.page.opacity(0), location: 0),
                                               .init(color: DS.page, location: min(1, 24 / max(24, footHeight))),
                                               .init(color: DS.page, location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                            .allowsHitTesting(false)
                    }
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }, action: { footHeight = $0 })
            }
        }
        .background(DS.page)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    /// (0.55.0) The chosen trip page: a trip to show that isn't the one you're on already (that keeps its card).
    private var showsChosen: Bool {
        guard let b = go.best, !go.arrived else { return false }
        return b.first.fromId != "onboard"
    }

    /// (0.55.0, T2) The close chevron: back to the dock in place; the sheet over the tabs docks the trip (as before).
    private var chosenPage: some View {
        var entries: [ChosenTripView.Entry] = []
        entries.append(ChosenTripView.Entry(title: "School", icon: "graduationcap.fill") { to(.toSchool) })
        entries.append(ChosenTripView.Entry(title: "Home", icon: "house.fill") { to(.home) })
        for d in live.recents.prefix(3) {
            entries.append(ChosenTripView.Entry(title: d.name, icon: "mappin") { live.go(to: d); go.retarget(d.place) })
        }
        entries.append(ChosenTripView.Entry(title: "Somewhere else…", icon: "magnifyingglass") { push("elsewhere") })
        return ChosenTripView(title: "To \(destWord)", menu: entries, close: {
            if inPlace != nil { DockSheetStore.shared.reset() } else { withAnimation(.easeInOut(duration: 0.35)) { GoStore.back(go) } }
        }, walk: { walkTo = $0 }, detent: inPlace, route: { f in
            openRoute(LiveTrackTarget(tripId: f.tripId, line: f.line, headsign: f.headsign.isEmpty ? Fmt.place(f.toStop) : f.headsign,
                                        stopName: f.fromStop, time: f.departure, rail: f.isTrain))
        })
        .background(DS.surface.ignoresSafeArea())
    }

    private var destWord: String { go.dest.short }
    /// It's on the ride you chose in Plan (not the fastest it picked itself).
    private var onChosen: Bool { go.chosen.map { $0.first.tripId == go.best?.first.tripId } ?? false }
    /// The big card's heading: "Fastest way to Breda", "For your 09:00 class", "The one you chose · to Eindhoven".
    private var heading: String {
        OpenTrip.heading(dest: destWord, home: goingHome, chosen: onChosen, label: go.deadlineLabel)
    }
    /// Home is Veghel, unless you picked somewhere yourself.
    private var goingHome: Bool { go.dest == .home && live.custom == nil }

    // MARK: top

    /// `close`: with its chevron (the sheet over the tabs); in the dock, the grabber does that.
    private func topBar(close: Bool) -> some View {
        HStack(spacing: DS.s8) {
            // (0.45.0) back never stops the watching: it docks the trip at the bottom (× in the dock lets it go); there
            // already, nothing is left to watch and back closes it
            if close {
                DSRoundButton(icon: go.arrived ? "xmark" : "chevron.down",
                              label: go.arrived ? "Close" : "Close. It keeps watching, in the dock.") {
                    withAnimation(.easeInOut(duration: 0.35)) { GoStore.back(go) }
                }
            }
            Spacer(minLength: 4)
            Menu {
                Button { to(.toSchool) } label: { Label(RoleWords.current.toSchoolMenu, systemImage: "graduationcap.fill") }
                Button { to(.home) } label: { Label(RoleWords.current.homeMenu, systemImage: "house.fill") }
                if !live.recents.isEmpty {
                    Section("Recent") {
                        ForEach(live.recents) { d in
                            Button { live.go(to: d); go.retarget(d.place) } label: { Label(d.name, systemImage: "mappin") }
                        }
                    }
                }
                Button { push("elsewhere") } label: { Label("Somewhere else…", systemImage: "magnifyingglass") }
            } label: {
                HStack(spacing: 6) {
                    Text(goingHome ? "Home" : "To \(destWord)").font(DS.subStrong).lineLimit(1).minimumScaleFactor(0.7)
                    Image(systemName: "chevron.down").font(.caption.weight(.bold))
                }
                .foregroundStyle(DS.text)
                .padding(.horizontal, 16).frame(minHeight: DS.hit)
                .background(DS.surface, in: Capsule())
                .dsFloat()
            }
            .accessibilityLabel("Where you’re going: \(destWord). Tap to change.")
            HStack(spacing: 6) {
                Circle().fill(go.demo ? DS.warning : go.watching ? DS.accent : DS.secondary).frame(width: 8, height: 8)
                Text(go.demo ? "Demo" : go.watching ? "Watching" : "Stopped").font(DS.footnoteStrong)
            }
            .foregroundStyle(DS.text)
            .padding(.horizontal, 12).frame(minHeight: DS.hit)
            .background(DS.surface, in: Capsule())
            .dsFloat()
            .accessibilityElement(children: .combine)
        }
        .padding(.horizontal, DS.edge)
    }

    private func to(_ d: Direction) {
        live.go(to: nil)
        if trip.direction != d { withAnimation(.easeInOut(duration: 0.6)) { trip.pick(d) } }
        go.retarget(d == .toSchool ? .school : .home)
    }

    // MARK: what's on it

    @ViewBuilder private var content: some View {
        if go.arrived {
            message(icon: "checkmark.circle.fill", title: "You’re at \(destWord)", text: "Nothing to catch: you’re there. It stopped watching.")
        } else if let t = go.best {
            if t.first.fromId != "onboard" { goToCard(t) }
            heroCard(t)
            if NearbyOverview.canOpen(go) && !go.atVehicleSpeed && !go.movingUnknown { NearbyOpenButton { push("stops") } }
            if t.first.fromId != "onboard" && !t.first.fromId.isEmpty { fromStopCard(t) }
            watchingCard(t)
            if !go.others.isEmpty { compareCard(t) }
        } else if go.movingUnknown {
            message(icon: "tram.fill", title: "You’re going fast",
                    text: "On a train or bus? It’s finding which one, to plan from there. In a car, it plans once you stop.", spinner: true)
        } else if go.slow {
            message(icon: "wifi.exclamationmark", title: "Slow connection",
                    text: "Still getting the trips to \(destWord). It shows them as soon as they’re in.", spinner: true)
        } else if go.lookingOnBoard {
            message(icon: "bus.fill", title: "Are you on a bus or train?",
                    text: "Checking how you’re moving. If you’re on one, it plans from there: stay on, or where to change.", spinner: true)
        } else if let e = go.error {
            // (0.48.0) the DS error, in plain words (Watch again under it once it stops)
            DS.ErrorState(text: "Nothing found yet. \(e)", icon: "exclamationmark.triangle")
                .dsCard(padding: 0)
        } else {
            message(icon: "location.magnifyingglass", title: "Finding your fastest way",
                    text: "From where you are to \(destWord): every bus and train, live.", spinner: true)
        }
        if !go.watching && !go.arrived {
            DSQuietButton(title: "Watch again", icon: "bell.badge", full: true) { go.again() }
        }
    }

    private func message(icon: String, title: String, text: String, spinner: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: DS.s8) {
            HStack(spacing: 10) {
                if spinner { ProgressView().tint(DS.accentText) } else { Image(systemName: icon).font(.title3.weight(.semibold)).foregroundStyle(DS.accentText) }
                Text(title).font(DS.title).foregroundStyle(DS.text).accessibilityAddTraits(.isHeader)
            }
            Text(text).font(DS.callout).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
        .accessibilityElement(children: .combine)
    }

    // MARK: the big card: when to leave, what to take

    private func heroCard(_ t: DoorTrip) -> some View {
        let f = t.first
        let info = f.isTrain ? ns.rail(f) : nil
        let st = RideText.status(f, info, saved: go.asOf != nil)      // (the saved answer doesn't say "On time")
        let track = info?.track ?? f.platform ?? ""
        let aboard = go.onBoard?.tripId == f.tripId && f.fromId == "onboard"
        let fromLine = aboard ? "Stay on until \(Fmt.place(f.toStop))" : "From \(Fmt.place(f.fromStop))" + (track.isEmpty ? "" : " · platform \(track)")
        let toName = Fmt.place(f.headsign.isEmpty ? f.toStop : f.headsign)
        let changes = t.rides.count > 1 ? " · \(t.rides.count - 1) change\(t.rides.count > 2 ? "s" : "")" : ""
        // (0.40) when to leave at your own walking speed, with 2 minutes spare; (travel S6b, INV-27) the one leave clock,
        // the dock's and Time to go's (`DockRead.leave`)
        let leaveAt: Date = DockRead.leave(t)
        // (travel S8b, live-4) the door end the dock and the trip line read: the docked trip's `frame.fed` end
        let doorEnd: Date = trip.doorEnd(of: t)
        return VStack(alignment: .leading, spacing: DS.s12) {
            Text(heading)
                .font(DS.subStrong).foregroundStyle(DS.secondary).accessibilityAddTraits(.isHeader)
            // the one big number: when to set off (from the saved answer: just the time)
            TimelineView(.periodic(from: .now, by: 15)) { tl in
                let c: RideAhead.Countdown = go.asOf != nil && !aboard
                    ? .init(value: Fmt.hhmm(leaveAt), unit: "leave by", spoken: "Leave by \(Fmt.hhmm(leaveAt))")
                    : RideAhead.leave(start: leaveAt, aboard: aboard, now: tl.date)
                let soon = !aboard && leaveAt <= tl.date.addingTimeInterval(60)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    if c.unit == "leave by" { Text(c.unit).font(DS.body).foregroundStyle(DS.secondary) }
                    else if !aboard && !soon { Text("Leave in").font(DS.body).foregroundStyle(DS.secondary) }
                    Text(c.value).font(DS.hero(min(big, 68))).monospacedDigit()
                        .foregroundStyle(soon ? DS.warning : DS.text)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .contentTransition(.numericText())
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(c.spoken)
            }
            Text("\(destWord) at \(Fmt.hhmm(doorEnd))" + (go.asOf.map { " · \(Snapshots.asOf($0)) · checking again…" } ?? " · \(Fmt.rideText(Double(Fmt.mins(doorEnd.timeIntervalSinceNow))))\(changes)"))
                .font(DS.callout).monospacedDigit().foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
            // on board (planned from the bus or train you're on): what you're on, as before. Otherwise the Go to card
            // above says where to go, which one, how it runs and the walk (0.20.4).
            if f.fromId == "onboard" {
                Rectangle().fill(DS.divider).frame(height: 1)
                // what to take
                HStack(alignment: .center, spacing: DS.s12) {
                    DSLinePill(line: f.isTrain ? Transit.trainLabel(f.line) : f.line, train: f.isTrain)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(aboard ? "You’re on the" : "Take the") \(GoStore.what(f))").font(DS.bodyStrong).foregroundStyle(DS.text).lineLimit(2)
                        Text("to \(toName)").font(DS.sub).foregroundStyle(DS.text).lineLimit(1).minimumScaleFactor(0.8)
                        Text(fromLine).font(DS.footnote).foregroundStyle(DS.secondary).lineLimit(2)
                    }
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 2) {
                        if aboard {
                            Text("off at").font(DS.footnote).foregroundStyle(DS.secondary)
                            Text(Fmt.hhmm(f.arrival)).font(DS.bigNumber).monospacedDigit().foregroundStyle(DS.text)
                        } else {
                            Text(Fmt.hhmm(f.cancelled ? f.scheduledDeparture : f.departure)).font(DS.bigNumber).monospacedDigit().foregroundStyle(DS.text)
                                .strikethrough(f.cancelled)
                            if go.asOf == nil {             // (no countdown from the saved answer)
                                TimelineView(.periodic(from: .now, by: 15)) { tl in
                                    let m = Int((f.departure.timeIntervalSince(tl.date) / 60).rounded(.down))
                                    Text(m <= 0 ? "now" : "in \(m) min").font(DS.footnoteStrong).monospacedDigit().foregroundStyle(m <= 2 ? DS.warning : DS.secondary)
                                }
                            }
                        }
                    }
                }
                .accessibilityElement(children: .combine)
                // how it's running, and its whole route
                HStack(spacing: DS.s8) {
                    if aboard {
                        ProgressView().controlSize(.small).tint(DS.accentText)
                        Text("Making sure it’s this one: then your trip starts by itself.").font(DS.footnote).foregroundStyle(DS.text)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Circle().fill(st.warn ? DS.warning : st.ok ? DS.accent : DS.secondary).frame(width: 8, height: 8).accessibilityHidden(true)
                        Text(st.text).font(DS.footnoteStrong).monospacedDigit().foregroundStyle(st.warn ? DS.warning : st.ok ? DS.accentText : DS.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    DSQuietButton(title: "Its route", icon: "point.topleft.down.to.point.bottomright.curvepath") {
                        openRoute(LiveTrackTarget(tripId: f.tripId, line: f.line, headsign: f.headsign.isEmpty ? Fmt.place(f.toStop) : f.headsign,
                                                    stopName: f.fromStop, time: f.departure, rail: f.isTrain))
                    }
                    .accessibilityLabel("Its whole route, live")
                }
            }
            // (0.52.1) NS: a train of it ends early ("Ends at Tilburg … — you need another train to Breda"), is shorter, …
            // (the first ride's are on its Go to card, except on board)
            TrainNoticeLines(rides: f.fromId == "onboard" ? t.rides : Array(t.rides.dropFirst()))
            // (travel S6a) hurry and may be late are the dock machine's (`frame.dock`: Reach's canRun, its may-be-late
            // state and at-stop bit), as the dock and the chosen page say them (dock-14, INV-26)
            if let d = machine(t), d.verdict == "canRun", let m = d.metres, let dep = d.departure {
                DSNote(icon: "figure.run", text: DockLook.hurryNote(metres: m, leavesIn: Double(dep.at) - Date().timeIntervalSince1970)
                       + (go.others.first.map { " If not: \(GoStore.what($0.first)) at \(Fmt.hhmm($0.first.departure)), \(destWord) \(Fmt.hhmm($0.end))." } ?? ""))
            }
            if let d = machine(t), d.state == "mayBeLate" {
                let alt = go.others.first
                DSNote(icon: "clock.badge.exclamationmark",
                       text: DockLook.lateNote(due: Fmt.hhmm(f.departure), what: GoStore.what(f), atStop: d.atStop ?? false,
                                               alt: alt.map { "\(GoStore.what($0.first)) at \(Fmt.hhmm($0.first.departure)) (\(destWord) \(Fmt.hhmm($0.end)))" }))
            }
            changeNote(t)
            // (0.37) rain on the walk, and the OV-fiets left where your last train gets in
            RainAdviceLine(trip: t, others: go.others, origin: go.here?.coordinate)
            if let st = OVFietsStore.station(for: t) { OVFietsLine(code: st.code, station: st.name) }
            // (0.34) how this change went for you on other days
            if let h = Risk.history(t) { DSNote(icon: "clock.arrow.circlepath", tint: DS.accentText, text: h) }
            Rectangle().fill(DS.divider).frame(height: 1)
            DSHeader(title: "Your trip")
            // (travel S6b review, INV-27) "You · leave by" is the hero's leave minute (the one leave clock)
            TripLine(trip: t, others: go.others, dest: destWord, end: trip.doorEnd(of: t), rails: rails(t), leave: DockRead.leave(t)) { r in
                openRoute(LiveTrackTarget(tripId: r.tripId, line: r.line, headsign: r.headsign.isEmpty ? Fmt.place(r.toStop) : r.headsign,
                                            stopName: r.fromStop, time: r.departure, rail: r.isTrain))
            }
            // (0.27) this trip to a friend or a group, as a card they can take
            SendTripButton(make: { TripCards.card(t, to: go.dest, by: go.deadline) })
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    /// A change you could well miss (with what it's been like, and a safer way if there is one), or why it picked one
    /// that leaves a bit earlier: a change you'll make. (As the old screen says it.)
    @ViewBuilder private func changeNote(_ t: DoorTrip) -> some View {
        if let w = Risk.weakest(t) {
            let a = t.rides[w.index - 1], n = t.rides[w.index]
            let story = DelayBook.shared.story(line: a.line, stop: a.toStop, at: a.scheduledArrival, slack: w.slack)
            let safer = go.others.filter { Risk.penalty($0) < Risk.penalty(t) - 2 }.min { $0.end < $1.end }
            // a slow bus (its speed rank B or C) wants more room: say so first
            let slow = Risk.feederGrade(a).flatMap { g in ChangeRoom.extra(afterGrade: g) > 0 ? g : nil }
            let floorWhy: String? = Risk.floorWhy(from: a, onto: n)          // (0.43.4) a bus to a train: 5 min
            let usualWhy = slow.map { "this \(a.line) is \($0)-rank, slow on this stretch, so a change after it wants \(Int(ChangeRoom.needed(afterGrade: $0))) min" }
                ?? story.map { "the \(a.line) here was \($0)" } ?? (a.isTrain ? "trains are sometimes a few minutes late" : "buses are often a few minutes late")
            let why: String = floorWhy ?? usualWhy
            let then = safer.map { o in
                let same = Int(o.end.timeIntervalSince1970 / 60) == Int(t.end.timeIntervalSince1970 / 60)
                return " Safer: \(GoStore.what(o.first)) at \(Fmt.hhmm(o.first.departure))" + (same ? ", there at the same time." : ", there \(Fmt.hhmm(o.end)).")
            } ?? ""
            DSNote(icon: "exclamationmark.triangle.fill",
                   text: "Tight change at \(Fmt.place(n.fromStop)): \(max(0, Int(w.slack.rounded()))) min from the \(GoStore.what(a)) to the \(GoStore.what(n)), and \(why).\(then)")
        } else if let quick = go.others.filter({ $0.end < t.end && Risk.penalty($0) > Risk.penalty(t) + 2 }).min(by: { $0.end < $1.end }),
                  let w = Risk.weakest(quick) {
            let at = Fmt.place(quick.rides[w.index].fromStop)
            let mine = t.rides.indices.dropFirst().first { Fmt.place(t.rides[$0].fromStop) == at }
            let room = mine.map { i in max(0, Int((t.rides[i].departure.timeIntervalSince(t.rides[i - 1].arrival) / 60 - Double(t.rides[i].walkBefore)).rounded())) }
            DSNote(icon: "checkmark.shield.fill", tint: DS.accentText,
                   text: "A safe change: \(room.map { "\($0) min" } ?? "time") at \(at), not \(max(0, Int(w.slack.rounded()))) min with the \(GoStore.what(quick.first)) at \(Fmt.hhmm(quick.first.departure)) (there \(Fmt.hhmm(quick.end)) if it all goes right).")
        }
    }

    /// NS's word on the trip's trains (their platform now), by ride.
    private func rails(_ t: DoorTrip) -> [String: RailInfo] {
        var out: [String: RailInfo] = [:]
        for r in t.rides where r.isTrain { if let i = ns.rail(r) { out[r.id] = i } }
        return out
    }

    /// The Go to card (0.20.4): where to go for the first ride, which one it is, the walk there, Walk there (the turns)
    /// and On the map; at the stop, the wait.
    private func goToCard(_ t: DoorTrip) -> some View {
        let f = t.first
        let saved = go.asOf != nil
        let stop: CLLocationCoordinate2D? = f.fromLat.flatMap { a in f.fromLon.map { CLLocationCoordinate2D(latitude: a, longitude: $0) } }
        // (from the saved answer: just the way there, without "Leave by … (in 5 min)")
        let target: WalkTarget? = stop.map { s in
            WalkTarget(name: Fmt.place(f.fromStop), lat: s.latitude, lon: s.longitude, rail: f.isTrain,
                       catchText: saved ? nil : "the \(GoStore.what(f)) at \(Fmt.hhmm(f.departure))", leaves: saved ? nil : f.departure,
                       spot: WalkTarget.spotOf(f, f.isTrain ? ns.rail(f) : nil))
        }
        var walk: (() -> Void)? = nil
        if let tg = target { walk = { walkTo = tg } }
        // (0.40) your own walk, with 2 minutes spare: "6 min walk · leave in 4 min (2 min spare)"
        // (travel S6b, INV-27) the time to leave is the one leave clock's (`DockRead.leave`)
        let ws: WalkPlan.Shown = DockRead.walkShown(t)
        let leaveBy: Date? = f.walkBefore > 0 ? DockRead.leave(t) : nil
        // (0.54.14, H3) "Find another way" on a cancelled or cut-short train, while it can still plan again
        let g: GoStore = go
        let another: ((HereLine.Leg) -> Void)? = g.canFindAnother ? { (l: HereLine.Leg) in withAnimation(DS.quick) { g.anotherWay(avoid: l.num) } } : nil
        let tightAt: Int? = Risk.weakest(t)?.index
        let arriveWord: String = goingHome ? "home" : destWord
        // (travel S6a, INV-26) "You're here" is the dock machine's at-stop bit, as the dock and the chosen page say it
        return GoToCard(ride: f, info: f.isTrain ? ns.rail(f) : nil, stop: stop, here: go.here, atStop: atStop(t), walkMetres: walkMetres,
                        findWalk: inPlace != nil,
                        leaveBy: leaveBy, saved: saved,
                        hereNote: "You can see it coming on the map. It notices by itself when you get on.",
                        later: saved || gpsLater?.trip != f.tripId ? nil : gpsLater?.at,
                        walkShown: ws,
                        walk: walk,
                        // (0.52.4) in the dock the home map is right there: no On the map
                        onMap: inPlace == nil ? { mapFocus += 1 } : nil,
                        route: {
                            openRoute(LiveTrackTarget(tripId: f.tripId, line: f.line, headsign: f.headsign.isEmpty ? Fmt.place(f.toStop) : f.headsign,
                                                        stopName: f.fromStop, time: f.departure, rail: f.isTrain))
                        },
                        // (0.54.14, H3) at the stop: the whole trip as one line
                        trip: t, arriveAt: arriveWord, tight: tightAt, nextWay: Self.nextWay(t, go: go, ns: ns), another: another)
    }

    /// (0.54.14, H3) A cancelled ride's next way, when the app already has one (`go.others`, picked by `SafePick`):
    /// "Next: Bus 306 at 07:18, there 08:47".
    /// (0.54.17) The chosen trip page's trip line asks it too.
    @MainActor static func nextWay(_ t: DoorTrip, go: GoStore, ns: NSStore) -> String? {
        guard let c = t.rides.first(where: { $0.cancelled || ($0.isTrain && ns.rail($0)?.cancelled == true) }) else { return nil }
        let now = Date()
        let pool: [DoorTrip] = go.others.filter { $0.first.departure > now }
        let ways: [HereLine.Way] = pool.map { o in
            HereLine.Way(id: o.id, arrive: o.end.timeIntervalSince1970, tight: Risk.weakest(o) != nil, rides: o.rides.map(\.tripId))
        }
        guard let id = HereLine.next(ways, avoid: c.tripId), let o = pool.first(where: { $0.id == id }) else { return nil }
        let f: Ride = o.first
        let n: String = DockLine.name(line: f.isTrain ? Transit.trainLabel(f.line) : f.line, isTrain: f.isTrain)
        return HereLine.nextWords(name: n, leaves: Fmt.hhmm(f.departure), arrive: Fmt.hhmm(o.end))
    }

    /// (0.54.14, H3) At the stop the first ride leaves from. (travel S6a) The dock machine's at-stop bit (enter 120 m,
    /// leave 200 m), the one the dock and the chosen page show (INV-26); before its first look: not at the stop.
    private func atStop(_ t: DoorTrip) -> Bool {
        machine(t)?.atStop ?? false
    }

    /// (travel S6a) The dock machine's frame for `t` while it watches (`DockRead`), else nil.
    private func machine(_ t: DoorTrip) -> TC.DockFrame? {
        DockRead.frame(t)
    }

    // MARK: from the stop (0.40)

    /// "From Bolkenplein": the next departures from where you get on, the lines that get you there first; tap one to
    /// take it (the rest is planned from it).
    private func fromStopCard(_ t: DoorTrip) -> some View {
        let f = t.first
        let here: String = Fmt.place(f.fromStop)
        let pool: [DoorTrip] = [t] + go.others
        let lines: Set<String> = Set(pool.filter { Fmt.place($0.first.fromStop) == here }.map(\.first.line))
        let stopId: String = f.fromId
        return FromStopCard(ride: f, usefulLines: lines, saved: go.asOf != nil) { row in
            Task { await go.chooseDeparture(tripId: row.dep.tripId, departure: row.dep.time, stopId: stopId) }
        }
        .id(f.fromId)
    }

    // MARK: it watches for you

    private func watchingCard(_ t: DoorTrip) -> some View {
        // (the saved answer isn't watched: nothing is told about it until the live one is in)
        let checking = go.watching && go.asOf != nil
        return VStack(alignment: .leading, spacing: DS.s8) {
            HStack(spacing: 10) {
                Image(systemName: checking ? "arrow.triangle.2.circlepath" : go.watching ? "bell.and.waves.left.and.right.fill" : "bell.slash.fill")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(go.watching && !checking ? DS.accentText : DS.secondary)
                    .symbolEffect(.pulse, isActive: go.watching && bellPulse)
                    .accessibilityHidden(true)
                    .task(id: "\(go.watching)|\(reduceMotion)") {
                        bellPulse = go.watching && CalmMotion.moves(reduceMotion: reduceMotion)
                        guard bellPulse else { return }
                        try? await Task.sleep(nanoseconds: CalmMotion.nanos(CalmMotion.loopFor))
                        guard !Task.isCancelled else { return }
                        bellPulse = false
                    }
                Text(checking ? "Checking for live times…" : go.watching ? "Watching the \(GoStore.what(t.first)) for you" : "Not watching any more")
                    .font(DS.headline).foregroundStyle(DS.text).fixedSize(horizontal: false, vertical: true)
            }
            if let v = go.seen {
                Label("Looks like you’re on the \(v.title)… checking.", systemImage: v.isTrain ? "tram.fill" : "bus.fill")
                    .font(DS.subStrong).foregroundStyle(DS.accentText)
            }
            if go.watching && !checking {
                Text(onChosen
                     ? "You get a notification if it runs late or leaves early. It stays with the one you chose: something faster is only noted here. Once you’re on board, your trip starts by itself."
                     : "You get a notification if it runs late or leaves early, or if something faster comes up: then it watches that one instead. Once you’re on board, your trip starts by itself.")
                    .font(DS.sub).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(go.notes) { n in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(Fmt.hhmm(n.at)).font(DS.footnoteStrong).monospacedDigit().foregroundStyle(DS.accentText)
                    Text(n.text).font(DS.sub).foregroundStyle(DS.text).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            if let a = go.asOf {
                Text("\(Snapshots.asOf(a)) · checking again…").font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary)
            } else if let u = go.updated {
                Text(OpenTrip.checkedWords(time: Fmt.hhmm(u))).font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    // MARK: the other ways

    /// The other ways beside the fastest: when you'd leave, what you take, how long door to door, when you're there,
    /// and how much later than the fastest. (0.48.0) DS trip rows: a tap on one takes it (it's your trip now, back in the
    /// dock); the one you have is ticked.
    private func compareCard(_ best: DoorTrip) -> some View {
        VStack(alignment: .leading, spacing: DS.s8) {
            HStack(alignment: .center, spacing: DS.s8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Other ways").font(DS.headline).foregroundStyle(DS.text).accessibilityAddTraits(.isHeader)
                    Text(go.asOf.map { Snapshots.asOf($0) } ?? "Tap one to take it instead").font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary)
                }
                Spacer(minLength: 4)
                DSQuietButton(title: "How steady", icon: "gauge.with.dots.needle.33percent") { push("steady") }
                    .accessibilityLabel("How steady the lines are now")
            }
            .padding(.horizontal, 4)
            DS.RowGroup {
                compareRow(best, best)
                ForEach(go.others) { o in
                    DS.Divider()
                    compareRow(o, best)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, DS.s8)
    }

    private func compareRow(_ o: DoorTrip, _ best: DoorTrip) -> some View {
        let mine: Bool = o.id == best.id
        // (on the one you chose: the others against it, sooner ones too)
        let later: String = onChosen ? ChosenRide.against(chosenEnd: best.end, o.end, isChosen: mine) : RideAhead.later(than: best.end, o.end, fastest: mine)
        let changes: Int = o.rides.count - 1
        let tight = Risk.weakest(o)
        let tightWords: String? = tight.map { "tight: \(max(0, Int($0.slack.rounded()))) min" }
        let from: String = "from \(Fmt.place(o.first.fromStop))" + (changes > 0 ? " · \(changes) change\(changes > 1 ? "s" : "")" : "")
        let parts: [String] = [later, from, tightWords, Risk.history(o)].compactMap { $0 }
        let worse: Bool = !mine && later != "same time" && !later.hasSuffix("sooner")
        // (travel S6b review, INV-27) the trip you watch (and the docked one) leaves at the one leave clock's minute, the
        // hero's and the dock's (`DockRead.leave`); the other ways at their own start, to compare
        let leave: Date = mine || DockRead.docked(o) ? DockRead.leave(o) : o.start
        return DS.TripRow(leave: Fmt.hhmm(leave), arrive: Fmt.hhmm(o.end), legs: Self.legs(o),
                          duration: Fmt.rideText(o.end.timeIntervalSince(o.start) / 60), note: parts.joined(separator: " · "),
                          warn: tight != nil || worse, selected: mine) {
            take(o, mine: mine)
        }
    }

    /// A way from Other ways: it's your trip now (watched as the one you chose), and the trip goes back to the dock.
    private func take(_ o: DoorTrip, mine: Bool) {
        let tripId: String = o.first.tripId
        let dep: Date = o.first.departure
        let stop: String = o.first.fromId
        Task { @MainActor in
            if mine { go.keep() }       // (0.49.0) taken as it is: no longer only looked at
            let ok: Bool = mine ? true : await go.chooseDeparture(tripId: tripId, departure: dep, stopId: stop)
            if ok { withAnimation(.easeInOut(duration: 0.35)) { GoStore.back(go) } }
        }
    }

    /// The trip's rides as DS legs (walks left out: the times say the walk).
    static func legs(_ t: DoorTrip) -> [DSWords.Leg] {
        t.rides.map { r in
            let label: String = r.isTrain ? Transit.trainLabel(r.line) : r.line
            return DSWords.Leg.ride(label, DS.chipMode(train: r.isTrain, mode: "", line: label))
        }
    }

    // MARK: bottom

    @ViewBuilder private var bottom: some View {
        Group {
            if go.arrived {
                DSPrimaryButton(title: "Back to the map", icon: "map") { withAnimation(.easeInOut(duration: 0.35)) { go.close() } }
            } else if go.best == nil {
                // (0.48.0) still finding it: no button that lets the trip go (swipe down: it waits in the dock; × there)
                EmptyView()
            } else if let st = go.standing {
                // (0.43.5) standing at its stop with it (`StandingWith`)
                let f: Ride = st.first
                VStack(spacing: 6) {
                    Text(StandingWith.question(line: f.isTrain ? Transit.trainLabel(f.line) : f.line, leaves: Fmt.hhmm(f.departure)))
                        .font(DS.subStrong).monospacedDigit().foregroundStyle(DS.text).multilineTextAlignment(.center)
                    HStack(spacing: DS.s8) {
                        // (0.52.4, the colour rule) the one primary action filled, its own size: not a slab
                        DS.DockPill(title: "Yes, start", hint: "Starts the ride on it now") { go.standingYes() }
                        DSQuietButton(title: "No", icon: "xmark", full: false) { go.standingNo() }.fixedSize()
                    }
                }
            } else if let t = go.best, RoutePlan.from(t) != nil {
                VStack(spacing: 6) {
                    if atStop(t) {
                        // (0.54.14, H3) at the stop: the one green button, full width, radius 14 (not a pill)
                        Button { go.startByHand(t) } label: { // TC: hand S2b
                            Text("I’m on it · start now").font(.system(size: 17, weight: .bold)).foregroundStyle(DS.onAccent)
                                .lineLimit(1).minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity, minHeight: 54)
                                .background(DS.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(DSPressStyle())
                        .accessibilityHint("Only if it hasn’t noticed by itself that you’re on board. Starts the ride and its alarm.")
                    } else {
                        // (0.52.4, the colour rule) filled accent for the one primary action, its own size: not a full-width slab
                        DS.DockPill(title: "I’m on it · start now", hint: "Only if it hasn’t noticed by itself that you’re on board.") { go.startByHand(t) } // TC: hand S2b
                    }
                    // (0.43.5) keep looking with the phone locked, with its Live Activity
                    if go.lookingOff != nil {
                        HStack(spacing: 8) {
                            Label(BackgroundLook.lookingTitle, systemImage: "lock.iphone").font(DS.footnoteStrong).foregroundStyle(DS.text)
                            Spacer(minLength: 4)
                            Button("Stop") { go.stopLookingOff() }.font(DS.subStrong).foregroundStyle(DS.accentText).frame(minWidth: DS.hit, minHeight: DS.hit)
                        }
                    } else if BackgroundLook.offers(watching: go.watching, riding: trip.phase != .idle, looking: false) {
                        Button { go.keepLookingOff() } label: {
                            Label(BackgroundLook.buttonTitle, systemImage: "lock.iphone").font(DS.subStrong)
                                .foregroundStyle(atStop(t) ? DS.secondary : DS.accentText)      // (H3: green only on the CTA)
                                .frame(maxWidth: .infinity, minHeight: DS.hit).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        // (power P2, 1.1) only looked at: leaving the app ends it (`LookEnd`), unless you keep looking
                        if LookEnd.justLooking(browsing: go.browsing, docked: go.docked, hasDockedTrip: go.hasDockedTrip) {
                            Text(LookEnd.hint).font(DS.footnote).foregroundStyle(DS.secondary)
                                .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, DS.edge).padding(.bottom, 6)
    }
}

/// (0.54.3 `FarStart`) "I'm on it" far from the stop with no bus or train it knows you're on: "Start anyway" or "Not now".
/// On the root (no sheet up) and on the open trip's sheet, so it shows over whichever is in front.
struct FarStartAlert: ViewModifier {
    @ObservedObject var go: GoStore
    let enabled: Bool

    func body(content: Content) -> some View {
        let t: DoorTrip? = enabled ? go.farAsk : nil
        let m: Double = t.flatMap { go.farMetres($0) } ?? FarStart.far
        let title: String = FarStart.title(m)
        return content.alert(title, isPresented: Binding(get: { t != nil }, set: { if !$0 { go.farAsk = nil } }), presenting: t) { x in
            Button(FarStart.yes) {
                go.farAsk = nil
                go.startByHand(x, sure: true) // TC: hand S2b
            }
            Button(FarStart.no, role: .cancel) { go.farAsk = nil }
        } message: { x in
            Text(FarStart.body(what: x.first.isTrain ? "the train" : "the \(x.first.line)", stop: Fmt.place(x.first.fromStop)))
        }
    }
}
