import CoreLocation
import SwiftUI

/// (0.55.0, Android 0.22.0, concept T2 "Leave-in hero") The chosen trip: the dock opened all the way. "To Sint Lucas ⌄"
/// (the destination switcher) by the close chevron; one ring that says when to leave, the times and the lines under it;
/// three times of the same lines to swap between (a 250 ms fade and slide); the steps folded away ("5 steps", the
/// departures board inside the first ride's step); one green button (Take, or the dock's next step once taken) and a
/// plain one under it. The watching is `GoStore`'s as before: Take does what Take did, the dock's step what the dock's
/// button does. No green words on it (`ChosenTrip`, docs/chosen-trip-vectors.json).
struct ChosenTripView: View {
    @EnvironmentObject var go: GoStore
    @EnvironmentObject var trip: TripManager
    @EnvironmentObject var ns: NSStore
    @EnvironmentObject var live: LiveStore
    @EnvironmentObject var near: NearMe
    @ObservedObject private var nearby = DockNearby.shared
    /// (0.54.9) A new position redraws the page's next step (at the stop: waiting, never "Walk to …").
    @ObservedObject private var walker = DockWalkModel.shared
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dynamicTypeSize) private var typeSize

    struct Entry: Identifiable {
        var id: String { title }
        let title: String
        let icon: String
        let action: () -> Void
    }

    let title: String
    let menu: [Entry]
    let close: () -> Void
    let walk: (WalkTarget) -> Void

    /// The time shown in the hero, by its first ride (nil: the one you have).
    @State private var picked: String?
    @State private var open = false
    @State private var fade: Double = 1
    @State private var between: [String: [String]] = [:]
    @ScaledMetric(relativeTo: .headline) private var titleSize: CGFloat = 17
    @ScaledMetric(relativeTo: .title) private var timesSize: CGFloat = 26
    @ScaledMetric(relativeTo: .subheadline) private var chipSize: CGFloat = 15
    @ScaledMetric(relativeTo: .subheadline) private var bodySize: CGFloat = 14
    @ScaledMetric(relativeTo: .footnote) private var wordSize: CGFloat = 13

    private var large: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        GeometryReader { g in
            TimelineView(.periodic(from: .now, by: 15)) { tl in
                if let best = go.best {
                    page(best, height: g.size.height, now: tl.date)
                }
            }
        }
        .background(DS.surface)
        .onChange(of: go.best?.first.tripId) { _, _ in picked = nil }
    }

    private var pool: [DoorTrip] { [go.best].compactMap { $0 } + go.others }

    @ViewBuilder private func page(_ best: DoorTrip, height: CGFloat, now: Date) -> some View {
        let shown: DoorTrip = pool.first { $0.first.tripId == picked } ?? best
        let mine: Bool = go.docked && shown.first.tripId == best.first.tripId
        let step: Step = dockStep(best, now: now)
        VStack(spacing: 0) {
            header
            ScrollView(showsIndicators: false) {
                VStack(spacing: DS.s12) {
                    hero(shown, mine: mine, step: step, now: now)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: large ? 0 : height * ChosenTrip.heroShare, alignment: .top)
                        .opacity(fade)
                        .offset(y: reduce ? 0 : (1 - fade) * 8)
                    VStack(spacing: DS.s12) {
                        timesRow(best, shown: shown, now: now)
                        stepsCard(shown)
                    }
                    .padding(.horizontal, DS.edge)
                }
                .padding(.bottom, DS.s12)
            }
            bottom(best, shown: shown, mine: mine, step: step)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    // MARK: 1. the header

    private var header: some View {
        HStack(spacing: 10) {
            Button(action: close) {
                Image(systemName: "chevron.down").font(.system(size: 16, weight: .bold)).foregroundStyle(DS.text)
                    .frame(width: 44, height: 44)
                    .background(DS.surface2, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close. It keeps watching, in the dock.")
            Menu {
                ForEach(menu) { e in Button(action: e.action) { Label(e.title, systemImage: e.icon) } }
            } label: {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: titleSize, weight: .bold)).foregroundStyle(DS.text).lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(DS.secondary)
                }
                .frame(minHeight: DS.hit)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("\(title). Tap to change where you’re going.")
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, DS.edge)
        .padding(.top, 2)
    }

    // MARK: 2. the hero

    private func hero(_ t: DoorTrip, mine: Bool, step: Step, now: Date) -> some View {
        let target: Double = mine ? DockLine.ringTarget(state: step.state, leave: t.start.timeIntervalSince1970, departure: t.first.departure.timeIntervalSince1970)
            : t.start.timeIntervalSince1970
        let atStop: Bool = mine && (step.state == .atStop || step.state == .boarding)
        let mins: Int = DockLine.minutes(target: target, now: now.timeIntervalSince1970)
        return VStack(spacing: 14) {
            HeroRing(minutes: mins, atStop: atStop, size: CGFloat(ChosenTrip.ringSize(largeText: large)), reduce: reduce, wordSize: wordSize)
            Text("\(Fmt.hhmm(t.first.departure)) → \(Fmt.hhmm(t.end))")
                .font(.system(size: timesSize, weight: .heavy)).monospacedDigit().foregroundStyle(DS.text)
                .lineLimit(1).minimumScaleFactor(0.7)
            legs(t)
        }
        .padding(.horizontal, DS.edge).padding(.top, 22).padding(.bottom, 4)
    }

    private func legs(_ t: DoorTrip) -> some View {
        let words: String = ChosenTrip.summary(duration: Self.duration(t), changes: t.changes)
        let pills = HStack(spacing: 6) {
            ForEach(Array(t.rides.enumerated()), id: \.offset) { k, r in
                if k > 0 { Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(DS.secondary).accessibilityHidden(true) }
                DSLinePill(line: r.isTrain ? Transit.trainLabel(r.line) : r.line, train: r.isTrain)
            }
        }.fixedSize()
        let text = Text(words).font(.system(size: bodySize)).monospacedDigit().foregroundStyle(DS.secondary)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { pills; text.fixedSize() }
            VStack(spacing: 6) { pills; text.multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true) }
        }
        .accessibilityElement(children: .combine)
    }

    /// "1 h 32", "20 min" (the hero's own short form, as on Android).
    static func duration(_ t: DoorTrip) -> String {
        let n: Int = max(1, Int((t.end.timeIntervalSince(t.start) / 60).rounded()))
        return n >= 60 ? "\(n / 60) h \(String(format: "%02d", n % 60))" : "\(n) min"
    }

    // MARK: 3. the other times

    @ViewBuilder private func timesRow(_ best: DoorTrip, shown: DoorTrip, now: Date) -> some View {
        let all: [ChosenTrip.Time] = pool.map { t in
            ChosenTrip.Time(id: t.first.tripId, departure: t.first.departure.timeIntervalSince1970, lines: t.rides.map(\.line))
        }
        let ids: [String] = ChosenTrip.times(anchor: best.first.tripId, all: all, now: now.timeIntervalSince1970)
        let times: [DoorTrip] = ids.compactMap { id in pool.first { $0.first.tripId == id } }
        if times.count > 1 {
            HStack(spacing: 8) {
                ForEach(times, id: \.first.tripId) { t in
                    let on: Bool = t.first.tripId == shown.first.tripId
                    Button { pick(t, best: best) } label: {
                        Text(Fmt.hhmm(t.first.departure)).font(.system(size: chipSize, weight: .bold)).monospacedDigit()
                            .foregroundStyle(DS.text)
                            .padding(.horizontal, 16).frame(minHeight: 44)
                            .background(on ? DS.surface3 : Color.clear, in: Capsule())
                            .overlay(Capsule().strokeBorder(on ? DS.legQuiet : DS.divider, lineWidth: 1))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .animation(reduce ? nil : .easeInOut(duration: 0.2), value: on)
                    .accessibilityLabel("Leave \(Fmt.hhmm(t.first.departure)), there \(Fmt.hhmm(t.end))")
                    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Other times")
        }
    }

    /// Another time: the hero swaps with a short fade and slide (no slide with Reduce Motion), the button follows.
    private func pick(_ t: DoorTrip, best: DoorTrip) {
        let id: String? = t.first.tripId == best.first.tripId ? nil : t.first.tripId
        guard id != picked else { return }
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) { fade = 0; picked = id }
        DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.25)) { fade = 1 } }
    }

    // MARK: 4. the steps

    private func stepsCard(_ t: DoorTrip) -> some View {
        let rides: [ChosenTrip.Ride] = t.rides.map { r in
            ChosenTrip.Ride(line: r.isTrain ? Transit.trainLabel(r.line) : r.line, isTrain: r.isTrain, departure: r.departure.timeIntervalSince1970,
                            arrival: r.arrival.timeIntervalSince1970, fromStop: Fmt.place(r.fromStop), toStop: Fmt.place(r.toStop),
                            platform: r.platform, walkBefore: r.walkBefore)
        }
        let home: Bool = go.dest == .home && live.custom == nil
        let steps: [ChosenTrip.Step] = ChosenTrip.steps(leave: t.start.timeIntervalSince1970, end: t.end.timeIntervalSince1970, rides: rides,
                                                        dest: go.dest.short, home: home, walkAfter: t.walkAfter)
        let ease: Animation = .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.3)
        return VStack(spacing: 0) {
            Button {
                if reduce { open.toggle() } else { withAnimation(ease) { open.toggle() } }
            } label: {
                HStack {
                    Text(ChosenTrip.stepsTitle(steps.count)).font(.system(size: chipSize, weight: .semibold)).foregroundStyle(DS.text)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.down").font(.system(size: 14, weight: .bold)).foregroundStyle(DS.secondary)
                        .rotationEffect(.degrees(open ? 180 : 0))
                        .animation(reduce ? nil : .easeInOut(duration: 0.25), value: open)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, DS.edge)
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            .accessibilityHint(open ? "Hides the steps" : "Shows the steps")
            if open {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { _, s in stepRow(s, t) }
                }
                .padding(.horizontal, DS.edge).padding(.bottom, DS.s12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .transition(.opacity)
                .task(id: t.id) { await loadBetween(t) }
            }
        }
        .background(DS.surface2, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(DS.divider, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder private func stepRow(_ s: ChosenTrip.Step, _ t: DoorTrip) -> some View {
        let time = Text(Fmt.hhmm(Date(timeIntervalSince1970: s.at))).font(.system(size: bodySize, weight: .bold)).monospacedDigit().foregroundStyle(DS.text)
        let what = Text(s.what).font(.system(size: bodySize)).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
        VStack(alignment: .leading, spacing: 4) {
            Group {
                if large {
                    VStack(alignment: .leading, spacing: 2) { time; what }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 12) { time.frame(minWidth: 48, alignment: .leading); what }
                }
            }
            .accessibilityElement(children: .combine)
            let indent: CGFloat = large ? 0 : 60
            if s.kind == .ride, let k = s.ride, k < t.rides.count, let via = between[t.rides[k].tripId], !via.isEmpty {
                Text(Self.viaWords(via)).font(.system(size: wordSize)).foregroundStyle(DS.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.leading, indent)
            }
            if s.board, t.first.fromId != "onboard", !t.first.fromId.isEmpty {
                let f: Ride = t.first
                let here: String = Fmt.place(f.fromStop)
                let lines: Set<String> = Set(([t] + go.others).filter { Fmt.place($0.first.fromStop) == here }.map(\.first.line))
                let stopId: String = f.fromId
                FromStopDisclosure(ride: f, usefulLines: lines, plain: true) { row in
                    Task { await go.chooseDeparture(tripId: row.dep.tripId, departure: row.dep.time, stopId: stopId) }
                }
                .padding(.leading, indent)
            }
        }
    }

    /// The stops a ride passes, once the steps are open (its stops as the route view asks for them; kept a few minutes).
    private func loadBetween(_ t: DoorTrip) async {
        for r in t.rides where !r.tripId.isEmpty && between[r.tripId] == nil {
            let stops: [TripStop] = await Transit.tripStops(r.tripId, maxAge: 300)
            let names: [String] = stops.map { Fmt.place($0.name) }
            let times: [Double?] = stops.map { $0.arrival?.timeIntervalSince1970 }
            between[r.tripId] = ChosenTrip.between(names: names, times: times, departure: r.departure.timeIntervalSince1970,
                                                   arrival: r.arrival.timeIntervalSince1970, from: Fmt.place(r.fromStop), to: Fmt.place(r.toStop))
        }
    }

    /// "3 stops: Berlicum · Rosmalen · Den Bosch Oost", the first few and how many more.
    static func viaWords(_ stops: [String]) -> String {
        let head: String = stops.prefix(4).joined(separator: " · ")
        let n: String = stops.count == 1 ? "1 stop" : "\(stops.count) stops"
        return stops.count > 4 ? "\(n): \(head) and \(stops.count - 4) more" : "\(n): \(head)"
    }

    // MARK: 5. the bottom

    @ViewBuilder private func bottom(_ best: DoorTrip, shown: DoorTrip, mine: Bool, step: Step) -> some View {
        VStack(spacing: 6) {
            if let st = go.standing {
                let f: Ride = st.first
                Text(StandingWith.question(line: f.isTrain ? Transit.trainLabel(f.line) : f.line, leaves: Fmt.hhmm(f.departure)))
                    .font(.system(size: chipSize, weight: .semibold)).monospacedDigit().foregroundStyle(DS.text).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                green("Yes, start", hint: "Starts the ride on it now") { go.standingYes() }
                plain("No") { go.standingNo() }
            } else {
                let b = ChosenTrip.button(docked: mine, primary: step.primary, time: Fmt.hhmm(shown.first.departure), walkTitle: step.walkTitle,
                                          lineName: step.lineName, nextTime: nil)
                if b.kind == .wait, let title = b.title {
                    Label(title, systemImage: "clock")
                        .font(.system(size: titleSize, weight: .semibold)).foregroundStyle(DS.text)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(DS.surface2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(DS.divider, lineWidth: 1))
                        .accessibilityElement(children: .combine)
                    plain("I’m on the \(step.lineName)") { step.run() }
                } else if let title = b.title {
                    green(title, hint: b.kind == .take ? PlanPick.goHint(stop: Fmt.place(shown.last.toStop)) : nil) {
                        if b.kind == .take { take(shown, best: best) } else { step.run() }
                    }
                }
                if go.lookingOff != nil {
                    plain("Stop looking with the screen off") { go.stopLookingOff() }
                } else if mine, step.state != .picked, BackgroundLook.offers(watching: go.watching, riding: trip.phase != .idle, looking: false) {
                    plain(BackgroundLook.buttonTitle) { go.keepLookingOff() }
                }
            }
        }
        .padding(.horizontal, DS.edge).padding(.top, DS.s8).padding(.bottom, 6)
    }

    /// The one green button: radius 14, not a pill.
    private func green(_ title: String, hint: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: titleSize, weight: .bold)).monospacedDigit().foregroundStyle(DS.onAccent)
                .multilineTextAlignment(.center).lineLimit(3)
                .padding(.horizontal, DS.edge).padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(DS.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityHint(hint ?? "")
    }

    /// The plain one under it: neutral words, a full touch target.
    private func plain(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: chipSize)).foregroundStyle(DS.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Take: what Take did. Another time is chosen (`chooseDeparture`, the trip you watch now); the one you have, kept. Not
    /// docked yet (the sheet over the tabs): it docks, as before. Docked: it stays open, the button the dock's next step.
    private func take(_ t: DoorTrip, best: DoorTrip) {
        let mineNow: Bool = t.first.tripId == best.first.tripId
        let tripId: String = t.first.tripId
        let dep: Date = t.first.departure
        let stop: String = t.first.fromId
        let docked: Bool = go.docked
        Task { @MainActor in
            if mineNow { go.keep() }
            let ok: Bool = mineNow ? true : await go.chooseDeparture(tripId: tripId, departure: dep, stopId: stop)
            if ok && !docked { withAnimation(.easeInOut(duration: 0.35)) { GoStore.back(go) } }
        }
    }

    // MARK: the dock's next step (as `TripDockBar` works it out)

    struct Step {
        let state: TripDock.State
        let primary: DockLine.Primary
        let walkTitle: String
        let lineName: String
        let run: () -> Void
    }

    private func dockStep(_ t: DoorTrip, now: Date) -> Step {
        let f: Ride = t.first
        var i = TripDock.Input(docked: go.docked, leave: t.start.timeIntervalSince1970,
                               departure: (go.dockedDeparture ?? f.departure).timeIntervalSince1970, now: now.timeIntervalSince1970)
        i.seen = go.seen != nil || go.onBoard != nil
        i.riding = trip.phase != .idle
        i.ended = go.arrived || !go.watching
        var away: Double? = nil
        if let a = f.fromLat, let o = f.fromLon, let h = go.here ?? near.position {
            away = h.distance(from: CLLocation(latitude: a, longitude: o))
        }
        if let a = f.fromLat, let o = f.fromLon, let h = go.here {
            i.atStop = TripDock.atStop(walkBefore: f.walkBefore, metres: h.distance(from: CLLocation(latitude: a, longitude: o)))
        }
        let s: TripDock.State = TripDock.state(i)
        let line: String = f.isTrain ? Transit.trainLabel(f.line) : f.line
        // what the dock asks now (`BoardAsk`), without its own short list (that is the dock's)
        let own = BoardAsk.Vehicle(tripId: f.tripId, line: f.line, isTrain: f.isTrain, headsign: f.headsign)
        var b = BoardAsk.Input(own: own, departure: (go.dockedDeparture ?? f.departure).timeIntervalSince1970, now: now.timeIntervalSince1970)
        b.riding = trip.phase != .idle
        b.docked = go.docked && [TripDock.State.watching, .boarding, .leaveSoon, .atStop].contains(s)
        b.standing = go.standing != nil
        b.stopMetres = away
        b.atStop = s == .atStop || walker.near(f.fromLat.flatMap { a in f.fromLon.map { GeoPoint(lat: a, lon: $0) } }, now: now.timeIntervalSince1970)
        b.seen = go.seen != nil || go.onBoard != nil
        b.moving = nearby.freshMoving(now: now)
        b.vehicles = nearby.freshVehicles(now: now)
        let ask: BoardAsk.Prompt = b.docked && !b.riding && !b.standing ? BoardAsk.prompt(b) : .nothing
        let info: RailInfo? = f.isTrain ? ns.rail(f) : nil
        let at: StopLabel.Where = StopLabel.make(kind: StopLabel.kind(isTrain: f.isTrain, line: f.line), stop: f.fromStop,
                                                 track: StopLabel.clean(info?.track) ?? f.platform,
                                                 planned: StopLabel.clean(info?.plannedTrack) ?? f.plannedPlatform)
        let stopName: String = DockLine.stopName(at.place.isEmpty ? f.fromStop : at.place)
        var target: WalkTarget? = nil
        if go.standing == nil, f.walkBefore > 0, f.fromId != "onboard", let a = f.fromLat, let o = f.fromLon {
            let saved: Bool = go.asOf != nil
            target = WalkTarget(name: DockLine.stopName(f.fromStop), lat: a, lon: o, rail: f.isTrain,
                                catchText: saved ? nil : "the \(GoStore.what(f)) at \(Fmt.hhmm(f.departure))", leaves: saved ? nil : f.departure,
                                spot: WalkTarget.spotOf(f, info))
        }
        // (0.54.9) at the stop you board at (the dock's walker says so): waiting, never "Walk to …"
        let stop: GeoPoint? = f.fromLat.flatMap { a in f.fromLon.map { GeoPoint(lat: a, lon: $0) } }
        let waiting: Bool = walker.walk(trip: t.id, stop: stop, now: now.timeIntervalSince1970, leave: t.start.timeIntervalSince1970,
                                        departure: f.departure.timeIntervalSince1970).waiting
        let p: DockLine.Primary = DockLine.primary(state: s, ask: ask, canWalk: target != nil, hasNext: false, planned: false,
                                                   atStop: waiting)
        let seenNear: Bool = BoardAsk.ownNear(b)
        let walkTo: (WalkTarget) -> Void = walk
        let store: GoStore = go
        let run: () -> Void = {
            switch p {
            case .walk: if let w = target { walkTo(w) }
            case .board, .onIt, .pick, .wait: store.startByHand(t, seen: seenNear)
            case .watchAgain: store.again()
            default: break
            }
        }
        return Step(state: s, primary: p, walkTitle: DockLine.walkTitle(stopName, spot: at.chip),
                    lineName: BoardAsk.name(line: line, isTrain: f.isTrain), run: run)
    }
}

/// The hero's ring: grey above 10 min, green at 10 or less, orange at 5 or less; full at an hour. "leave in / 19 / min".
/// A timer to VoiceOver: "Leave in 19 minutes".
struct HeroRing: View {
    let minutes: Int
    let atStop: Bool
    let size: CGFloat
    let reduce: Bool
    let wordSize: CGFloat

    var body: some View {
        let ring: ChosenTrip.Ring = ChosenTrip.ring(minutes)
        let color: Color = ring.tone == .now ? DS.warning : ring.tone == .soon ? DS.accentText : DS.secondary
        let text = DockLine.ringText(minutes)
        let small: Bool = size < 150
        let line: CGFloat = small ? 10 : 12
        let inset: CGFloat = size * 11 / 170
        let ease: Animation = .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.6)
        return ZStack {
            Circle().stroke(DS.surface3, lineWidth: line).padding(inset)
            Circle().trim(from: 0, to: ring.progress)
                .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(inset)
                .animation(reduce ? nil : ease, value: ring.progress)
                .animation(reduce ? nil : .easeInOut(duration: 0.3), value: ring.tone)
            VStack(spacing: 0) {
                Text(atStop ? "leaves in" : "leave in").font(.system(size: wordSize)).foregroundStyle(DS.secondary)
                // the number keeps the ring's size at any text size (the words around it say the rest)
                Text(text.number).font(.system(size: small ? 40 : 54, weight: .heavy)).monospacedDigit().foregroundStyle(DS.text)
                    .lineLimit(1).minimumScaleFactor(0.5)
                Text(text.unit).font(.system(size: wordSize)).foregroundStyle(DS.secondary)
            }
            .padding(inset + line)
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(DockLine.ringSpoken(minutes, atStop: atStop))
        .accessibilityAddTraits(.updatesFrequently)
    }
}
