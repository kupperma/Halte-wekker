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
    /// (travel S6a) The dock machine (`frame.dock`): a new look redraws the page's next step (its state, at-stop bit,
    /// ring and ask; at the stop: waiting, never "Walk to …").
    @ObservedObject private var travel: TravelHost = TravelHost.shared
    /// (0.54.23) An in-app notice while the page is up: in the page, never a banner over its header and ring.
    @ObservedObject private var notices = Notices.shared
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
    /// (0.54.17) The dock's height when it is open in place (nil: the sheet over the tabs, all the way up). Medium is the
    /// same page made small (`DockDetent`): field, half open it still showed the old Go to card.
    var detent: DockSheet.Detent? = nil
    /// Its route, live (the page pushes it inside the sheet).
    var route: (Ride) -> Void = { _ in }

    /// The time shown in the hero, by its first ride (nil: the one you have).
    @State private var picked: String?
    @State private var open = false
    @State private var fade: Double = 1
    @State private var between: [String: [String]] = [:]
    /// (0.54.17, H3) The trains' sizes for the trip line with you (coaches, where to stand).
    @State private var sizes: [String: TrainSize] = [:]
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
        .onChange(of: go.best?.first.tripId) { _, _ in picked = nil; open = false }
        // (0.54.23, T2) the steps start folded; the page tells the root it's up (the notice banner then stays off it)
        .onAppear { open = false; ChosenPageUp.shared.up = pageUp }
        .onChange(of: detent) { _, _ in ChosenPageUp.shared.up = pageUp }
        .onDisappear { ChosenPageUp.shared.up = false }
    }

    /// All the way up (the sheet over the tabs, or the dock opened large): its top is where a banner would go.
    private var pageUp: Bool { detent == nil || detent == .large }

    private var pool: [DoorTrip] { [go.best].compactMap { $0 } + go.others }

    /// (0.54.23, field: no other times) the other times of the same lines come from every way of the answer, not only
    /// the five soonest (those are mostly other lines).
    private var timePool: [DoorTrip] {
        var seen = Set<String>()
        return (pool + go.sameWays).filter { seen.insert($0.first.tripId).inserted }
    }

    @ViewBuilder private func page(_ best: DoorTrip, height: CGFloat, now: Date) -> some View {
        let shown: DoorTrip = timePool.first { $0.first.tripId == picked } ?? best
        let mine: Bool = go.docked && shown.first.tripId == best.first.tripId
        let step: Step = dockStep(best, now: now)
        let b = button(shown, mine: mine, step: step)
        let quiet: (title: String, run: () -> Void)? = look(mine: mine, step: step)
        let fit: DockDetent.Fit = fitNow(height: height, here: mine && step.here, best: best, now: now, button: b, look: quiet != nil)
        let ease: Animation = .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.3)
        // (0.54.23, field: the ring cut off under the header, its number a white stub) all the way up the hero is fixed
        // under the header, as T2 has it: only the times, the steps and the rest scroll (at large text all of it does)
        let pinned: Bool = !fit.row && !large
        let heroView = Group {
            if fit.row {
                heroRow(shown, mine: mine, step: step, now: now, fit: fit, wait: b.kind == .wait ? b.title : nil)
            } else {
                hero(shown, mine: mine, step: step, now: now)
            }
        }
        .frame(maxWidth: .infinity)
        .opacity(fade)
        .offset(y: reduce ? 0 : (1 - fade) * 8)
        VStack(spacing: 0) {
            if fit.header { header.transition(.opacity) }
            if pageUp, let n = notices.current, ChosenTrip.noticeSpot(kind: n.kind, pageUp: true) == .inline {
                NoticeBannerNew(notice: n) { notices.dismiss() }
                    .padding(.horizontal, DS.edge).padding(.top, DS.s8)
                    .transition(.opacity)
            }
            if pinned { heroView.fixedSize(horizontal: false, vertical: true) }
            ScrollView(showsIndicators: false) {
                VStack(spacing: DS.s12) {
                    if !pinned {
                        heroView.frame(minHeight: large || fit.row ? 0 : height * ChosenTrip.heroShare, alignment: .top)
                    }
                    VStack(spacing: DS.s12) {
                        if fit.here && shown.first.tripId == best.first.tripId { hereLine(shown).transition(.opacity) }
                        if fit.times { timesRow(best, shown: shown, now: now).transition(.opacity) }
                        if fit.steps { stepsCard(shown).transition(.opacity) }
                        if fit.details { details(shown, here: fit.here && shown.first.tripId == best.first.tripId) }
                        if !fit.lookPinned, let q = quiet { plain(q.title, action: q.run) }
                    }
                    .padding(.horizontal, DS.edge)
                }
                .padding(.bottom, DS.s12)
            }
            .scrollBounceBehavior(.basedOnSize)
            bottom(best, shown: shown, step: step, b: b, quiet: fit.lookPinned ? quiet : nil, waitInline: fit.waitInline)
        }
        // (0.54.17) between the heights and while it's dragged: the sections come and go with a short ease (none with
        // Reduce Motion)
        .animation(reduce ? nil : ease, value: fit)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    /// (0.54.17) What fits at this height (`DockDetent`): medium the page made small, large all of it.
    private func fitNow(height: CGFloat, here: Bool, best: DoorTrip, now: Date, button b: (kind: ChosenTrip.Button, title: String?),
                        look: Bool) -> DockDetent.Fit {
        var i = DockDetent.Input(detent: (detent ?? .large) == .large ? "large" : "medium", height: Double(height))
        i.largeText = large
        i.here = here
        i.times = timeIds(best, now: now).count > 1
        let kind: DockDetent.Button = b.kind == .wait ? DockDetent.Button.wait : DockDetent.Button.green
        i.button = b.title == nil ? DockDetent.Button.none : kind
        i.look = look
        i.standing = go.standing != nil
        return DockDetent.fit(i)
    }

    /// The one button (`ChosenTrip.button`): Take, or the dock's next step once taken.
    private func button(_ shown: DoorTrip, mine: Bool, step: Step) -> (kind: ChosenTrip.Button, title: String?) {
        ChosenTrip.button(docked: mine, primary: step.primary, time: Fmt.hhmm(shown.first.departure), walkTitle: step.walkTitle,
                          lineName: step.lineName, nextTime: nil)
    }

    /// The plain button for the look with the screen off, when it's offered.
    private func look(mine: Bool, step: Step) -> (title: String, run: () -> Void)? {
        guard go.standing == nil else { return nil }
        let g: GoStore = go
        if go.lookingOff != nil { return ("Stop looking with the screen off", { g.stopLookingOff() }) }
        if mine, step.state != .picked, BackgroundLook.offers(watching: go.watching, riding: trip.phase != .idle, looking: false) {
            return (BackgroundLook.buttonTitle, { g.keepLookingOff() })
        }
        return nil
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
        let target: Double = mine ? step.ringTarget ?? DockLine.ringTarget(state: step.state, leave: DockRead.leave(t).timeIntervalSince1970,
                                                                            departure: t.first.departure.timeIntervalSince1970)
            : DockRead.leave(t).timeIntervalSince1970
        let atStop: Bool = mine && (step.state == .atStop || step.state == .boarding)
        let mins: Int = DockLine.minutes(target: target, now: now.timeIntervalSince1970)
        return VStack(spacing: 14) {
            HeroRing(minutes: mins, atStop: atStop, size: CGFloat(ChosenTrip.ringSize(largeText: large)), reduce: reduce, wordSize: wordSize,
                     time: Fmt.hhmm(Date(timeIntervalSince1970: target)))
            Text("\(Fmt.hhmm(t.first.departure)) → \(Fmt.hhmm(trip.doorEnd(of: t)))")
                .font(.system(size: timesSize, weight: .heavy)).monospacedDigit().foregroundStyle(DS.text)
                .lineLimit(1).minimumScaleFactor(0.7)
            legs(t)
        }
        .padding(.horizontal, DS.edge).padding(.top, 22).padding(.bottom, 4)
    }

    /// (0.54.17) Medium: the same hero made small, the ring (170 / 1.618) beside the times and the lines. At the stop it
    /// says so ("You're here · Stop C"); with no room for the grey wait slab, "Waiting for the 305" is here instead.
    private func heroRow(_ t: DoorTrip, mine: Bool, step: Step, now: Date, fit: DockDetent.Fit, wait: String?) -> some View {
        let target: Double = mine ? step.ringTarget ?? DockLine.ringTarget(state: step.state, leave: DockRead.leave(t).timeIntervalSince1970,
                                                                            departure: t.first.departure.timeIntervalSince1970)
            : DockRead.leave(t).timeIntervalSince1970
        let atStop: Bool = mine && (step.state == .atStop || step.state == .boarding)
        let mins: Int = DockLine.minutes(target: target, now: now.timeIntervalSince1970)
        let ring = HeroRing(minutes: mins, atStop: atStop, size: CGFloat(fit.ring), reduce: reduce, wordSize: min(wordSize, 12),
                            time: Fmt.hhmm(Date(timeIntervalSince1970: target)))
        let words = VStack(alignment: .leading, spacing: 6) {
            if mine && step.here {
                HStack(spacing: 6) {
                    Circle().fill(HereLineView.you).frame(width: 8, height: 8).accessibilityHidden(true)
                    Text("YOU’RE HERE · \(step.stopWords)").font(DS.caption).tracking(1.0).foregroundStyle(DS.secondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                .accessibilityElement(children: .combine)
            }
            if fit.waitInline, let wait {
                Label(wait, systemImage: "clock").font(.system(size: chipSize, weight: .semibold)).foregroundStyle(DS.text)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            Text("\(Fmt.hhmm(t.first.departure)) → \(Fmt.hhmm(trip.doorEnd(of: t)))")
                .font(.system(size: timesSize * 0.85, weight: .heavy)).monospacedDigit().foregroundStyle(DS.text)
                .lineLimit(1).minimumScaleFactor(0.7)
            legs(t, leading: true)
        }
        return Group {
            if large {
                VStack(spacing: 10) { ring; words.frame(maxWidth: .infinity, alignment: .leading) }
            } else {
                HStack(alignment: .center, spacing: DS.s16) { ring; words; Spacer(minLength: 0) }
            }
        }
        .padding(.horizontal, DS.edge).padding(.top, 8).padding(.bottom, 4)
    }

    /// (0.54.17, H3 "Trip line with you", as the at-stop card had it in 0.54.14) The whole trip as one line, NS's word on
    /// each train and how busy it is in the part you tap; "Find another way" on a cancelled or cut-short train.
    private func hereLine(_ t: DoorTrip) -> some View {
        let g: GoStore = go
        let another: ((HereLine.Leg) -> Void)? = g.canFindAnother ? { (l: HereLine.Leg) in withAnimation(DS.quick) { g.anotherWay(avoid: l.num) } } : nil
        let home: Bool = go.dest == .home && live.custom == nil
        return HereLineView(legs: HereLegs.make(t, ns: NSStore.shared, sizes: sizes), end: trip.doorEnd(of: t).timeIntervalSince1970,
                            place: home ? "home" : go.dest.short, tight: Risk.weakest(t)?.index,
                            next: GoViewNew.nextWay(t, go: go, ns: ns), onAnother: another)
            .padding(DS.s12)
            .background(DS.surface2, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(DS.divider, lineWidth: 1))
            .task(id: t.id) {
                // the same NS calls the lists make (boards, crowd forecast, sizes), on the background lane
                await NSStore.shared.enrich([(trip: t, from: HereLegs.anywhere, to: HereLegs.anywhere)])
                sizes = await HereLegs.sizes(t, ns: NSStore.shared)
            }
    }

    /// (0.54.17) What the old card said under the ride: NS's notices (the trip line says them at the stop), Its route
    /// (live), the student fare. Neutral words: green is the button's.
    private func details(_ t: DoorTrip, here: Bool) -> some View {
        let f: Ride = t.first
        return VStack(alignment: .leading, spacing: DS.s8) {
            if !here { TrainNoticeLines(rides: t.rides) }
            Button { route(f) } label: {
                HStack(spacing: 4) {
                    Image(systemName: "point.topleft.down.to.point.bottomright.curvepath").font(.footnote.weight(.semibold))
                    Text("Its route").font(DS.subStrong)
                    Image(systemName: "chevron.right").font(.caption.weight(.bold))
                }
                .foregroundStyle(DS.text)
                .frame(minHeight: DS.hit).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Its whole route, live")
            StudentFareLine(rides: [f])
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func legs(_ t: DoorTrip, leading: Bool = false) -> some View {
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
            VStack(alignment: leading ? .leading : .center, spacing: 6) {
                pills
                text.multilineTextAlignment(leading ? .leading : .center).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// "1 h 32", "20 min" (the hero's own short form, as on Android).
    static func duration(_ t: DoorTrip) -> String {
        let n: Int = max(1, Int((t.end.timeIntervalSince(t.start) / 60).rounded()))
        return n >= 60 ? "\(n / 60) h \(String(format: "%02d", n % 60))" : "\(n) min"
    }

    // MARK: 3. the other times

    private func timeIds(_ best: DoorTrip, now: Date) -> [String] {
        let all: [ChosenTrip.Time] = timePool.map { t in
            ChosenTrip.Time(id: t.first.tripId, departure: t.first.departure.timeIntervalSince1970, lines: t.rides.map(\.line))
        }
        return ChosenTrip.times(anchor: best.first.tripId, all: all, now: now.timeIntervalSince1970)
    }

    @ViewBuilder private func timesRow(_ best: DoorTrip, shown: DoorTrip, now: Date) -> some View {
        let ids: [String] = timeIds(best, now: now)
        let times: [DoorTrip] = ids.compactMap { id in timePool.first { $0.first.tripId == id } }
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
                    .accessibilityLabel("Leave \(Fmt.hhmm(t.first.departure)), there \(Fmt.hhmm(trip.doorEnd(of: t)))")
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
        let steps: [ChosenTrip.Step] = ChosenTrip.steps(leave: DockRead.leave(t).timeIntervalSince1970, end: trip.doorEnd(of: t).timeIntervalSince1970, rides: rides,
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

    @ViewBuilder private func bottom(_ best: DoorTrip, shown: DoorTrip, step: Step, b: (kind: ChosenTrip.Button, title: String?),
                                     quiet: (title: String, run: () -> Void)?, waitInline: Bool) -> some View {
        VStack(spacing: 6) {
            if let st = go.standing {
                let f: Ride = st.first
                Text(StandingWith.question(line: f.isTrain ? Transit.trainLabel(f.line) : f.line, leaves: Fmt.hhmm(f.departure)))
                    .font(.system(size: chipSize, weight: .semibold)).monospacedDigit().foregroundStyle(DS.text).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                green("Yes, start", hint: "Starts the ride on it now") { go.standingYes() }
                plain("No") { go.standingNo() }
            } else if b.kind != .take, step.primary == .pick, let i = step.pickInput {
                // (travel S6a, dock-13) "Which one are you on?" opens the list here as on the dock; never "I'm on the
                // <planned line>"
                BoardAskBlock(prompt: .pick, own: i.own, rows: step.rows, yes: step.run, pick: step.choose, another: {}, ink: DS.text)
                if let q = quiet { plain(q.title, action: q.run) }
            } else {
                if b.kind == .wait, waitInline {
                    // (0.54.17) medium on a small phone: the wait is said in the hero, the button stays
                    plain("I’m on the \(step.lineName)") { step.run() }
                } else if b.kind == .wait, let title = b.title {
                    Label(title, systemImage: "clock")
                        .font(.system(size: titleSize, weight: .semibold)).foregroundStyle(DS.text)
                        .lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, DS.edge)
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
                if let q = quiet { plain(q.title, action: q.run) }
            }
        }
        .padding(.horizontal, DS.edge).padding(.top, DS.s8).padding(.bottom, 6)
    }

    /// The one green button: radius 14, not a pill.
    private func green(_ title: String, hint: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            // (0.54.18, field: the walk wrapped to two lines) one line, always (`DockLine.ctaMax`)
            Text(title).font(.system(size: titleSize, weight: .bold)).monospacedDigit().foregroundStyle(DS.onAccent)
                .multilineTextAlignment(.center).lineLimit(1).minimumScaleFactor(0.7)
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
        /// (0.54.17) At the stop you board at (the at-stop card's "You're here"), and its words ("Stop C", the stop's name).
        var here: Bool = false
        var stopWords: String = ""
        /// (travel S6a) What the ring counts to, the dock machine's (`frame.dock.ring`); nil before its first look.
        var ringTarget: Double? = nil
        /// (travel S6a, dock-13) "Which one are you on?": the list (its input and rows), never "I'm on the <planned line>".
        var pickInput: BoardAsk.Input? = nil
        var rows: [BoardAsk.Row] = []
        var choose: (BoardAsk.Row) -> Void = { _ in }
        let run: () -> Void
    }

    /// (travel S6a, SPEC 4.12) The dock's next step on this page: the state, the at-stop bit, the ring and the ask are the
    /// dock machine's (`frame.dock`, `DockRead`), the ones the dock shows (dock-14, dock-20; INV-26). Before its first look:
    /// no at-stop and no "may be late".
    private func dockStep(_ t: DoorTrip, now: Date) -> Step {
        let f: Ride = t.first
        var i = TripDock.Input(docked: go.docked, leave: DockRead.leave(t).timeIntervalSince1970,
                               departure: (go.dockedDeparture ?? f.departure).timeIntervalSince1970, now: now.timeIntervalSince1970)
        i.seen = go.seen != nil || go.onBoard != nil
        i.riding = trip.phase != .idle
        i.ended = go.arrived || !go.watching
        // (the machine's while it watches; stopped: ended, as `i.ended`; before its first look never gone, INV-25)
        let machine: TC.DockFrame? = DockRead.frame(t)
        var s: TripDock.State = TripDock.state(i)
        if !i.riding, go.docked { s = machine.map { DockRead.shown($0) } ?? DockLook.beforeLook(s) }
        let atStop: Bool = machine?.atStop ?? false
        var away: Double? = nil
        if let a = f.fromLat, let o = f.fromLon, let h = go.here ?? near.position {
            away = h.distance(from: CLLocation(latitude: a, longitude: o))
        }
        let line: String = f.isTrain ? Transit.trainLabel(f.line) : f.line
        // what the dock asks now (`BoardAsk`, the machine's when it has looked)
        let own = BoardAsk.Vehicle(tripId: f.tripId, line: f.line, isTrain: f.isTrain, headsign: f.headsign)
        var b = BoardAsk.Input(own: own, departure: (go.dockedDeparture ?? f.departure).timeIntervalSince1970, now: now.timeIntervalSince1970)
        b.riding = trip.phase != .idle
        b.docked = go.docked && [TripDock.State.watching, .boarding, .leaveSoon, .atStop].contains(s)
        b.standing = go.standing != nil
        b.stopMetres = away
        b.atStop = atStop || s == .atStop
        b.seen = go.seen != nil || go.onBoard != nil
        b.moving = nearby.freshMoving(now: now)
        b.vehicles = nearby.freshVehicles(now: now)
        b.boarding = go.seen.map { BoardAsk.Vehicle(tripId: $0.tripId, line: $0.line, isTrain: $0.isTrain) }
        var ask: BoardAsk.Prompt = .nothing
        if b.docked && !b.riding && !b.standing {
            ask = !go.gateAsk.isEmpty ? .pick : (machine.map { DockRead.ask($0) } ?? BoardAsk.prompt(b))
        }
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
        // (0.54.9) at the stop you board at (the dock machine says so, enter 120 m / leave 200 m): waiting, never "Walk to …"
        let p: DockLine.Primary = DockLine.primary(state: s, ask: ask, canWalk: target != nil, hasNext: false, planned: false,
                                                   atStop: atStop)
        let seenNear: Bool = BoardAsk.ownNear(b)
        let walkTo: (WalkTarget) -> Void = walk
        let store: GoStore = go
        let hand: (Bool) -> Void = { seen in store.startByHand(t, seen: seen) } // TC: hand S2b
        let run: () -> Void = {
            switch p {
            case .walk: if let w = target { walkTo(w) }
            case .board, .onIt, .wait: hand(seenNear)
            case .watchAgain: store.again()
            // (dock-13) the list answers "Which one?" (`choose`), never a start on the planned line
            default: break
            }
        }
        let here: Bool = go.standing == nil && f.fromId != "onboard" && (s == .atStop || s == .boarding || p == .wait)
        var step = Step(state: s, primary: p, walkTitle: DockLine.walkTitle(stopName, spot: at.chip),
                        lineName: BoardAsk.name(line: line, isTrain: f.isTrain), here: here, stopWords: at.chip ?? stopName, run: run)
        step.ringTarget = machine?.ring.map { Double($0.target) }
        if p == .pick {
            step.pickInput = b
            step.rows = go.gateAsk.isEmpty ? BoardAsk.rows(b) : go.gateAsk.map { v in
                BoardAsk.Row(vehicle: BoardAsk.Vehicle(tripId: v.tripId, line: v.line, isTrain: v.isTrain), yours: v.tripId == f.tripId)
            }
            step.choose = { r in
                if store.gateAsk.isEmpty { takeRow(r, t, hand: hand) } else { store.pickGate(r.vehicle.tripId) }
            }
        }
        return step
    }

    /// A row of the list, as the dock's (`TripDockBar`'s row pick): its own bus starts the trip by hand (`hand`, the
    /// page's one by-hand start), near only when its bus is near you; another one starts from on board, planned on from
    /// it (travel S2b, SPEC 4.6 rule 8, dock-12).
    private func takeRow(_ r: BoardAsk.Row, _ t: DoorTrip, hand: (Bool) -> Void) {
        let v = r.vehicle
        let own: Bool = r.yours || v.tripId == t.first.tripId
        if own { hand(BoardAsk.near(metres: v.metres, isTrain: v.isTrain)); return }
        guard StartLook.byHand(key: v.tripId, line: v.line, isTrain: v.isTrain, near: true) else { return }
        HomeActions.startOnBoardByHand(Vehicle(tripId: v.tripId, line: v.line, isTrain: v.isTrain), live: live, trip: trip, near: near)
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
    /// (0.54.18) The clock time it counts to: over three hours the ring says it ("05:39", "leave at"), empty.
    var time: String = ""

    var body: some View {
        let ring: ChosenTrip.Ring = ChosenTrip.ring(minutes)
        let face: DockLine.Face = DockLine.face(minutes, atStop: atStop, time: time)
        let fill: Double = face.far ? 0 : ring.progress
        let color: Color = ring.tone == .now ? DS.warning : ring.tone == .soon ? DS.accentText : DS.secondary
        let small: Bool = size < 150
        let line: CGFloat = small ? 10 : 12
        let inset: CGFloat = size * 11 / 170
        let ease: Animation = .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.6)
        return ZStack {
            Circle().stroke(DS.surface3, lineWidth: line).padding(inset)
            Circle().trim(from: 0, to: fill)
                .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(inset)
                .animation(reduce ? nil : ease, value: fill)
                .animation(reduce ? nil : .easeInOut(duration: 0.3), value: ring.tone)
            VStack(spacing: 0) {
                if let top = face.top {
                    Text(top).font(.system(size: wordSize)).foregroundStyle(DS.secondary).lineLimit(1).minimumScaleFactor(0.7)
                }
                // the number keeps the ring's size at any text size (the words around it say the rest)
                // (0.54.17) the medium dock's smaller ring: the number with it (40 at the large-text ring, as before)
                // (0.54.18, field: "5:41" ran into the stroke) "1 h 20" and "05:39" scale down to the width inside it
                Text(face.number).font(.system(size: small ? min(40, size * 0.33) : 54, weight: .heavy)).monospacedDigit().foregroundStyle(DS.text)
                    .lineLimit(1).minimumScaleFactor(0.35).allowsTightening(true)
                if !face.unit.isEmpty {
                    Text(face.unit).font(.system(size: wordSize)).foregroundStyle(DS.secondary).lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            // the width inside the stroke, a little less for its curve
            .frame(maxWidth: max(20, (size - 2 * (inset + line)) * 0.86))
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(DockLine.ringSpoken(minutes, atStop: atStop, time: time))
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// (0.54.23) The chosen trip page is up all the way: the root draws no notice banner over it (`ChosenTrip.noticeSpot`).
@MainActor
final class ChosenPageUp: ObservableObject {
    static let shared = ChosenPageUp()
    @Published var up = false
}
