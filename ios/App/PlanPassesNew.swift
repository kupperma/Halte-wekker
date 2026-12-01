import SwiftUI

// Plan › More ways › Be there by and Friend's train, when one is planned (0.21): the planned trips in the new look. The
// same as `PlannedTripsSheet`, `ArrivePass` and `PlannedPass` (the old look keeps those, as boarding passes), over the
// same `Planner`, in the phone's light or dark. Changing a plan opens `PlanSheet` in the new look. (0.47.0) Opened
// from the planned trip's dock; Take this trip docks it, nothing here starts the ride at home.

/// Your Be there by plan and your friend's train: view, change, remove, start. (0.43) Who to ride with comes first:
/// tap a friend and the trip is planned around the train they sent you, in one go.
struct PlannedTripsSheetNew: View {
    @EnvironmentObject var planner: Planner
    @EnvironmentObject var trip: TripManager
    @EnvironmentObject var goStore: GoStore
    @EnvironmentObject var near: NearMe
    @Environment(\.dismiss) private var dismiss
    @State private var editing: Bool?            // true: Be there by, false: friend's train
    @State private var choice: RideWithChoice? = RideWithChoice.load()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.s16) {
                    if TrainTime.available {      // (off the corridor: a station near both Home and School, 0.24)
                        RideWithRow(choice: $choice, byTime: { editing = false }, close: { dismiss() })
                    }
                    if planner.trip != nil {
                        // (0.47.0) its main button docks it (watched now, or waiting as Picked); nothing here starts the
                        // ride at home any more
                        PlannedPassNew(friend: friendName, edit: { editing = false }, later: { later(planner.trip.map { GoStore.trainKey($0) }) },
                                       dock: { door in dockTrain(door) })
                    }
                    if planner.arrive != nil {
                        ArrivePassNew(edit: { editing = true }, go: {
                            // (0.47.0) watched now when it leaves within Fastest trip's three hours; else it waits in the
                            // dock as Picked and is watched from 20 minutes before (as it opened by itself before)
                            let soon: Bool = planner.arriveChosen.map {
                                TripDock.canDock(departure: $0.first.departure.timeIntervalSince1970, now: Date().timeIntervalSince1970)
                            } ?? false
                            guard soon else { later(planner.arrive.map { GoStore.arriveKey($0) }); return }
                            dismiss()
                            HomeActions.openPlanGo(school: false, trip: trip, planner: planner, goStore: goStore, near: near, docked: true)
                        })
                    } else {
                        DSQuietButton(title: "Be there by, or leave at…", icon: "flag.checkered", full: true) { editing = true }
                    }
                }
                .padding(.horizontal, DS.s16).padding(.top, DS.s8).padding(.bottom, DS.s24)
            }
            .background(DS.page.ignoresSafeArea())
            .navigationTitle("Planned trips")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(DS.accentText)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .onAppear { pickFriendsTrain() }
        .onChange(of: planner.options.map(\.id)) { _, _ in pickFriendsTrain() }
        .sheet(isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) { PlanSheet(byArrival: editing ?? true, newLook: true) }
    }

    /// (0.47.0) A trip for later: in the dock again (if it was taken off it), and back where you were.
    private func later(_ key: String?) {
        if let key { PlannedDockStore.shared.show(key) }
        dismiss()
    }

    /// (0.43.5) Go on the train's-time trip: docked at the bottom of the home (Plan and this sheet go), watched till
    /// you're on board, the ride from there.
    private func dockTrain(_ door: DoorTrip) {
        guard trip.phase == .idle, let t = planner.trip else { return }
        if trip.direction != (t.out ? .toSchool : .home) { trip.pick(t.out ? .toSchool : .home) }
        dismiss()
        withAnimation(.easeInOut(duration: 0.35)) {
            goStore.open(to: t.out ? .school : .home, from: near.position, planKey: GoStore.trainKey(t), seed: [door], chosen: door, docked: true)
        }
    }

    /// The friend's name, while the planned train is still theirs.
    private var friendName: String? {
        guard let c = choice, let op = planner.chosen else { return nil }
        let f = op.train.first
        return c.matches(tripId: f.tripId, line: f.line, dep: f.departure) ? c.name : nil
    }

    /// With a few trains to pick from, start on the friend's.
    private func pickFriendsTrain() {
        guard let c = choice else { return }
        if let i = planner.options.firstIndex(where: { c.matches(tripId: $0.train.first.tripId, line: $0.train.first.line, dep: $0.train.first.departure) }),
           i != planner.pick {
            planner.pick = i
        }
    }
}

/// A row of choices that scrolls sideways (the other trains, the earlier ways): only as tall as itself.
private struct PlanChoices<Item, Choice: View>: View {
    let items: [Item]
    let picked: Int
    let pick: (Int) -> Void
    @ViewBuilder let label: (Int, Item) -> Choice
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DS.s8) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, x in
                    Button { pick(i) } label: {
                        label(i, x)
                            .foregroundStyle(i == picked ? DS.onAccent : DS.text)
                            .padding(.horizontal, DS.s12).padding(.vertical, 6)
                            .frame(minHeight: DS.hit)
                            .background(i == picked ? DS.accent : DS.surface3, in: RoundedRectangle(cornerRadius: DS.fieldRadius, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: DS.fieldRadius, style: .continuous))
                    }
                    .buttonStyle(DSPressStyle())
                    .accessibilityAddTraits(i == picked ? .isSelected : [])
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Be there by a time: when to leave, how much time you have to spare, the trip as a line, the other ways that also
/// get you there in time (leaving earlier), and hands-free or the alarm for it.
struct ArrivePassNew: View {
    @EnvironmentObject var planner: Planner
    let edit: () -> Void
    var go: () -> Void = {}
    @ScaledMetric(relativeTo: .largeTitle) private var big: CGFloat = 34

    var body: some View {
        if let a = planner.arrive {
            let w = RoleWords.current, dest = a.out ? w.school : w.homeName
            VStack(alignment: .leading, spacing: DS.s12) {
                HStack(alignment: .top, spacing: DS.s8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(a.leaving ? "Leave at" : "Be there by") · \(a.dayLabel)").font(DS.footnoteStrong).foregroundStyle(DS.accentText)
                        Text(a.leaving ? "\(a.out ? "To \(w.school)" : "Home") · leave \(a.time)" : "\(dest) by \(a.time)")
                            .font(DS.title).monospacedDigit().foregroundStyle(DS.text).fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 4)
                    changeButton(edit)
                }
                if let t = planner.arriveChosen, let T = a.when {
                    let spare = Fmt.mins(T.timeIntervalSince(t.end))
                    HStack(alignment: .lastTextBaseline) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(a.leaving ? "Leave at" : "Leave by").font(DS.footnote).foregroundStyle(DS.secondary)
                            Text(Fmt.hhmm(t.start)).font(DS.hero(min(big, 56))).monospacedDigit().foregroundStyle(DS.text)
                        }
                        .accessibilityElement(children: .combine)
                        Spacer()
                        VStack(alignment: .trailing, spacing: 0) {
                            Text("There at").font(DS.footnote).foregroundStyle(DS.secondary)
                            Text(Fmt.hhmm(t.end)).font(DS.bigNumber).monospacedDigit().foregroundStyle(DS.text)
                            if a.leaving {
                                Text(Fmt.rideText(t.end.timeIntervalSince(t.start) / 60)).font(DS.footnoteStrong).monospacedDigit().foregroundStyle(DS.secondary)
                            } else {
                                Text(spare == 0 ? "just in time" : "\(spare) min to spare").font(DS.footnoteStrong).monospacedDigit()
                                    .foregroundStyle(spare < 3 ? DS.warning : DS.accentText)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if planner.arriveOptions.count > 1 {
                        // the best one first; the others leave earlier (more time to spare)
                        PlanChoices(items: planner.arriveOptions, picked: planner.arrivePick,
                                    pick: { i in withAnimation(DS.quick) { planner.arrivePick = i } }) { i, o in
                            VStack(spacing: 0) {
                                Text(Fmt.hhmm(o.first.departure)).font(DS.subStrong).monospacedDigit()
                                Text(i == 0 ? "best" : a.leaving ? "there \(Fmt.hhmm(o.end))" : "\(Fmt.mins(T.timeIntervalSince(o.end))) spare")
                                    .font(DS.footnote).monospacedDigit().opacity(0.9)
                            }
                        }
                    }
                    Divider().overlay(DS.divider)
                    TripLine(trip: t, others: planner.arriveOptions.filter { $0.id != t.id }, dest: dest, newLook: true)
                    VStack(spacing: DS.s8) {
                        DSPrimaryButton(title: "Take this trip", icon: "bolt.fill", action: go)
                        // (0.27) to a friend or a group: "Thursday: be at BUas by 09:00, this way"
                        SendTripButton(make: { TripCards.card(t, to: a.out ? Place.school : Place.home, by: a.leaving ? nil : a.when) })
                    }
                    Text("Hands-free shows the walk and the bus, tells you if it changes, and starts the ride by itself once you’re on. It also opens by itself when you open the app around the time to leave.")
                        .font(DS.footnote).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
                    Text(a.leaving ? "Gets you there the soonest when you head off at \(a.time), with changes you’ll make. A reminder comes ten minutes before you have to leave."
                                   : "Leaves the latest and still gets you there in time. A reminder comes ten minutes before you have to leave.")
                        .font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
                } else if let e = planner.arriveError {
                    DSNote(icon: "exclamationmark.triangle.fill", text: e)
                } else {
                    HStack(spacing: DS.s8) { ProgressView(); Text("Finding the best trip…").font(DS.sub).foregroundStyle(DS.secondary) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsCard()
        }
    }
}

/// "Change", on a planned trip's card.
private func changeButton(_ edit: @escaping () -> Void) -> some View {
    Button(action: edit) {
        Text("Change").font(DS.subStrong).foregroundStyle(DS.accentText)
            .padding(.horizontal, DS.s12).frame(minHeight: DS.hit)
            .background(DS.surface3, in: Capsule())
            .contentShape(Capsule())
    }
    .buttonStyle(DSPressStyle())
}

/// Your planned trip with your friend, at a glance (0.43): the first bus big, when you're there, how long it takes
/// and how many changes; the rides as a strip; each ride as a row that folds open; the alarm and Send.
struct PlannedPassNew: View {
    @EnvironmentObject var planner: Planner
    @EnvironmentObject var ns: NSStore
    @EnvironmentObject var watch: WatchStore
    /// The friend whose train it is ("With Sam"), when you picked them under Ride with.
    var friend: String? = nil
    let edit: () -> Void
    /// (0.47.0) Take this trip on one for later: it waits in the dock as Picked.
    var later: () -> Void = {}
    /// (0.43.5) Go: the trip docks at the bottom of the home and is watched till you're on board (`TripDock`).
    var dock: ((DoorTrip) -> Void)? = nil
    @State private var open: Set<Int> = []
    @ScaledMetric(relativeTo: .largeTitle) private var big: CGFloat = 52

    var body: some View {
        if let t = planner.trip {
            let w = TrainTime.words
            VStack(alignment: .leading, spacing: DS.s12) {
                if let op = planner.chosen {
                    glance(op, t, w)
                } else {
                    VStack(alignment: .leading, spacing: DS.s12) {
                        header(t, w)
                        Text(planner.error ?? "Finding your train and buses…").font(DS.sub).foregroundStyle(DS.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .dsCard()
                }
                if let u = planner.updated {
                    let watched = planner.chosen.map { watch.isWatched($0.train.first, from: $0.from) } ?? false
                    Text("Updated at \(Fmt.hhmm(u)).\((t.when?.timeIntervalSinceNow ?? 0) > 4 * 3600 ? " Live delays show up a few hours before." : "")\(watched ? " You get an alarm if this train changes platform or is cancelled." : "")")
                        .font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, DS.s4)
                }
            }
        }
    }

    /// "Sam’s train · Tomorrow" and Change.
    private func header(_ t: PlannedTrip, _ w: TrainTimeWords) -> some View {
        HStack(alignment: .center, spacing: DS.s8) {
            Text("\(friend.map { "\($0)’s train" } ?? w.title) · \(t.dayLabel)").font(DS.footnoteStrong).foregroundStyle(DS.accentText)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            changeButton(edit)
        }
    }

    @ViewBuilder
    private func glance(_ op: PlanOption, _ t: PlannedTrip, _ w: TrainTimeWords) -> some View {
        let info = ns.rail(op.train.first)
        let built = PlannedPass.build(op, out: t.out, info: info, extra: AnyView(TrainSizeRow(info: info)), w: w)
        let door = op.door
        let first = door.first
        let school = RoleWords.current.school
        let endName = op.busOut != nil ? (t.out ? school : "Home") : op.to.short
        let endLabel = op.busOut != nil && !t.out ? "Home" : "At \(endName)"
        VStack(alignment: .leading, spacing: DS.s4) {
            header(t, w).padding(.bottom, DS.s4)
            Text("First up").font(DS.footnoteStrong).foregroundStyle(DS.secondary)
            HStack(alignment: .firstTextBaseline, spacing: DS.s12) {
                Text(Fmt.hhmm(first.departure)).font(DS.hero(min(big, 72))).monospacedDigit().foregroundStyle(DS.text)
                    .lineLimit(1).minimumScaleFactor(0.6)
                DSLinePill(line: first.line, train: first.isTrain)
            }
            .accessibilityElement(children: .combine)
            Text(Self.startWords(first)).font(DS.callout).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
            Divider().overlay(DS.divider).padding(.vertical, DS.s8)
            HStack(alignment: .top) {
                stat(endLabel, Fmt.hhmm(door.end), accent: true)
                Spacer(minLength: DS.s8)
                stat("Travel time", Fmt.rideText(door.end.timeIntervalSince(first.departure) / 60))
                Spacer(minLength: DS.s8)
                stat("Changes", "\(max(0, door.rides.count - 1))")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
        if planner.options.count > 1 {
            PlanChoices(items: planner.options, picked: planner.pick, pick: { planner.pick = $0 }) { _, x in
                Text("\(x.train.first.name.isEmpty ? "Train" : x.train.first.name) \(Fmt.hhmm(x.train.first.departure)) \(t.out ? "from \(x.from.short)" : "to \(x.to.short)")")
                    .font(DS.subStrong).monospacedDigit().lineLimit(1)
            }
        }
        if planner.inexact {
            DSNote(icon: "exclamationmark.triangle.fill", text: w.inexact(out: t.out, time: t.time))
        }
        strip(door, friendTrip: op.train.first.tripId, endName: endName)
        VStack(spacing: DS.s8) {
            ForEach(Array(built.legs.enumerated()), id: \.offset) { i, l in
                LegCard(leg: l, with: l.tag != nil ? friend : nil, tagText: w.tag, open: open.contains(i)) {
                    withAnimation(DS.quick) { if open.contains(i) { open.remove(i) } else { open.insert(i) } }
                }
            }
        }
        let notes = [op.busInAlt.map { "Earlier bus: \($0.first.line) at \(Fmt.hhmm($0.first.departure))" },
                     op.busOutAlt.map { "Next one: \($0.first.line) at \(Fmt.hhmm($0.first.departure))" }].compactMap { $0 }
        VStack(alignment: .leading, spacing: 4) {
            if !notes.isEmpty {
                Text("Miss one? " + notes.joined(separator: " · "))
                    .font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if watch.isWatched(op.train.first, from: op.from) {
                Label("Watching \(op.train.first.line)", systemImage: "bell.fill").font(DS.footnoteStrong).foregroundStyle(DS.accentText)
            }
        }
        .padding(.horizontal, DS.s4)
        VStack(spacing: DS.s8) {
            let door: DoorTrip = op.door
            let dockable: Bool = dock != nil && TripDock.canDock(departure: door.first.departure.timeIntervalSince1970, now: Date().timeIntervalSince1970)
            if dockable, let dock {
                DSPrimaryButton(title: PlanPick.goTitle(time: Fmt.hhmm(door.first.departure), stop: Fmt.place(door.last.toStop)),
                                icon: door.first.isTrain ? "tram.fill" : "bus.fill", lines: 2) { dock(door) }
                    .accessibilityHint(PlanPick.goHint(stop: Fmt.place(door.last.toStop)))
            } else {
                // (0.47.0) for later: it waits in the dock and is watched from 20 minutes before you leave
                DSPrimaryButton(title: "Take this trip", icon: "bolt.fill") { later() }
                    .accessibilityHint("It waits at the bottom till it’s time to go")
            }
            // (0.27) to a friend or a group; (0.43) or as a link for anyone
            SendTripButton(make: { TripCards.card(op.door, to: t.out ? Place.school : Place.home) })
        }
    }

    /// "Bus from Veghel, Busstation, platform C".
    static func startWords(_ r: Ride) -> String {
        let p = (r.platform ?? r.plannedPlatform).flatMap { $0.isEmpty ? nil : ", platform \($0)" } ?? ""
        return "\(r.isTrain ? "Train" : "Bus") from \(Fmt.place(r.fromStop))\(p)"
    }

    private func stat(_ label: String, _ value: String, accent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(DS.footnote).foregroundStyle(DS.secondary).lineLimit(1)
            Text(value).font(DS.bigNumber).monospacedDigit().foregroundStyle(accent ? DS.accentText : DS.text)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .combine)
    }

    /// The rides as pills on a line, the friend's train with their initials, then where it ends.
    private func strip(_ door: DoorTrip, friendTrip: String, endName: String) -> some View {
        HStack(spacing: 6) {
            ForEach(Array(door.rides.enumerated()), id: \.offset) { i, r in
                if i > 0 { Capsule().fill(DS.divider).frame(height: 3).frame(maxWidth: .infinity) }
                HStack(spacing: 4) {
                    DSLinePill(line: r.line, train: r.isTrain)
                    if let friend, r.tripId == friendTrip { FriendAvatar(name: friend, id: friend, size: 18) }
                }
            }
            DottedLine(vertical: false).stroke(DS.divider, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [1, 6]))
                .frame(height: 3).frame(maxWidth: .infinity)
            Text(endName).font(DS.footnoteStrong).foregroundStyle(DS.accentText).lineLimit(1)
        }
        .padding(.horizontal, DS.s4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Route: " + door.rides.map { $0.isTrain ? "train \($0.line)" : "bus \($0.line)" }.joined(separator: ", ") + ", to \(endName)")
    }

    /// One ride: its time, line and where it goes, folded to one or two lines; open, everything about it.
    private struct LegCard: View {
        let leg: PassLeg
        /// The friend on this ride ("With Sam").
        let with: String?
        /// The train's tag: "Friend’s" (off the corridor "Your train").
        var tagText = "Friend’s"
        let open: Bool
        let toggle: () -> Void

        private var lines: [PassLine] { leg.lines.compactMap { $0 } }
        /// "BUS 306" → a bus pill "306"; "IC" → a train pill.
        private var pill: (line: String, train: Bool) {
            let b = leg.badge
            if b.uppercased().hasPrefix("BUS") {
                let l = b.dropFirst(3).trimmingCharacters(in: .whitespaces)
                return (l.isEmpty ? "Bus" : l, false)
            }
            return (b, true)
        }
        private var to: String { leg.to.prefix(1).uppercased() + leg.to.dropFirst() }

        var body: some View {
            let mine = leg.tag != nil
            let shape = RoundedRectangle(cornerRadius: DS.fieldRadius, style: .continuous)
            let summary = lines.prefix(2).map(\.text).joined(separator: " · ")
            VStack(alignment: .leading, spacing: DS.s8) {
                Button(action: toggle) {
                    HStack(alignment: .center, spacing: DS.s12) {
                        Text(leg.time).font(DS.bodyStrong).monospacedDigit().foregroundStyle(DS.text)
                            .frame(minWidth: 48, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                DSLinePill(line: pill.line, train: pill.train)
                                Text(to).font(DS.calloutStrong).foregroundStyle(DS.text).strikethrough(leg.gone).lineLimit(2)
                            }
                            if mine {
                                Text(with.map { "With \($0)" } ?? tagText).font(DS.footnoteStrong).foregroundStyle(DS.accentSoftText)
                            }
                            if leg.gone {
                                Text("Cancelled").font(DS.footnoteStrong).foregroundStyle(DS.warning)
                            } else if !summary.isEmpty {
                                Text(summary).font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary)
                                    .lineLimit(open ? nil : 2).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.down").font(.footnote.weight(.bold)).foregroundStyle(DS.secondary)
                            .rotationEffect(.degrees(open ? 180 : 0))
                    }
                    .frame(minHeight: DS.hit)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint(open ? "Folds this ride" : "Shows more about this ride")
                if open {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(lines.dropFirst(2)) { p in
                            Text(p.text).font(DS.footnote).monospacedDigit().foregroundStyle(p.warn ? DS.warning : DS.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let x = leg.extra { x }
                        if leg.grade != nil {
                            HStack(spacing: DS.s8) {
                                DSGrade(grade: leg.grade, size: 24)
                                Text("Speed rank: how this ride compares with the fastest seen").font(DS.footnote).foregroundStyle(DS.secondary)
                            }
                            .padding(.top, 2)
                        }
                    }
                    .padding(.leading, 60)
                    .transition(.opacity)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(mine ? DS.accentSoft : DS.surface, in: shape)
            .overlay { if mine { shape.strokeBorder(DS.accentText.opacity(0.35), lineWidth: 1) } }
        }
    }

    /// How long the train is and where 1st class stops, under the train's row.
    private struct TrainSizeRow: View {
        let info: RailInfo?
        var body: some View {
            if let s = info?.size {
                VStack(alignment: .leading, spacing: 4) {
                    Text(s.text).font(DS.footnote).monospacedDigit().foregroundStyle(s.warn ? DS.warning : DS.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let l = s.layout { ConsistView(layout: l, pal: .toBreda, newLook: true) }
                }
                .padding(.top, 2)
            }
        }
    }
}
