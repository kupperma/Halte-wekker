import CoreLocation
import MapKit
import SwiftUI

/// What leaves from the stops around you, for the home's cards. Away from your usual start the live store already has
/// it (the boards near you); at home your Veghel board; anywhere else (at school, say) it asks itself: the stops near
/// you once per 150 m or 10 minutes, their next departures at most every minute, on the background lane, only while
/// the home is on screen.
@MainActor
final class NearDeparturesModel: ObservableObject {
    static let shared = NearDeparturesModel()
    @Published private(set) var stops: [Transit.NearStop] = []
    @Published private(set) var board: [BoardDeparture] = []
    @Published private(set) var loaded = false
    private var stopsAt: (CLLocation, Date)?
    private var boardAt: Date?
    private var busy = false

    func refresh(at loc: CLLocation?) async {
        guard let loc, !busy else { return }
        busy = true
        defer { busy = false }
        if stopsAt.map({ loc.distance(from: $0.0) > 150 || Date().timeIntervalSince($0.1) > 600 }) ?? true {
            if let s = await Transit.nearStopsAnswer(loc.coordinate) {
                stops = LiveStore.onePerName(s)
                stopsAt = (loc, Date())
                boardAt = nil
            }
        }
        guard !stops.isEmpty else { loaded = true; return }
        guard boardAt.map({ Date().timeIntervalSince($0) >= 60 }) ?? true else { return }
        let b = await Transit.board(stopIds: stops.map(\.id), from: Date().addingTimeInterval(-60), n: 8)
        if !b.isEmpty || board.isEmpty { board = b }
        boardAt = Date()
        loaded = true
    }
}

extension DepartureGroups.Departure {
    /// A board's departure for the cards (a station's: its trains with their train labels).
    init(board d: BoardDeparture, rail: Bool) {
        let train = rail || d.train
        self.init(tripId: d.tripId, stopId: d.stopId, line: train ? Transit.trainLabel(d.line) : d.line, headsign: d.headsign,
                  time: d.time, scheduled: d.scheduled, live: d.live, cancelled: d.cancelled, platform: d.platform,
                  train: train, stopName: d.stopName, tripShort: d.tripShort)
    }
}

/// A departure you tapped, and its stop.
struct DepartureTap: Identifiable {
    let dep: DepartureGroups.Departure
    let stop: DepartureGroups.Stop
    var id: String { dep.id }
}

/// The swipeable cards: one stop each, its next three departures; the next-trip nudge first when a planned trip is due.
struct DepartureCardsView: View {
    let cards: [DepartureGroups.Card]
    let loading: Bool
    let asOf: Date?
    let note: String?                         // nothing to show, and why
    let nudge: AnyView?
    /// Off the corridor, your next trips between Home and School, after the stops (0.24: `HomeTripsCard`).
    var trips: AnyView? = nil
    @Binding var focused: String?
    let tap: (DepartureTap) -> Void
    let openDay: () -> Void
    /// (0.52.3) The card's height (`AroundSheet`), and its grabber: a tap collapses it or brings it back, a drag moves
    /// it between the heights (`grabDrag` while the finger is down, `grabEnd` with where it would end).
    var detent: AroundSheet.Detent = .medium
    var grabTap: () -> Void = {}
    var grabDrag: (CGFloat) -> Void = { _ in }
    var grabEnd: (CGFloat, CGFloat) -> Void = { _, _ in }
    /// A card's stop header tapped: that stop's departures.
    var openStop: (DepartureGroups.Stop) -> Void = { _ in }
    /// (0.53.0) Collapsed (the map panned): the nearest stop's next departure in one line, "Taalstraat · 8 Den Bosch ·
    /// 3 min"; `pillLive`: it leaves within 10 minutes (its time in the accent text colour).
    var pill: (stop: String, ride: String, when: String)? = nil
    var pillLive = false
    @EnvironmentObject var lines: LineWatchStore

    /// (0.52.3) Each card as wide as the screen less the same edge on both sides (it was 60 less: 16 left, 44 right).
    private static func cardWidth(_ w: CGFloat) -> CGFloat { w - 2 * DS.edge }

    var body: some View {
        VStack(spacing: 0) {
            grabber
            if detent == .collapsed, let pill { pillRow(pill).transition(.opacity) }
            if detent != .collapsed {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .bottom, spacing: 12) {
                        if let nudge {
                            nudge.containerRelativeFrame(.horizontal) { w, _ in Self.cardWidth(w) }.id("nudge")
                        }
                        if cards.isEmpty {
                            placeholder.containerRelativeFrame(.horizontal) { w, _ in Self.cardWidth(w) }.id("empty")
                        }
                        ForEach(cards) { c in
                            card(c).containerRelativeFrame(.horizontal) { w, _ in Self.cardWidth(w) }.id(c.id)
                        }
                        if let trips {
                            trips.containerRelativeFrame(.horizontal) { w, _ in Self.cardWidth(w) }.id("trips")
                        }
                    }
                    .scrollTargetLayout()
                }
                .contentMargins(.horizontal, DS.edge, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
                .scrollPosition(id: $focused)
                // only as tall as the cards: a sideways ScrollView otherwise takes all the free height above it, and a
                // drag in the middle of the map scrolled the cards instead of moving the map
                .fixedSize(horizontal: false, vertical: true)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                dots
                if detent == .large { dayButton.transition(.opacity) }
            }
        }
    }

    /// (0.53.0) The one-line pill while the map is panned: tap it (or the grabber) for the stop's card again.
    private func pillRow(_ p: (stop: String, ride: String, when: String)) -> some View {
        Button(action: grabTap) {
            HStack(spacing: 6) {
                Text(p.stop).font(DS.subStrong).foregroundStyle(DS.text).lineLimit(1)
                Text("· \(p.ride) ·").font(DS.sub).foregroundStyle(DS.secondary).lineLimit(1)
                Text(p.when).font(DS.subStrong).monospacedDigit().foregroundStyle(pillLive ? DS.accentText : DS.text).lineLimit(1)
            }
            .padding(.horizontal, 16).frame(minHeight: DS.hit)
            .background(DS.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(DS.divider, lineWidth: 1))
            .dsFloat()
            .contentShape(Capsule())
        }
        .buttonStyle(DSPressStyle())
        .padding(.horizontal, DS.edge)
        .accessibilityLabel("\(p.stop), \(p.ride), \(p.when)")
        .accessibilityHint("Shows the departures around you")
    }

    /// (0.52.3) The grabber: its own 44 pt target (not the card's). Tap: the card out of the way, or back; drag: its
    /// height. It no longer opens Your day (that's the large card's button, and the You tab).
    private var grabber: some View {
        Capsule().fill(DS.secondary.opacity(0.6)).frame(width: 36, height: 5)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(DS.surface, in: Capsule())          // (0.53.0) solid, never see-through
            .overlay(Capsule().strokeBorder(DS.divider, lineWidth: 1).padding(.vertical, 0))
            .frame(width: 120, height: DS.hit)
            .contentShape(Rectangle())
            .onTapGesture { grabTap() }
            .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .global)
                .onChanged { v in grabDrag(v.translation.height) }
                .onEnded { v in grabEnd(v.translation.height, v.predictedEndTranslation.height) })
            .accessibilityElement()
            .accessibilityLabel(detent == .collapsed ? "Show the departures around you" : "Move the departures out of the way")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { grabTap() }
            .accessibilityAdjustableAction { dir in
                switch dir {
                case .increment: grabEnd(CGFloat(-AroundSheet.threshold - 1), CGFloat(-AroundSheet.threshold - 1))
                case .decrement: grabEnd(CGFloat(AroundSheet.threshold + 1), CGFloat(AroundSheet.threshold + 1))
                @unknown default: break
                }
            }
    }

    /// (0.52.3) At the large height: Your day (it was the grabber's tap).
    private var dayButton: some View {
        Button(action: openDay) {
            HStack(spacing: 8) {
                Image(systemName: "calendar").font(.subheadline.weight(.semibold)).foregroundStyle(DS.accentText)
                Text("Your day").font(DS.subStrong).foregroundStyle(DS.text)
            }
            .padding(.horizontal, 16).frame(minHeight: DS.hit)
            .background(DS.surface, in: Capsule())
            .dsFloat()
            .contentShape(Capsule())
        }
        .buttonStyle(DSPressStyle())
        .padding(.top, 8)
        .accessibilityHint("Shows your day: alarm, trip and classes")
    }

    private var ids: [String] { (nudge == nil ? [] : ["nudge"]) + (cards.isEmpty ? ["empty"] : cards.map(\.id)) + (trips == nil ? [] : ["trips"]) }

    @ViewBuilder private var dots: some View {
        if ids.count > 1 {
            HStack(spacing: 6) {
                ForEach(ids, id: \.self) { id in
                    let on = id == (focused ?? ids.first)
                    Capsule().fill(on ? DS.text : DS.text.opacity(0.3)).frame(width: on ? 18 : 6, height: 6)
                }
            }
            .animation(DS.quick, value: focused)
            .padding(.top, 8)
            .accessibilityHidden(true)
        }
    }

    private var placeholder: some View {
        VStack(alignment: .leading, spacing: 10) {
            if loading {
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 10).fill(DS.surface3).frame(width: 34, height: 34)
                    RoundedRectangle(cornerRadius: 4).fill(DS.surface3).frame(width: 140, height: 16)
                }
                DSSkeletonRow(); DSSkeletonRow(); DSSkeletonRow()
            } else {
                Text("Around you").font(DS.headline).foregroundStyle(DS.text)
                Text(note ?? "Nothing leaving near you right now.").font(DS.sub).foregroundStyle(DS.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(loading ? "Loading the departures near you" : (note ?? "Nothing leaving near you right now."))
    }

    private func card(_ c: DepartureGroups.Card) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // (0.52.3) the stop's header: its departures (the card's own content, not the grabber, opens things)
            Button { openStop(c.stop) } label: { header(c) }
                .buttonStyle(.plain)
                .disabled(c.stop.lat == nil || c.stop.lon == nil)
                .accessibilityHint("Shows this stop's departures")
            if c.departures.isEmpty && loading {
                DSSkeletonRow(); DSSkeletonRow(); DSSkeletonRow()
            } else if c.departures.isEmpty {
                Text("Nothing leaving here soon.").font(DS.sub).foregroundStyle(DS.secondary).padding(.vertical, 6)
            }
            ForEach(c.departures) { d in row(d, c.stop) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    private func header(_ c: DepartureGroups.Card) -> some View {
        let tappable: Bool = c.stop.lat != nil && c.stop.lon != nil
        return HStack(spacing: 10) {
            Image(systemName: c.stop.rail ? "tram.fill" : "bus.fill").font(.system(size: 17, weight: .semibold)).foregroundStyle(DS.onAccent)
                .frame(width: 34, height: 34)
                .background(c.stop.rail ? DS.train : DS.bus, in: RoundedRectangle(cornerRadius: c.stop.rail ? 10 : 17, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(c.stop.rail ? Fmt.place(c.stop.name) : Fmt.stop(c.stop.name)).font(DS.headline).foregroundStyle(DS.text).lineLimit(1)
                Text(subtitle(c.stop))
                    .font(DS.footnote).foregroundStyle(DS.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if tappable {
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(DS.secondary).accessibilityHidden(true)
            }
        }
        .frame(minHeight: DS.hit)
        .contentShape(Rectangle())
    }

    /// "Station · 4 min walk", "Bus · as of 08:12".
    private func subtitle(_ s: DepartureGroups.Stop) -> String {
        var parts: [String] = [s.rail ? "Station" : "Bus"]
        if let w = DepartureGroups.walkText(metres: s.metres) { parts.append(w) }
        if let a = asOf { parts.append(Snapshots.asOf(a)) }
        return parts.joined(separator: " · ")
    }

    private func row(_ d: DepartureGroups.Departure, _ s: DepartureGroups.Stop) -> some View {
        DepartureRow(d: d, stop: s, tap: tap)
    }
}

/// A departure's row (a card on the home, a stop's sheet): its line, where to, the platform, when, how late; tap for its
/// details, hold to watch its line.
struct DepartureRow: View {
    let d: DepartureGroups.Departure
    let stop: DepartureGroups.Stop
    let tap: (DepartureTap) -> Void
    @EnvironmentObject var lines: LineWatchStore

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { tl in
            Button { tap(DepartureTap(dep: d, stop: stop)) } label: {
              VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    DSLinePill(line: d.line, train: d.train).frame(width: 46, alignment: .leading)
                    Text(Fmt.place(d.headsign)).font(DS.calloutStrong).foregroundStyle(DS.text).lineLimit(2)
                        .strikethrough(d.cancelled)
                    Spacer(minLength: 4)
                    if let p = ChangeGuide.stand(track: d.platform, german: LineLabel.deFeed(d.tripId)), d.train { Text("Pl. \(p)").font(DS.footnote).foregroundStyle(DS.secondary).monospacedDigit() }
                    if lines.isWatched(stopId: d.stopId, stopName: d.stopName, line: d.line, headsign: d.headsign) {
                        Image(systemName: "bell.fill").font(.caption2).foregroundStyle(DS.accentText).accessibilityLabel("Watched")
                    }
                    if d.cancelled {
                        Text("Cancelled").font(DS.footnoteStrong).foregroundStyle(DS.warning)
                    } else if d.unsure {
                        // (0.40) no live data close to leaving, on a line that has it
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(DepartureGroups.countdown(d, now: tl.date, clock: Fmt.hhmm)).font(DS.calloutStrong).monospacedDigit()
                                .foregroundStyle(DS.secondary)
                            Text(GhostDepartures.unsureShort).font(DS.caption).foregroundStyle(DS.warning)
                        }
                        .frame(minWidth: 58, alignment: .trailing)
                    } else {
                        HStack(spacing: 3) {
                            Text(DepartureGroups.countdown(d, now: tl.date, clock: Fmt.hhmm)).font(DS.calloutStrong).monospacedDigit()
                                // (0.53.0) green only for what leaves within 10 minutes (`HomeSearchCore.minutesTone`)
                                .foregroundStyle(Self.tone(d, now: tl.date) == .live && DepartureGroups.lateText(d) == nil ? DS.accentText : DS.text)
                            if let late = DepartureGroups.lateText(d) {
                                Text(late).font(DS.footnoteStrong).monospacedDigit().foregroundStyle(DS.warning)
                            }
                        }
                        .frame(minWidth: 58, alignment: .trailing)
                    }
                }
                if d.train && !d.cancelled { TrainBoardNotice(d: d).padding(.leading, 54).padding(.bottom, 4) }      // (0.52.1)
              }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .overlay(alignment: .top) { Rectangle().fill(DS.divider).frame(height: 1) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(spoken(d, now: tl.date))
            .contextMenu {
                let on = lines.isWatched(stopId: d.stopId, stopName: d.stopName, line: d.line, headsign: d.headsign)
                Button {
                    lines.toggle(stopId: d.stopId, stopName: d.stopName, line: d.line, headsign: d.headsign, tripId: d.tripId, delay: d.live ? d.delay : nil)
                } label: { Label(on ? "Stop watching this line" : "Watch this line", systemImage: on ? "bell.slash" : "bell") }
            }
        }
    }

    static func tone(_ d: DepartureGroups.Departure, now: Date) -> HomeSearchCore.Tone {
        HomeSearchCore.minutesTone(Int(d.leaves.timeIntervalSince(now) / 60))
    }

    private func spoken(_ d: DepartureGroups.Departure, now: Date) -> String {
        let what = "\(d.train ? "Train" : "Line") \(d.line) to \(Fmt.place(d.headsign))"
        if d.cancelled { return "\(what), cancelled" }
        if d.unsure { return "\(what), \(DepartureGroups.countdown(d, now: now, clock: Fmt.hhmm)), no live info, may not run" }
        let late = DepartureGroups.lateText(d).map { ", \($0.dropFirst()) minutes late" } ?? ""
        let platform = d.train ? d.platform.map { ", platform \($0)" } ?? "" : ""
        return "\(what), \(DepartureGroups.countdown(d, now: now, clock: Fmt.hhmm))\(late)\(platform)"
    }
}

/// The departure you tapped: when it goes, how it's running, and what you can do with it (see it live, walk there,
/// watch the line).
struct DepartureDetailSheet: View {
    let tap: DepartureTap
    @EnvironmentObject var lines: LineWatchStore
    @EnvironmentObject var trains: WatchStore
    @EnvironmentObject var live: LiveStore
    @EnvironmentObject var ns: NSStore
    @Environment(\.dismiss) private var dismiss
    @State private var liveTrack: LiveTrackTarget?
    @State private var walkTo: WalkTarget?

    private var d: DepartureGroups.Departure { tap.dep }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.s16) {
                    HStack(spacing: 10) {
                        DSLinePill(line: d.line, train: d.train)
                        Text("to \(Fmt.place(d.headsign))").font(DS.title).foregroundStyle(DS.text).lineLimit(2)
                    }
                    Text(fromText)
                        .font(DS.sub).foregroundStyle(DS.secondary)
                    TimelineView(.periodic(from: .now, by: 30)) { tl in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(Fmt.hhmm(d.leaves)).font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit()
                                .foregroundStyle(DS.text).strikethrough(d.cancelled)
                            Text(DepartureGroups.countdown(d, now: tl.date, clock: Fmt.hhmm)).font(DS.bodyStrong).monospacedDigit().foregroundStyle(DS.secondary)
                        }
                    }
                    Label(status, systemImage: d.cancelled || d.delay >= 1 ? "exclamationmark.triangle.fill" : d.live ? "dot.radiowaves.left.and.right" : "clock")
                        .font(DS.calloutStrong).foregroundStyle(d.cancelled || d.delay >= 1 ? DS.warning : d.live ? DS.accentText : DS.secondary)
                    VStack(spacing: 0) {
                        action(icon: "location.viewfinder", title: "Where is it now") {
                            liveTrack = LiveTrackTarget(tripId: d.tripId, line: d.line, headsign: d.headsign, stopName: d.stopName, time: d.leaves, rail: d.train)
                        }
                        if let la = tap.stop.lat, let lo = tap.stop.lon {
                            Divider()
                            action(icon: "figure.walk", title: "Walk to the stop") {
                                walkTo = WalkTarget(name: tap.stop.rail ? Fmt.place(tap.stop.name) : Fmt.stop(tap.stop.name), lat: la, lon: lo, rail: tap.stop.rail,
                                                    catchText: d.cancelled ? nil : "the \(d.line) to \(Fmt.place(d.headsign)) at \(Fmt.hhmm(d.time))",
                                                    leaves: d.cancelled ? nil : d.time)
                            }
                        }
                        Divider()
                        if let pt = trainTrip {
                            // a train from one of your stations: NS tells you about a platform change or a delay
                            let on = trains.isWatched(pt.trip.first, from: pt.from)
                            action(icon: on ? "bell.slash" : "bell", title: on ? "Stop telling me about this train" : "Tell me about platform changes") {
                                _ = trains.toggle(pt.trip, from: pt.from, to: pt.to)
                            }
                        } else {
                            let on = lines.isWatched(stopId: d.stopId, stopName: d.stopName, line: d.line, headsign: d.headsign)
                            action(icon: on ? "bell.slash" : "bell", title: on ? "Stop watching this line" : "Watch this line") {
                                lines.toggle(stopId: d.stopId, stopName: d.stopName, line: d.line, headsign: d.headsign, tripId: d.tripId, delay: d.live ? d.delay : nil)
                            }
                        }
                    }
                    .background(DS.surface2, in: RoundedRectangle(cornerRadius: DS.fieldRadius, style: .continuous))
                    Text("Watching a line tells you when the next one runs late, leaves early or is cancelled, until you’re on it.")
                        .font(DS.footnote).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
                    details
                }
                .padding(DS.s20)
            }
            .background(DS.surface)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(DS.accentText)
        .sheet(item: $liveTrack) { LiveBusSheet(target: $0).presentationDetents([.large]) }
        .fullScreenCover(item: $walkTo) { WalkGuideView(target: $0) { _ in walkTo = nil } }      // (0.42.4) Walk there: the arrows at once
    }

    /// The rest of the old train and bus pages (0.20): your ride, how steady the line is, its speed rank, and for a
    /// train how it's made up and how busy.
    @ViewBuilder private var details: some View {
        let ride = live.boardRides["\(d.stopId)|\(d.tripId)"]
        let known = trainTrip?.trip.first
        VStack(alignment: .leading, spacing: DS.s20) {
            if let r = ride, !d.cancelled {
                VStack(alignment: .leading, spacing: DS.s8) {
                    DSHeader(title: "Your ride")
                    Text("\(Fmt.rideText(r.minutes)) ride to \(r.station) station, arrives \(Fmt.hhmm(r.arrival))").font(DS.sub).monospacedDigit().foregroundStyle(DS.text)
                }
            } else if let pt = trainTrip {
                VStack(alignment: .leading, spacing: DS.s8) {
                    DSHeader(title: "Your ride", sub: pt.trip.rideLabel)
                    Text("Arrives \(pt.to.short) \(Fmt.hhmm(pt.trip.last.arrival))").font(DS.sub).monospacedDigit().foregroundStyle(DS.text)
                }
            }
            DSSteadyInfo(line: d.line, train: d.train, stop: d.train ? known?.toStop : nil, at: d.leaves)
            if let r = ride {
                DSRankInfo(rank: RankInfo(grade: d.cancelled ? nil : r.grade, minutes: r.minutes, best: r.best,
                                          stretch: "\(Fmt.place(d.stopName)) → \(r.station)"), cancelled: d.cancelled)
            } else if let k = known {
                DSRankInfo(rank: RankInfo.of(k), cancelled: d.cancelled)
            }
            if d.train {
                if let k = known { TrainNoticeLines(rides: [k]) }                                  // (0.52.1)
                else { TrainBoardNotice(d: d) }
                DSTrainInfo(info: known.flatMap { ns.rail($0) }, nsMissing: ns.available == false)
            } else {
                VStack(alignment: .leading, spacing: DS.s8) {
                    DSHeader(title: "How busy")
                    Text("There’s no busyness forecast for buses.").font(DS.sub).foregroundStyle(DS.secondary)
                }
            }
        }
        .padding(.top, DS.s8)
    }

    /// This train as a one-ride trip between two of your stations, as the old train page watches it (`HomeView.trainTrip`):
    /// only a train your trips or lists know (they have its number for NS), between stations NS covers.
    private var trainTrip: PanelTrip? {
        guard d.train else { return nil }
        let known = (live.trains.map(\.trip) + live.next).flatMap(\.rides).first { $0.tripId == d.tripId && $0.isTrain }
        guard let r = known, !r.num.isEmpty,
              let from = Place.all.first(where: { $0.short == Fmt.place(r.fromStop) }) ?? Self.station(r.fromStop, id: r.fromId, lat: r.fromLat, lon: r.fromLon),
              NSStore.code(from) != nil,
              let to = Place.all.first(where: { $0.short == Fmt.place(r.toStop) }) ?? Self.station(r.toStop, id: "", lat: r.toLat, lon: r.toLon)
        else { return nil }
        return PanelTrip(trip: DoorTrip(rides: [r], start: r.departure, end: r.arrival), from: from, to: to)
    }

    /// Any NS station a train leaves from or gets to, as a place (0.24: not only your corridor's stations).
    private static func station(_ name: String, id: String, lat: Double?, lon: Double?) -> Place? {
        guard let lat, let lon, NSStore.code(stopId: id, name: name) != nil else { return nil }
        return Place(key: "s:\(id.isEmpty ? name : id)", name: name, short: Fmt.place(name), ids: id.isEmpty ? ["\(lat),\(lon)"] : [id],
                     coordinate: .init(latitude: lat, longitude: lon), spoken: Fmt.place(name))
    }

    private var fromText: String {
        let name = tap.stop.rail ? Fmt.place(tap.stop.name) : Fmt.stop(tap.stop.name)
        if d.train, let p = d.platform { return "From \(name) · platform \(p)" }
        return "From \(name)"
    }

    private var status: String {
        if d.cancelled { return "Cancelled" }
        if !d.live { return "Planned time (no live times)" }
        if d.delay >= 1 { return "\(d.delay) min late (planned \(Fmt.hhmm(d.scheduled)))" }
        if d.delay <= -1 { return "\(-d.delay) min early" }
        return "On time"
    }

    private func action(icon: String, title: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.body.weight(.semibold)).foregroundStyle(DS.accentText).frame(width: 24)
                Text(title).font(DS.bodyStrong).foregroundStyle(DS.text)
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(DS.secondary)
            }
            .padding(.horizontal, DS.s16).frame(minHeight: 52).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
