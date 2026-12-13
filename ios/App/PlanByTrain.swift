import CoreLocation
import SwiftUI

// (0.47.0, overhaul 3.1) Plan by train time in one level. It was Plan › More ways › Friend's train › Planned trips ›
// a form with three modes › Done › back, and the trip came back only with the reminder. Now: Plan › When › By train
// lists the day's trains; a tap plans the trip around that train (`Planner.set`, as before, its watch and keys the
// same) and docks it at the bottom like every trip. One for later waits there as Picked (`DockPlanned`), and becomes
// Fastest trip made small when it's time to watch for it (`HomeActions.autoGo`). The rules: `ByTrain`.

/// The day's trains between the home's station and the school's (on the corridor the two hubs and Breda), as the
/// planner asks for them.
@MainActor
final class ByTrainModel: ObservableObject {
    /// One per train, soonest first: the train's own trip (from the station, to the station).
    @Published private(set) var rows: [DoorTrip] = []
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    private var all: [DoorTrip] = []
    private var asked: String = ""
    private var round = 0
    private var cap = 10

    /// The stations: on the corridor its two hubs and Breda; off it the ones nearest Home and School (as `Planner`).
    static var stations: (hubs: [Place], far: Place)? {
        if RoleSnapshot.corridor != nil { return ([.eindhoven, .denBosch], .breda) }
        if let s = TrainTime.stations { return ([s.home], s.school) }
        return nil
    }

    static func dayStart(_ day: Int, now: Date = Date()) -> Date {
        let c = Calendar.current
        return c.date(byAdding: .day, value: day, to: c.startOfDay(for: now)) ?? now
    }

    /// The trains for `out` (to school) on `day` (0 today, 1 tomorrow); `more`: the next few after the last one.
    func load(out: Bool, day: Int, more: Bool = false) async {
        let key: String = "\(out)|\(day)"
        if !more && key == asked && !rows.isEmpty { return }
        guard let st = Self.stations else {
            rows = []; error = "There’s no train station near both your home and \(RoleWords.current.school)."
            return
        }
        if !more || key != asked { all = []; rows = []; cap = 10 }
        asked = key
        round += 1
        let mine = round
        let now = Date()
        let start: Date = Self.dayStart(day, now: now)
        let end: Date = Self.dayStart(day + 1, now: now)
        let at: Date
        if more, let last = rows.last { at = last.first.departure.addingTimeInterval(60); cap += 8 }
        else { at = Date(timeIntervalSince1970: ByTrain.askAt(day: day, now: now.timeIntervalSince1970, dayStart: start.timeIntervalSince1970)) }
        loading = true; error = nil
        let far: Place = st.far
        let jobs: [@Sendable () async -> [DoorTrip]] = st.hubs.map { hub in
            { @Sendable in
                if out { return await Transit.plan(from: hub, to: far, modes: "RAIL", at: at, count: 8, maxTransfers: 1) }
                return await Transit.plan(from: far, to: hub, modes: "RAIL", at: at, count: 8, maxTransfers: 1)
            }
        }
        let found: [DoorTrip] = await Progressive.all(jobs).flatMap { $0 }
        guard mine == round else { return }
        loading = false
        all += found
        let trains: [ByTrain.Train] = all.map(Self.train)
        let keep: [ByTrain.Train] = ByTrain.rows(trains, out: out, now: Date().timeIntervalSince1970, from: start.timeIntervalSince1970,
                                                 to: end.timeIntervalSince1970, max: cap)
        let sorted: [DoorTrip] = all.sorted { ($0.first.departure, $0.last.arrival) < ($1.first.departure, $1.last.arrival) }
        var byId: [String: DoorTrip] = [:]
        for t in sorted where byId[t.first.tripId] == nil { byId[t.first.tripId] = t }
        rows = keep.compactMap { byId[$0.id] }
        if rows.isEmpty {
            error = found.isEmpty ? (Transit.trouble.recent() ?? "No trains found for that day. Try again in a moment.")
                                  : "No more trains that day."
        }
    }

    nonisolated static func train(_ t: DoorTrip) -> ByTrain.Train {
        ByTrain.Train(id: t.first.tripId, line: t.first.line, dep: t.first.departure.timeIntervalSince1970, arr: t.last.arrival.timeIntervalSince1970)
    }
}

/// The planned trip that waits in the dock, and the one to dock as soon as the planner has its buses.
@MainActor
final class PlannedDockStore: ObservableObject {
    static let shared = PlannedDockStore()
    /// Taken from the train list: dock it once the planner has found its buses (`dockIfReady`).
    @Published var pending: String?
    /// Taken off the dock with × (the plan itself stays, under Plan › More ways › Planned trips).
    @Published private(set) var hidden: String? = UserDefaults.standard.string(forKey: "dock.hiddenPlan")

    func hide(_ key: String) {
        hidden = key
        UserDefaults.standard.set(key, forKey: "dock.hiddenPlan")
    }

    /// In the dock again (it was taken off, or it's a new plan).
    func show(_ key: String) {
        guard hidden == key else { return }
        hidden = nil
        UserDefaults.standard.removeObject(forKey: "dock.hiddenPlan")
    }

    func isHidden(_ key: String) -> Bool { hidden == key || GoStore.closedPlan(key) }

    /// What the dock shows for a plan: its key, where to, its trip once the planner has it, and the plan.
    struct Item: Equatable {
        let key: String
        let out: Bool
        let door: DoorTrip?
        let plan: PlannedTrip
        let byTrain: Bool
        var departure: Date { door?.first.departure ?? plan.when ?? .distantFuture }
    }

    /// The planned trip in the dock: a train's time or a Be there by, the sooner one, while it shows (`ByTrain.shows`).
    func item(_ planner: Planner, now: Date = Date()) -> Item? {
        var items: [Item] = []
        if let t = planner.trip {
            let door: DoorTrip? = planner.options.isEmpty ? nil : planner.chosen?.door
            items.append(Item(key: GoStore.trainKey(t), out: t.out, door: door, plan: t, byTrain: true))
        }
        if let a = planner.arrive {
            items.append(Item(key: GoStore.arriveKey(a), out: a.out, door: planner.arriveChosen, plan: a, byTrain: false))
        }
        return items.filter { ByTrain.shows(departure: $0.departure.timeIntervalSince1970, now: now.timeIntervalSince1970, hidden: isHidden($0.key)) }
            .min { $0.departure < $1.departure }
    }

    /// A train you took from the list: once the planner has its buses, it docks (watched now when it leaves within
    /// Fastest trip's three hours, `TripDock.canDock`; else it waits in the dock as Picked).
    func dockIfReady(planner: Planner, go: GoStore, trip: TripManager) {
        guard let p = pending, let t = planner.trip, GoStore.trainKey(t) == p else { return }
        guard !planner.options.isEmpty, let door = planner.chosen?.door else { return }
        pending = nil
        guard trip.phase == .idle, !go.isOpen else { return }
        // (travel S6a, plan-9, INV-22) one By train handoff with the door trip's key: GoStore docks it (`syncDock`, how
        // `.byTrain`) when it can watch it now; a train later than that waits in the dock as Picked and the core keeps it
        // as planned (more than 3 h ahead). Riding, or another trip watched: no handoff (the watched trip stays docked).
        let now = Date()
        let dep: Double = door.first.departure.timeIntervalSince1970
        guard TripDock.canDock(departure: dep, now: now.timeIntervalSince1970) else {
            if dep > now.timeIntervalSince1970 {
                TravelHost.shared.send(.user(TC.UserIn(t: now.timeIntervalSince1970, byTrain: door.tripIn, tz: TravelHost.tz(now))))
            }
            return
        }
        let dir: Direction = t.out ? .toSchool : .home
        if trip.direction != dir { trip.pick(dir) }
        withAnimation(.easeInOut(duration: 0.35)) {
            go.open(to: t.out ? .school : .home, from: trip.lastFix, planKey: p, seed: [door], chosen: door, docked: true, how: .byTrain)
        }
    }

    /// A tap on a train in the list: the plan is made on it (as Planner always made it) and it goes to the dock.
    /// Returns why not, if the time doesn't work.
    func take(_ t: DoorTrip, out: Bool, day: Int, planner: Planner) -> String? {
        let ref: Date = out ? t.last.scheduledArrival : t.first.scheduledDeparture
        // (travel S5, plan-9, INV-22) the tapped train by its TripKey (the planner made it on the train nearest the
        // minute: another station's train arriving the same minute could take its place)
        // (travel S6a) the core is told once, with the door trip, when it docks (`dockIfReady`)
        if let e = planner.set(out: out, time: ref, tomorrow: day == 1, key: t.key) { return e }
        guard let p = planner.trip else { return nil }
        let key: String = GoStore.trainKey(p)
        show(key)
        if UserDefaults.standard.string(forKey: "go.closedPlan") == key { UserDefaults.standard.removeObject(forKey: "go.closedPlan") }
        pending = key
        return nil
    }

    /// "tomorrow", "Thursday 3 Dec"; nil today.
    static func dayWord(_ d: Date) -> String? {
        let c = Calendar.current
        if c.isDateInToday(d) { return nil }
        if c.isDateInTomorrow(d) { return "tomorrow" }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.dateFormat = "EEEE d MMM"
        return f.string(from: d)
    }
}

/// Plan's list of the day's trains: tap one and it's your trip, docked.
struct ByTrainCard: View {
    let out: Bool
    let day: Int
    let take: (DoorTrip) -> Void
    @EnvironmentObject var planner: Planner
    @StateObject private var model = ByTrainModel()
    @State private var friend: RideWithChoice? = RideWithChoice.load()
    @ScaledMetric(relativeTo: .body) private var listHeight: CGFloat = 300
    @Environment(\.dynamicTypeSize) private var typeSize

    private var far: String { ByTrainModel.stations?.far.short ?? TrainTime.words.station }
    private var dayText: String { day == 0 ? "today" : "tomorrow" }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.s8) {
            Text(ByTrain.title(out: out, far: far, day: dayText)).font(DS.headline).foregroundStyle(DS.text)
                .accessibilityAddTraits(.isHeader)
            if model.rows.isEmpty && model.loading {
                DSSkeletonRow(); DSSkeletonRow(); DSSkeletonRow()
            } else if model.rows.isEmpty, let e = model.error {
                DSNote(icon: "exclamationmark.triangle.fill", text: e)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(model.rows.enumerated()), id: \.element.id) { i, t in
                            if i > 0 { Divider().overlay(DS.divider) }
                            row(t)
                        }
                        if model.loading {
                            ProgressView().frame(maxWidth: .infinity, minHeight: DS.hit)
                        } else if model.error == nil {
                            Button { Task { await model.load(out: out, day: day, more: true) } } label: {
                                Text("Later trains").font(DS.subStrong).foregroundStyle(DS.accentText)
                                    .frame(maxWidth: .infinity, minHeight: DS.hit).contentShape(Rectangle())
                            }
                            .buttonStyle(DSPressStyle())
                        }
                    }
                }
                .frame(minHeight: min(listHeight, 260), maxHeight: listHeight)
                .scrollBounceBehavior(.basedOnSize)
            }
            // (big text: the trains get the room)
            if !typeSize.isAccessibilitySize {
                Text(out ? "Tap the train you want to be on: the buses are planned around it." : "Tap the train you want to be on: the bus after it is planned too.")
                    .font(DS.footnote).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard(radius: DS.cardRadiusSmall, padding: 14)
        .task(id: "\(out)|\(day)") { await model.load(out: out, day: day) }
    }

    private func friendName(_ t: DoorTrip) -> String? {
        guard let c = friend, c.matches(tripId: t.first.tripId, line: t.first.line, dep: t.first.departure) else { return nil }
        return c.name
    }

    /// The train you planned already (the same day, way and time).
    private func planned(_ t: DoorTrip) -> Bool {
        guard let p = planner.trip, p.out == out else { return false }
        let ref: Date = out ? t.last.scheduledArrival : t.first.scheduledDeparture
        return p.date == Fmt.ymd.string(from: ref) && p.time == Fmt.hhmm(ref)
    }

    private func row(_ t: DoorTrip) -> some View {
        let f: Ride = t.first
        let line: String = Transit.trainLabel(f.line)
        let from: String = Fmt.place(f.fromStop), to: String = Fmt.place(t.last.toStop)
        let who: String? = friendName(t)
        let mine: Bool = planned(t)
        return Button { take(t) } label: {
            HStack(spacing: DS.s12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Fmt.hhmm(f.departure)) → \(Fmt.hhmm(t.last.arrival))").font(DS.bodyStrong).monospacedDigit().foregroundStyle(DS.text)
                    Text("\(from) → \(to)").font(DS.footnote).foregroundStyle(DS.secondary).lineLimit(2)
                }
                Spacer(minLength: DS.s4)
                if mine {
                    tag("Planned")
                } else if let who {
                    tag("\(who)’s")
                }
                DSLinePill(line: line, train: true)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(DS.secondary)
            }
            .frame(minHeight: 52).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ByTrain.a11y(line: line, dep: Fmt.hhmm(f.departure), from: from, arr: Fmt.hhmm(t.last.arrival), to: to, friend: who)
                            + (mine ? ", planned" : ""))
        .accessibilityHint("Takes this trip: it waits at the bottom")
        .accessibilityAddTraits(.isButton)
    }

    private func tag(_ s: String) -> some View {
        Text(s).font(DS.footnoteStrong).foregroundStyle(DS.accentSoftText).lineLimit(1).fixedSize()
            .padding(.horizontal, DS.s8).padding(.vertical, 3)
            .background(DS.accentSoft, in: Capsule())
    }
}

/// (0.47.0) A trip planned for later in the dock, Picked: its leave and arrive times, its lines, "Leave at 06:31 ·
/// tomorrow". A tap opens the planned trip; × takes it off the dock (the plan and its reminder stay). It turns into
/// Fastest trip made small when it's time to watch for it (`HomeActions.autoGo`).
struct DockPlanned: View {
    let open: () -> Void
    let now: Date
    @EnvironmentObject var planner: Planner
    @ObservedObject private var store = PlannedDockStore.shared

    var body: some View {
        if let it = store.item(planner, now: now) {
            DS.Dock(clearLabel: "Take it off the dock. The plan stays under Planned trips.", onClear: {
                withAnimation(.easeInOut(duration: 0.35)) { store.hide(it.key) }
            }) {
                Button(action: open) { main(it) }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens the planned trip")
            } control: {
                EmptyView()
            } extra: {
                EmptyView()
            }
        }
    }

    @ViewBuilder private func main(_ it: PlannedDockStore.Item) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if let t = it.door {
                Text("\(Fmt.hhmm(t.first.departure)) → \(Fmt.hhmm(t.end))").font(DS.bodyStrong).monospacedDigit()
                    .foregroundStyle(DS.text).lineLimit(1).minimumScaleFactor(0.8)
                PickLines(trip: t)
                Text(ByTrain.status(leave: t.start.timeIntervalSince1970, now: now.timeIntervalSince1970, time: Fmt.hhmm(t.start),
                                    day: PlannedDockStore.dayWord(t.start)))
                    .font(DS.footnoteStrong).monospacedDigit().foregroundStyle(DS.accentText)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(heading(it)).font(DS.bodyStrong).monospacedDigit().foregroundStyle(DS.text).lineLimit(2)
                HStack(spacing: 8) {
                    if (it.byTrain ? planner.error : planner.arriveError) == nil { ProgressView().controlSize(.small) }
                    Text((it.byTrain ? planner.error : planner.arriveError) ?? "Planning the buses…")
                        .font(DS.footnote).foregroundStyle(DS.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(minHeight: DS.hit)
        .contentShape(Rectangle())
    }

    /// Before the buses are in: "Tomorrow · train at Breda 07:58", "Today · BUas by 09:00".
    private func heading(_ it: PlannedDockStore.Item) -> String {
        let p: PlannedTrip = it.plan
        if it.byTrain { return "\(p.dayLabel) · \(TrainTime.words.arriveLeave(out: p.out)) \(p.time)" }
        let w = RoleWords.current
        return "\(p.dayLabel) · \(p.out ? w.school : w.homeName) \(p.leaving ? "leave" : "by") \(p.time)"
    }
}
