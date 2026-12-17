import CoreLocation
import SwiftUI

/// (0.53.0) Plan's trip results, concept S3 "Pan the chart like a camera". The home map behind it shows the picked
/// trip in its legs' colours (`PlanTripModel.routeLegs`); a see-through top with back, "To Home" and the window as a
/// chip (it opens Leave at / Arrive by); a glass card with a two-hour chart of the trips you pan like a camera (drag
/// left = later, it snaps to half hours); and the pick with "Take the 20:49" at the bottom. The rules are
/// `ResultsChart` (pure, docs/results-chart-vectors.json). It replaces the cards, Your pick, Other times and Send; the
/// planner, its pick (`SafePick`) and Take's dock are as before.
enum ResultsInk {
    static let glass = Color(hex: 0x1C1F23, alpha: 0.88)
    static let glassBottom = Color(hex: 0x1C1F23, alpha: 0.90)
    static let solid = Color(hex: 0x1C1F23)
    static let hairline = Color(hex: 0xECEEF0, alpha: 0.10)
    static let text = Color(hex: 0xECEEF0)
    static let secondary = Color(hex: 0xA3ABB3)
    static let off = Color(hex: 0x6B747E)
    static let band = Color(hex: 0x163A2C)          // the selected row, behind its bars
    static let best = Color(hex: 0x4CC792)          // the best trip's arrival and tag
    static let bestBorder = Color(hex: 0x12A070)
    static let warn = Color(hex: 0xFF8A5C)          // a tight change
    static let go = Color(hex: 0x0E7A55)            // the one green button
    static let bus = Color(hex: 0xE0632E)
    static let onBus = Color(hex: 0x14171A)
    static let train = Color(hex: HWTokens.train.fill)  // (0.54.22) every NS train NS blue (was indigo): 4.6:1 on the glass
    static let onTrain = Color(hex: HWTokens.train.text)
    static let chip = Color(hex: 0x24282D, alpha: 0.8)
    static let tickFull = Color(hex: 0x33383E)
    static let tickHalf = Color(hex: 0x2C3137)
    static let hatch = Color(hex: 0xECEEF0, alpha: 0.05)
    static let glow = Color(hex: 0xECEEF0, alpha: 0.12)
    static let skeleton = Color(hex: 0xECEEF0, alpha: 0.08)
    static func ride(_ mode: String) -> Color { mode == "train" ? train : bus }
    static func onRide(_ mode: String) -> Color { mode == "train" ? onTrain : onBus }
}

extension ResultsChart {
    /// A planner way as the chart sees it (its lines as on its chips; tight and via in Plan's own words).
    static func trip(_ t: DoorTrip) -> Trip {
        let legs: [Leg] = t.rides.map { r in
            Leg(kind: r.isTrain ? "train" : "bus", label: r.isTrain ? Transit.trainLabel(r.line) : r.line,
                depart: r.departure.timeIntervalSince1970, arrive: r.arrival.timeIntervalSince1970)
        }
        var c = Trip(id: t.id, start: t.start.timeIntervalSince1970, depart: t.first.departure.timeIntervalSince1970,
                     arrive: t.end.timeIntervalSince1970, legs: legs)
        let w: String? = OptionCard.changeWarning(t)
        c.tight = w != nil
        c.tightWords = w
        c.via = OptionCard.via(t)
        c.cancelled = t.first.cancelled
        return c
    }

    static func offset(_ t: Double) -> Int { TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: t)) }
}

/// The half-hour snap: the fling's projection (with Reduce Motion, where the finger let go), at most two hours from
/// where the drag began, on the nearest half hour, within the limits.
struct HalfHourSnap: ScrollTargetBehavior {
    let origin: Double
    let tickW: CGFloat
    let start: Double
    let lo: Double
    let hi: Double
    let reduceMotion: Bool
    let off: Int

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let pps: Double = Double(tickW) / ResultsChart.tick
        guard pps > 0 else { return }
        let proposed: Double = Double(target.rect.minX)
        // where the finger let go: UIKit's normal deceleration carries a fling v·r/(1−r)/1000 points (r = 0.998)
        let current: Double = proposed - Double(context.velocity.dx) * 0.499
        let t: Double = ResultsChart.settle(start: start, current: origin + current / pps, projected: origin + proposed / pps,
                                            min: lo, max: hi, reduceMotion: reduceMotion, off: off)
        target.rect.origin.x = CGFloat((t - origin) * pps)
    }
}

struct PlanResultsView: View {
    @ObservedObject var model: PlanTripModel
    let title: String
    let destName: String
    let home: Bool
    let whenText: String
    /// Take's words and what it does (nil: no Take here, e.g. not from where you are).
    let takeTitle: (DoorTrip) -> String?
    let take: (DoorTrip) -> Void
    let menu: [(String, () -> Void)]
    let onBack: () -> Void
    let onWhen: () -> Void
    /// A word under the chart (Remind me's "Planned…", a train taken).
    var note: String?
    /// (0.54.2) The empty card's "Use departures board" (nil: no start known to find a stop near).
    var onBoard: (() -> Void)? = nil
    /// (travel S8a review) A trip runs (TripManager's phase is not idle: on the way, the alarm, at a change): the 15 s
    /// clock still re-reads the stores, but asks the planner nothing, so a Plan left open never competes with the ride's
    /// own asks.
    var riding: Bool = false

    @EnvironmentObject var near: NearMe
    @Environment(\.scenePhase) private var scene
    /// (travel S8a) The rows' states, Take and the chart window come from the core's Plan frame (`frame.plan`).
    @ObservedObject private var travel: TravelHost = TravelHost.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    // (set at once, never 0: a window from 1970 would be a million half hours wide)
    @State private var startT: Double = Self.openStart()
    @State private var origin: Double = Self.openOrigin()
    @State private var start0: Double = Self.openStart()
    @State private var tickId: Int?
    @State private var liveX: CGFloat = 0
    @State private var now = Date()
    @State private var hourTicks = 0
    @State private var nowTicks = 0
    @State private var lastMid: Double?
    @State private var opened = false
    @State private var pulse = false
    /// (0.54.20) Later was tapped (or the chart pulled past its end) while the next page was on its way: it moves once
    /// the page is in.
    @State private var pendingLater = false

    private var solid: Bool { reduceTransparency || contrast == .increased }
    private var big: Bool { typeSize >= .accessibility1 }
    private var nowT: Double { now.timeIntervalSince1970 }
    private var off: Int { ResultsChart.offset(nowT) }
    private var all: [ResultsChart.Trip] { model.chartTrips.map(ResultsChart.trip) }
    /// (Berlin, 0.57.0) The Plan goes to or from a plainly German place (`Country.german`, by its position; "My location"
    /// by where you are), as Android has it.
    private var german: Bool {
        [model.from, model.to].contains { e in
            guard let e, let p = model.place(e, here: near.position) else { return false }
            return Country.german(id: "", lat: p.coordinate.latitude, lon: p.coordinate.longitude)
        }
    }
    /// (Berlin, 0.57.0) The longest track: five hours as before; a plan to or from Germany whose every trip takes longer
    /// (Utrecht to Berlin) gets room for them (`ResultsChart.cap`). Every Dutch plan keeps five hours.
    private func chartCap(_ trips: [ResultsChart.Trip]) -> Double {
        ResultsChart.cap(shortest: trips.map { $0.arrive - $0.start }.min(), german: german)
    }
    private var lo: Double { max(origin, ResultsChart.minStart(now: nowT, off: off)) }
    /// (the planner's own answers only: the other ways don't move where the next batch starts)
    /// (0.54.20) where the next page starts (`ResultsPaging.askFrom`: a page whose trips were all dropped moves it too)
    private var lastDep: Double? { model.pageFrom }
    /// (never before where it opened: a first answer of an hour's trips doesn't pull the window back)
    private var hi: Double { max(max(lo, start0), ResultsChart.maxStart(lastDepart: lastDep, now: nowT, off: off)) }
    /// (travel S8a, SPEC 4.14) The Plan frame's rows by id: each trip's state by Reach and the deadline (INV-33).
    private var planRows: [String: TC.PlanFrame.Row] {
        Dictionary((travel.frame.plan?.rows ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }
    /// (travel S8a) A trip can be taken only when the frame says so (open or may be late); not in the frame: not.
    private func canTake(_ t: ResultsChart.Trip) -> Bool { planRows[t.id]?.takeable ?? false }
    /// (travel S8a) A trip's state as the frame says it; not in the frame (yet): too late.
    private func rowState(_ t: ResultsChart.Trip) -> ResultsChart.Row {
        planRows[t.id].flatMap { ResultsChart.Row(rawValue: $0.state) } ?? .tooLate
    }
    /// (travel S8a, plan-5) The best over every row on the chart that can be taken now (the frame's), not over the first
    /// answer only. (S8a review) A row that may be late is the best only when no open one is there.
    private var bestId: String? {
        let rows: [String: TC.PlanFrame.Row] = planRows
        return ResultsChart.best(all, open: { rows[$0.id]?.takeable ?? false },
                                 sure: { rows[$0.id]?.state == TC.Plan.open }, fastest: model.suggested)
    }
    private var bestWord: String { ResultsChart.bestWord(dest: destName, home: home) }
    private var anchor: (Double?, Bool) {
        switch model.when {
        case .now: return (nil, false)
        case .leave(let d): return (d.timeIntervalSince1970, false)
        case .arrive(let d): return (d.timeIntervalSince1970, true)
        }
    }
    /// (travel S8a) The question's mode as the Plan frame says it.
    private var planMode: String { anchor.0 == nil ? "now" : (anchor.1 ? "arrive" : "leave") }

    /// The pick: the one you tapped while it can be caught, else the best.
    private var pickId: String? {
        let rows: [ResultsChart.Trip] = all
        if let p = model.pickedId, let t = rows.first(where: { $0.id == p }), canTake(t) { return p }
        return bestId
    }

    var body: some View {
        VStack(spacing: 0) {
            top
                .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .global).maxY }, action: { y in model.chromeTop = y })
            if big {
                bigList.padding(.top, 8)
                    .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .global).minY }, action: { y in model.chromeBottom = y })
            } else {
                Spacer(minLength: 8)
                chartCard
                    .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .global).minY }, action: { y in model.chromeBottom = y })
                Spacer(minLength: 8).frame(maxHeight: 24)      // the card low: the map above it is where the trip is (golden ratio: map 1.618 : chart 1)
            }
            if let n = note {
                Text(n).font(DS.footnote).foregroundStyle(ResultsInk.text).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12).background { glass(ResultsInk.glassBottom, radius: 16) }
                    .padding(.horizontal, DS.edge).padding(.bottom, 8)
            }
            bottom.padding(.horizontal, DS.edge).padding(.bottom, 8)
        }
        .environment(\.colorScheme, .dark)
        .onAppear(perform: open)
        .onChange(of: whenKey) { _, _ in opened = false; open() }
        // (travel S8a review) the clock runs only while the app is on screen (SwiftUI does not cancel a task when the
        // app goes to the background), and restarts when that or `riding` changes
        .task(id: refreshKey) {
            guard PlanRefresh.ticks(active: scene == .active) else { return }
            let ask: Bool = PlanRefresh.asks(riding: riding)
            now = Date()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard !Task.isCancelled else { return }
                now = Date()
                // (travel S8a, plan-5) the same clock re-reads the stores and asks again when `PlanRefresh.due`
                await model.refresh(here: near.position, ask: ask)
            }
        }
        // (travel S8a, plan-17) the chart window opens where the frame says: at the half hour at or before the earliest
        // row you can still take, so one whose door start is just before now's half hour has its row
        .onChange(of: windowKey) { _, _ in openAtFrameWindow() }
        .task(id: moreKey) {
            // (0.54.20) never again by itself after a page that didn't come (Later asks again), nor after the last one today
            guard let l = lastDep, ResultsChart.needsMore(start: startT, loadedUntil: l), !model.moreLoading,
                  !model.moreFailed, !model.moreEnd else { return }
            await model.loadMore(after: l, here: near.position)
        }
        // (0.54.20) a Later that waited for its page: on half an hour once it's in; nothing came, it stops waiting
        .onChange(of: "\(hi)|\(model.moreLoading)") { _, _ in
            guard pendingLater else { return }
            if ResultsPaging.stepAfterLoad(start: startT, hi: hi, pending: pendingLater) {
                pendingLater = false
                step(1)
            } else if !model.moreLoading {
                pendingLater = false
            }
        }
        // (0.54.20) the picked way on its roads (the extra lane, after the trips)
        .task(id: model.pickedId) { await model.loadShapes(model.pickedId) }
        .onChange(of: startT) { old, new in
            guard old != new else { return }
            let trips: [ResultsChart.Trip] = all
            let n: Int = ResultsChart.rows(trips, start: new, now: nowT, best: bestId, open: canTake, cap: chartCap(trips)).count
            AccessibilityNotification.Announcement(ResultsChart.announcement(start: new, count: n, off: off)).post()
        }
        .sensoryFeedback(.selection, trigger: hourTicks)
        .sensoryFeedback(.impact(flexibility: .rigid), trigger: nowTicks)
    }

    private var whenKey: String {
        let a = anchor
        return "\(a.0 ?? 0)|\(a.1)"
    }
    /// (travel S8a review) The refresh clock's key: on screen, and a trip on.
    private var refreshKey: String { "\(scene == .active)|\(riding)" }
    private var moreKey: String { "\(startT)|\(lastDep ?? 0)|\(model.moreLoading)|\(model.moreFailed)|\(model.moreEnd)" }

    /// (0.54.20) What Later does now (`ResultsPaging.later`).
    private var laterState: ResultsPaging.Later {
        ResultsPaging.later(start: startT, hi: hi, loading: model.moreLoading || model.loading, end: model.moreEnd, failed: model.moreFailed)
    }

    /// (0.54.20) Later: half an hour on; at the end, the next page (and on once it's in); nothing more today, nothing.
    private func later() {
        switch ResultsPaging.tap(laterState) {
        case .step: step(1)
        case .ask:
            pendingLater = true
            guard let l = lastDep else { return }
            Task { await model.loadMore(after: l, here: near.position, retry: true) }
        case .wait: pendingLater = true
        case .none: break
        }
    }

    /// (0.54.20) Later as a button: a small spinner while its page comes, grey only when there's nothing more today.
    private var laterButton: some View {
        let l: ResultsPaging.Later = laterState
        let on: Bool = ResultsPaging.laterOn(l)
        return Button(action: later) {
            HStack(spacing: 6) {
                Text(l == .loading ? "Later" : "Later \u{203A}").font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(on ? ResultsInk.text : ResultsInk.off)
                if l == .loading { ProgressView().controlSize(.mini).tint(ResultsInk.text) }
            }
            .padding(.horizontal, 8).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!on)
        .accessibilityLabel("Later")
        .accessibilityValue(l == .loading ? "Loading" : (l == .end ? ResultsPaging.hint(.end) : ""))
    }

    nonisolated private static func openOrigin() -> Double {
        let n: Double = Date().timeIntervalSince1970
        return ResultsChart.minStart(now: n, off: ResultsChart.offset(n))
    }
    nonisolated private static func openStart() -> Double {
        let n: Double = Date().timeIntervalSince1970
        return ResultsChart.floorTick(n, off: ResultsChart.offset(n))
    }

    private func open() {
        guard !opened else { return }
        opened = true
        let n: Double = Date().timeIntervalSince1970
        let o: Int = ResultsChart.offset(n)
        let a = anchor
        origin = ResultsChart.minStart(now: n, off: o)
        // (travel S8a, plan-17) the core's window for the question before its answer is in (no rows yet: the question's
        // own start); the answer's window (`frame.plan`) moves it below
        startT = Double(TC.Plan.window(t: n, tz: o, mode: planMode, at: a.0, rows: [], walk: nil))
        start0 = startT
        tickId = Int(((startT - origin) / ResultsChart.tick).rounded())
    }

    /// (travel S8a) The frame's window and the answer it belongs to.
    private var windowKey: String {
        "\(travel.frame.plan?.window ?? 0)|\(travel.frame.plan?.mode ?? "")|\(model.options.first?.id ?? "")|\(model.loading)"
    }

    /// (travel S8a, plan-17) While the window is where it opened (you haven't moved it), it moves back to the frame's
    /// window (`frame.plan.window`: the half hour at or before the earliest row you can still take) when that is earlier
    /// and within the chart; only the frame of this question counts.
    private func openAtFrameWindow() {
        guard let p = travel.frame.plan, p.mode == planMode, p.at == anchor.0.map(TC.Num.whole), !model.loading,
              startT == start0 else { return }
        let w: Double = Double(p.window)
        guard w < startT, w >= lo else { return }
        startT = w
        start0 = w
        tickId = Int(((w - origin) / ResultsChart.tick).rounded())
    }

    private func step(_ by: Int) {
        let s: Double = ResultsChart.step(start: startT, by: by, min: lo, max: hi)
        let id: Int = Int(((s - origin) / ResultsChart.tick).rounded())
        if reduceMotion { tickId = id } else { withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.32)) { tickId = id } }
        startT = s
    }

    private func pick(_ id: String) {
        withAnimation(DS.quick) { model.pick(id) }
    }

    // MARK: the top: see-through, no bar

    private var top: some View {
        HStack(spacing: 8) {
            Button(action: onBack) {
                Image(systemName: "chevron.left").font(.system(size: 20, weight: .semibold)).foregroundStyle(ResultsInk.text)
                    .frame(width: 44, height: 44).background(solid ? ResultsInk.solid : ResultsInk.chip, in: Circle())
            }
            .buttonStyle(DSPressStyle())
            .accessibilityLabel("Back to the map")
            Menu {
                ForEach(menu.indices, id: \.self) { i in Button(menu[i].0, action: menu[i].1) }
            } label: {
                HStack(spacing: 4) {
                    Text(title).font(.system(size: 22, weight: .bold)).foregroundStyle(ResultsInk.text).lineLimit(2)
                        .minimumScaleFactor(0.8)
                    Image(systemName: "chevron.down").font(.system(size: 13, weight: .bold)).foregroundStyle(ResultsInk.text)
                }
                .shadow(color: .black.opacity(0.7), radius: 8, y: 1)
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(title)
            .accessibilityHint("Change where to or from")
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button(action: onWhen) {
                HStack(spacing: 6) {
                    if model.loading { ProgressView().controlSize(.mini).tint(ResultsInk.secondary) }
                    Text(ResultsChart.rangeText(start: liveStart, off: off)).font(.system(size: 15, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(ResultsInk.text).lineLimit(1).fixedSize()
                }
                .padding(.horizontal, 14).frame(height: 40)
                .background(solid ? ResultsInk.solid : ResultsInk.chip, in: Capsule())
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(DSPressStyle())
            .accessibilityLabel("Times shown: \(ResultsChart.rangeText(start: startT, off: off)). \(whenText)")
            .accessibilityHint("Leave at or arrive by")
        }
        .padding(.horizontal, DS.edge).padding(.top, 6).padding(.bottom, 10)
        .background {
            ZStack {
                if solid {
                    ResultsInk.solid
                } else {
                    Rectangle().fill(.ultraThinMaterial).opacity(0.55)
                    LinearGradient(colors: [Color(hex: 0x111417, alpha: 0.45), Color(hex: 0x111417, alpha: 0.12)], startPoint: .top, endPoint: .bottom)
                }
            }
            // no hard edge: the fade runs out into the map
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.7), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .ignoresSafeArea(edges: .top)
        }
    }

    // MARK: the chart

    /// The view's start while it moves (the chip and the bubble), from the scroll offset.
    private var liveStart: Double {
        guard chartW > 0 else { return startT }
        let t: Double = origin + Double(liveX) / scaleNow(Double(chartW))
        return (t / 60).rounded() * 60          // whole minutes (a point is a few seconds)
    }
    @State private var chartW: CGFloat = 0

    /// (0.54.2, `TripLoad`) The card with nothing to draw: what happened, Try again, and the stop's departures board.
    private var emptyState: TripLoad.Empty? {
        guard model.options.isEmpty, !model.loading else { return nil }
        // (travel S8a, plan-13) a successful answer with no trips: the frame says No trips (the old rows are gone)
        if travel.frame.plan?.words == TC.Plan.noTrips { return TripLoad.empty(.none, board: onBoard != nil) }
        return TripLoad.empty(model.show, board: onBoard != nil)
    }

    private func emptyCard(_ e: TripLoad.Empty, height: CGFloat) -> some View {
        VStack(spacing: 12) {
            Spacer(minLength: 0)
            Text(e.title).font(.system(size: 20, weight: .bold)).foregroundStyle(ResultsInk.text).multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(e.detail).font(.system(size: 15)).foregroundStyle(ResultsInk.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button { model.tryAgain() } label: {
                Text(e.primary).font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 24).frame(minHeight: 48)
                    .background(ResultsInk.go, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(DSPressStyle())
            if let second = e.secondary, let board = onBoard {
                Button(action: board) {
                    Text(second).font(.system(size: 15, weight: .semibold)).foregroundStyle(ResultsInk.text)
                        .padding(.horizontal, 16).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(DSPressStyle())
                .accessibilityHint("Opens the departures of the stop nearest where you start")
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: height)
        .padding(.horizontal, 8)
    }

    /// (0.54.2) The last good answer on screen: how old it is, and Try again.
    @ViewBuilder private var staleRow: some View {
        if model.show == .stale, let at = model.staleAt {
            HStack(spacing: 8) {
                Text(TripLoad.staleText(age: now.timeIntervalSince(at))).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(ResultsInk.warn).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                Button { model.tryAgain() } label: {
                    Text("Try again").font(.system(size: 14, weight: .bold)).foregroundStyle(ResultsInk.text)
                        .padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(DSPressStyle())
            }
            .padding(.bottom, 2)
        }
    }

    private var chartCard: some View {
        let rowsH: CGFloat = 26 + 44 * CGFloat(ResultsChart.maxRows)
        return VStack(spacing: 0) {
            if let e = emptyState {
                emptyCard(e, height: rowsH + 50)
            } else {
            staleRow
            HStack(spacing: 0) {
                GeometryReader { g in
                    chartArea(width: g.size.width, height: rowsH)
                        .onAppear { chartW = g.size.width }
                        .onChange(of: g.size.width) { _, w in chartW = w }
                }
                .frame(height: rowsH)
                arrivals.frame(width: 48, height: rowsH)
            }
            HStack {
                stepButton("\u{2039} Earlier", on: startT > lo) { step(-1) }
                Spacer(minLength: 4)
                // (0.53.2) at the last trip loaded it says why Later can't move
                Text(ResultsPaging.hint(laterState)).font(.system(size: 12)).foregroundStyle(ResultsInk.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8).accessibilityHidden(!atEnd)
                Spacer(minLength: 4)
                laterButton
            }
            .padding(.top, 6)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background { glass(ResultsInk.glass, radius: 22) }
        .padding(.horizontal, DS.edge)
    }

    @ViewBuilder private func glass(_ c: Color, radius: CGFloat, border: Color = ResultsInk.hairline) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            if solid {
                shape.fill(ResultsInk.solid)
            } else {
                shape.fill(.ultraThinMaterial)
                shape.fill(c)
            }
            shape.strokeBorder(border, lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.35), radius: 16, y: 12)
    }

    private func stepButton(_ label: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.system(size: 14, weight: .semibold)).foregroundStyle(on ? ResultsInk.text : ResultsInk.off)
                .padding(.horizontal, 8).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!on)
    }

    private func rowsNow() -> [ResultsChart.Trip] {
        let trips: [ResultsChart.Trip] = all
        return ResultsChart.rows(trips, start: startT, now: nowT, best: bestId, open: canTake, cap: chartCap(trips))
    }

    /// (0.53.2) Points per second: the track fits the rows' whole bars (`ResultsChart.span`), the flag's room kept free.
    private func scaleNow(_ w: Double) -> Double { ResultsChart.scale(width: w, span: ResultsChart.span(rowsNow(), start: startT, cap: chartCap(all))) }

    private var atEnd: Bool { startT >= hi }

    @ViewBuilder private func chartArea(width w: CGFloat, height h: CGFloat) -> some View {
        let rows: [ResultsChart.Trip] = rowsNow()
        // (0.53.2) the scale fits the rows: every bar whole, from the walk to the arrival flag
        let k: Double = ResultsChart.scale(width: Double(w), span: ResultsChart.span(rows, start: startT, cap: chartCap(all)))
        let tickW: CGFloat = CGFloat(k * ResultsChart.tick)
        // at most two days of half hours
        let nTicks: Int = min(96, max(4, Int(((hi + Double(w) / k - origin) / ResultsChart.tick).rounded(.up))))
        let pickIdx: Int? = rows.firstIndex { $0.id == pickId }
        let viewT: Double = origin + Double(liveX) / k
        let moving: Bool = abs(viewT - startT) > 30
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                // the selected row's band, behind the bars (never over them, never a ring)
                if let i = pickIdx {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ResultsInk.band)
                        .frame(height: 44).offset(y: 26 + 44 * CGFloat(i))
                }
                ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    ZStack(alignment: .topLeading) {
                        HStack(spacing: 0) {
                            ForEach(0..<nTicks, id: \.self) { i in Color.clear.frame(width: tickW, height: h).id(i) }
                        }
                        .scrollTargetLayout()
                        content(rows: rows, width: w, height: h, tickW: tickW, n: nTicks, scale: k)
                    }
                    .background(GeometryReader { g in
                        let x: CGFloat = -g.frame(in: .named("chart")).minX
                        Color.clear.onAppear { moved(x, width: w) }.onChange(of: x) { _, n in moved(n, width: w) }
                    })
                }
                .coordinateSpace(.named("chart"))
                .scrollPosition(id: $tickId, anchor: .leading)
                .scrollTargetBehavior(HalfHourSnap(origin: origin, tickW: tickW, start: startT, lo: lo, hi: hi, reduceMotion: reduceMotion, off: off))
                .onChange(of: tickId) { _, id in
                    guard let id else { return }
                    let s: Double = origin + Double(id) * ResultsChart.tick
                    if s != startT { startT = min(max(s, lo), hi) }
                }
                // more trips came in (the chart grew): back on the window it should show
                .onChange(of: nTicks) { _, _ in
                    let id: Int = Int(((startT - origin) / ResultsChart.tick).rounded())
                    DispatchQueue.main.async { proxy.scrollTo(id, anchor: .leading) }
                }
                // the rows re-packed to another scale: the same half hour at the left edge
                .onChange(of: tickW) { _, _ in
                    let id: Int = Int(((startT - origin) / ResultsChart.tick).rounded())
                    DispatchQueue.main.async { proxy.scrollTo(id, anchor: .leading) }
                }
                }
            }
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 14 / max(w, 28)),
                                         .init(color: .black, location: 1 - 14 / max(w, 28)), .init(color: .clear, location: 1)],
                                 startPoint: .leading, endPoint: .trailing))
            axisLabels(view: viewT, width: w, scale: k)
            // the edge you drag towards glows; the bubble says where it lands
            edgeGlows(moving: moving, later: viewT > startT, height: h)
            if moving {
                let landing: Double = min(max(ResultsChart.roundTick(viewT, off: off), lo), hi)
                Text(ResultsChart.bubble(later: viewT > startT, start: landing, off: off))
                    .font(.system(size: 14, weight: .heavy)).monospacedDigit().foregroundStyle(ResultsInk.onBus)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(ResultsInk.text, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .frame(width: w).offset(y: 120)
                    .allowsHitTesting(false).accessibilityHidden(true)
                    .transition(.opacity)
            }
            accessibilityRows(rows: rows, width: w)
        }
        .frame(width: w, height: h)
    }

    private func moved(_ x: CGFloat, width w: CGFloat) {
        liveX = x
        guard w > 0 else { return }
        let mid: Double = origin + Double(x) / scaleNow(Double(w)) + ResultsChart.window / 2
        if let p = lastMid {
            let c = ResultsChart.crossings(from: p, to: mid, now: nowT, off: off)
            if c.now { nowTicks += 1 } else if c.hours > 0 { hourTicks += 1 }
        }
        lastMid = mid
        // (0.54.20) dragged on past the last half hour (later): the next page, and on once it's in
        let maxX: Double = (hi - origin) * scaleNow(Double(w))
        if !pendingLater, ResultsPaging.pulledPast(offset: Double(x), maxOffset: maxX) {
            let a: ResultsPaging.Action = ResultsPaging.tap(laterState)
            if a == .ask || a == .wait { later() }
        }
    }

    private func edgeGlows(moving: Bool, later: Bool, height h: CGFloat) -> some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [ResultsInk.glow, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 64)
                .opacity(moving && !later ? 1 : 0)
            Spacer(minLength: 0)
            LinearGradient(colors: [.clear, ResultsInk.glow], startPoint: .leading, endPoint: .trailing).frame(width: 64)
                .opacity(moving && later ? 1 : 0)
        }
        .frame(height: h - 26).offset(y: 26)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: moving)
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    /// The axis labels, fixed over the scrolling chart: none within 16 of its edges.
    private func axisLabels(view: Double, width w: CGFloat, scale k: Double) -> some View {
        let ticks: [ResultsChart.Tick] = ResultsChart.ticks(view: view, width: Double(w), off: off, scale: k)
        return ZStack(alignment: .topLeading) {
            ForEach(ticks, id: \.t) { k in
                if k.visible {
                    Text(k.text).font(.system(size: 12, weight: k.full ? .semibold : .regular)).monospacedDigit()
                        .foregroundStyle(k.full ? ResultsInk.text : ResultsInk.secondary)
                        .fixedSize()
                        .position(x: CGFloat(k.x), y: 11)
                }
            }
        }
        .frame(width: w, height: 22, alignment: .topLeading)
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    /// The scrolling layer: past time hatched, the half-hour lines, now, the bars, and a tap on a row picks it.
    @ViewBuilder private func content(rows: [ResultsChart.Trip], width w: CGFloat, height h: CGFloat, tickW: CGFloat, n: Int, scale k: Double) -> some View {
        let total: CGFloat = tickW * CGFloat(n)
        let o: Double = origin
        let nowX: CGFloat = CGFloat((nowT - o) * k)
        let f: Int = off
        let best: String? = bestId
        let open: Set<String> = Set(rows.filter(canTake).map(\.id))
        ZStack(alignment: .topLeading) {
            Canvas { ctx, size in
                Self.drawGrid(ctx, size: size, origin: o, scale: k, nowX: nowX, off: f)
                for (i, t) in rows.enumerated() {
                    Self.drawRow(ctx, trip: t, row: i, origin: o, scale: k, open: open.contains(t.id), best: t.id == best, off: f)
                }
            }
            .frame(width: total, height: h)
            skeletons(rows: rows.count, scale: k)
            VStack(spacing: 0) {
                Color.clear.frame(height: 26)
                ForEach(rows) { t in
                    Color.clear.frame(width: total, height: 44).contentShape(Rectangle())
                        .onTapGesture {
                            guard canTake(t) else { return }
                            pick(t.id)
                        }
                }
            }
        }
        .frame(width: total, height: h, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    nonisolated private static func drawGrid(_ ctx: GraphicsContext, size: CGSize, origin o: Double, scale k: Double, nowX: CGFloat, off: Int) {
        let top: CGFloat = 26
        if nowX > 0 {
            var c = ctx
            c.clip(to: Path(CGRect(x: 0, y: top, width: nowX, height: size.height - top)))
            var p = Path()
            var x: CGFloat = -size.height
            while x < nowX {
                p.move(to: CGPoint(x: x, y: size.height)); p.addLine(to: CGPoint(x: x + size.height, y: top))
                x += 8
            }
            c.stroke(p, with: .color(ResultsInk.hatch), lineWidth: 2)
        }
        var t: Double = ResultsChart.floorTick(o, off: off)
        while CGFloat((t - o) * k) <= size.width {
            let full: Bool = Int((t + Double(off)).truncatingRemainder(dividingBy: 3600)) == 0
            let x: CGFloat = CGFloat((t - o) * k)
            let line = Path(CGRect(x: x, y: top, width: 1, height: size.height - top))
            ctx.fill(line, with: .color(full ? ResultsInk.tickFull : ResultsInk.tickHalf))
            t += ResultsChart.tick
        }
        ctx.fill(Path(CGRect(x: nowX - 1, y: 22, width: 2, height: size.height - 22)), with: .color(ResultsInk.text))
    }

    nonisolated private static func drawRow(_ ctx: GraphicsContext, trip t: ResultsChart.Trip, row i: Int, origin o: Double, scale k: Double, open: Bool,
                                            best: Bool, off: Int) {
        let y0: CGFloat = 26 + 44 * CGFloat(i)
        var c = ctx
        c.opacity = open ? 1 : 0.38
        for g in ResultsChart.segments(t) {
            let pl = ResultsChart.place(from: g.from, to: g.to, origin: o, width: 0, minWidth: ResultsChart.minWidth(g.kind), scale: k)
            let x: CGFloat = CGFloat(pl.x)
            let gw: CGFloat = CGFloat(pl.w)
            switch g.kind {
            case .ride:
                let r = CGRect(x: x, y: y0 + 8, width: gw, height: 28)
                c.fill(Path(roundedRect: r, cornerRadius: 6), with: .color(ResultsInk.ride(g.mode)))
                let label = c.resolve(Text(g.label).font(.system(size: 12, weight: .heavy)).foregroundColor(ResultsInk.onRide(g.mode)))
                let sz: CGSize = label.measure(in: CGSize(width: 200, height: 20))
                // (0.53.2) whole or not at all: a short bar is its colour, the trip's label says the line
                if ResultsChart.labelFits(text: Double(sz.width), bar: Double(gw)) { c.draw(label, at: CGPoint(x: r.midX, y: r.midY)) }
            case .change:
                // a long wait: a thin line, and the change block where you get on the next one
                var bx: CGFloat = x
                var bw: CGFloat = gw
                if gw > 20 {
                    c.fill(Path(CGRect(x: x, y: y0 + 21, width: gw - 14, height: 2)), with: .color(ResultsInk.secondary.opacity(0.6)))
                    bx = x + gw - 14; bw = 14
                }
                let r = CGRect(x: bx, y: y0 + 14, width: bw, height: 16)
                c.fill(Path(roundedRect: r, cornerRadius: 6), with: .color(ResultsInk.warn))
                c.draw(Text("\u{21C4}").font(.system(size: 11, weight: .heavy)).foregroundColor(ResultsInk.onBus), at: CGPoint(x: r.midX, y: r.midY))
            case .walk:
                var p = Path()
                p.move(to: CGPoint(x: x, y: y0 + 21.5)); p.addLine(to: CGPoint(x: x + gw, y: y0 + 21.5))
                c.stroke(p, with: .color(ResultsInk.secondary), style: StrokeStyle(lineWidth: 3, dash: [3, 3]))
            }
        }
        // (0.53.2) the end: a flag at the arrival, its time beside it (the best one green, as its arrival on the right)
        let ex: CGFloat = CGFloat((t.arrive - o) * k)
        c.fill(Path(roundedRect: CGRect(x: ex - 1, y: y0 + 6, width: 2, height: 32), cornerRadius: 1), with: .color(ResultsInk.text))
        let flag = c.resolve(Text(ResultsChart.hhmm(t.arrive, off: off)).font(.system(size: 11, weight: .semibold)).monospacedDigit()
            .foregroundColor(best ? ResultsInk.best : ResultsInk.secondary))
        c.draw(flag, at: CGPoint(x: ex + 4, y: y0 + 22), anchor: .leading)
    }

    /// Loading more: grey bars where the next trips will be.
    @ViewBuilder private func skeletons(rows n: Int, scale k: Double) -> some View {
        let until: Double = lastDep ?? origin
        let loading: Bool = model.moreLoading || (model.loading && model.options.isEmpty)
        if loading && startT + ResultsChart.window > until && n < ResultsChart.maxRows {
            let x0: CGFloat = CGFloat((max(startT, until) - origin) * k)
            ForEach(n..<ResultsChart.maxRows, id: \.self) { i in
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(ResultsInk.skeleton)
                    .frame(width: 64, height: 28)
                    .offset(x: x0 + 8 + CGFloat(i % 2) * 24, y: 26 + 44 * CGFloat(i) + 8)
                    .opacity(reduceMotion ? 1 : (pulse ? 1 : 0.5))
            }
            .onAppear { if !reduceMotion { withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { pulse = true } } }
        }
    }

    /// The arrival times, fixed on the right: the best one green.
    private var arrivals: some View {
        let rows: [ResultsChart.Trip] = rowsNow()
        return ZStack(alignment: .topTrailing) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, t in
                Text(ResultsChart.hhmm(t.arrive, off: off)).font(.system(size: 13, weight: .bold)).monospacedDigit()
                    .foregroundStyle(t.id == bestId ? ResultsInk.best : (t.id == pickId ? ResultsInk.text : ResultsInk.secondary))
                    .lineLimit(1).fixedSize()
                    .frame(height: 44).offset(y: 26 + 44 * CGFloat(i))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .accessibilityHidden(true)
    }

    /// VoiceOver: the window as one adjustable element (swipe up for later), then one element per trip with its whole
    /// story, selected trait, and Earlier, Later and Take. Touches go through to the chart.
    private func accessibilityRows(rows: [ResultsChart.Trip], width w: CGFloat) -> some View {
        let said: String = ResultsChart.announcement(start: startT, count: rows.count, off: off)
        return VStack(spacing: 0) {
            Color.clear.frame(width: w, height: 26)
                .accessibilityElement()
                .accessibilityLabel("Trips over time")
                .accessibilityValue(atEnd ? said + ". " + ResultsPaging.hint(laterState) : said)
                .accessibilityAdjustableAction { d in
                    switch d {
                    case .increment: later()
                    case .decrement: step(-1)
                    @unknown default: break
                    }
                }
                .accessibilityActions { a11yActions }
            ForEach(rows) { t in
                let ok: Bool = canTake(t)
                Color.clear.frame(width: w, height: 44)
                    .accessibilityElement()
                    .accessibilityLabel(ResultsChart.label(t, row: rowState(t), best: t.id == bestId, bestWord: bestWord, off: off))
                    .accessibilityAddTraits(t.id == pickId ? [.isButton, .isSelected] : .isButton)
                    .accessibilityHint(ok ? "Picks this one" : "")
                    .accessibilityAction { if ok { pick(t.id) } }
                    .accessibilityActions { a11yActions }
            }
            Spacer(minLength: 0)
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder private var a11yActions: some View {
        Button("Earlier") { step(-1) }
        Button("Later") { later() }
        if let t = model.trip(pickId), takeTitle(t) != nil { Button("Take") { take(t) } }
    }

    // MARK: the large-text list (AX1 and up): the same trips, each with a strip to scale

    private var bigList: some View {
        let rows: [ResultsChart.Trip] = rowsNow()
        return ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                // (0.54.2) nothing to list: what happened and what to do, never an empty list
                if let e = emptyState {
                    emptyCard(e, height: 240).background { glass(ResultsInk.glass, radius: 22) }
                }
                staleRow
                HStack {
                    stepButton("\u{2039} Earlier", on: startT > lo) { step(-1) }
                    Spacer(minLength: 0)
                    laterButton
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Trips over time")
                .accessibilityValue(ResultsChart.announcement(start: startT, count: rows.count, off: off))
                .accessibilityAdjustableAction { d in
                    switch d {
                    case .increment: later()
                    case .decrement: step(-1)
                    @unknown default: break
                    }
                }
                ForEach(rows) { t in bigRow(t) }
                if atEnd {
                    Text(ResultsPaging.hint(laterState)).font(DS.sub).foregroundStyle(ResultsInk.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if rows.isEmpty {
                    Text(ResultsChart.announcement(start: startT, count: 0, off: off)).font(DS.sub).foregroundStyle(ResultsInk.secondary)
                }
            }
            .padding(12)
        }
        .background { glass(ResultsInk.glass, radius: 22) }
        .padding(.horizontal, DS.edge)
    }

    private func bigRow(_ t: ResultsChart.Trip) -> some View {
        let ok: Bool = canTake(t)
        let tag = ResultsChart.tag(t, row: rowState(t), best: t.id == bestId, bestWord: bestWord)
        let times: String = ResultsChart.hhmm(t.depart, off: off) + " \u{2192} " + ResultsChart.hhmm(t.arrive, off: off)
        return Button { if ok { pick(t.id) } } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(times).font(.title3.weight(.bold)).monospacedDigit().foregroundStyle(t.id == bestId ? ResultsInk.best : ResultsInk.text)
                Text(tag.text).font(DS.sub).foregroundStyle(tone(tag.tone)).fixedSize(horizontal: false, vertical: true)
                strip(t)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(t.id == pickId ? ResultsInk.band : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(ok ? 1 : 0.38)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ResultsChart.label(t, row: rowState(t), best: t.id == bestId, bestWord: bestWord, off: off))
        .accessibilityAddTraits(t.id == pickId ? [.isButton, .isSelected] : .isButton)
        .accessibilityActions { a11yActions }
    }

    private func strip(_ t: ResultsChart.Trip) -> some View {
        let parts = ResultsChart.strip(t)
        return GeometryReader { g in
            HStack(spacing: 0) {
                ForEach(parts.indices, id: \.self) { i in
                    Rectangle().fill(stripInk(parts[i].kind)).frame(width: max(0, g.size.width * CGFloat(parts[i].f)))
                }
            }
        }
        .frame(height: 10)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }

    private func stripInk(_ k: String) -> Color {
        switch k {
        case "walk": return ResultsInk.text.opacity(0.2)
        case "change": return ResultsInk.warn
        case "train": return ResultsInk.train
        default: return ResultsInk.bus
        }
    }

    private func tone(_ t: ResultsChart.Tone) -> Color {
        switch t {
        case .warning: return ResultsInk.warn
        case .best: return ResultsInk.best
        case .plain: return ResultsInk.secondary
        }
    }

    // MARK: the bottom card

    @ViewBuilder private var bottom: some View {
        if let id = pickId, let t = model.trip(id) {
            let c: ResultsChart.Trip = ResultsChart.trip(t)
            let tag = ResultsChart.tag(c, row: rowState(c), best: id == bestId, bestWord: bestWord)
            let border: Color = tag.tone == .warning ? ResultsInk.warn : (tag.tone == .best ? ResultsInk.bestBorder : ResultsInk.hairline)
            let words = VStack(alignment: .leading, spacing: 2) {
                Text(ResultsChart.hhmm(c.depart, off: off) + " \u{2192} " + ResultsChart.hhmm(c.arrive, off: off))
                    .font(big ? .title2.weight(.bold) : .system(size: 24, weight: .bold)).monospacedDigit().foregroundStyle(ResultsInk.text).lineLimit(1).minimumScaleFactor(0.8)
                Text(tag.text).font(big ? DS.subStrong : .system(size: 14, weight: .semibold)).foregroundStyle(tone(tag.tone))
                    .lineLimit(big ? 4 : 2).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Group {
                if big {
                    VStack(alignment: .leading, spacing: 12) { words; takeButton(t, full: true) }
                } else {
                    HStack(spacing: 12) { words; takeButton(t, full: false) }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .background { glass(ResultsInk.glassBottom, radius: 24, border: border) }
            .id(id)
            .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: 6)))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: id)
        } else if let e = model.error, model.options.isEmpty, !model.loading {
            Text(e).font(DS.sub).foregroundStyle(ResultsInk.text).frame(maxWidth: .infinity, alignment: .leading)
                .padding(16).background { glass(ResultsInk.glassBottom, radius: 24) }
        }
    }

    @ViewBuilder private func takeButton(_ t: DoorTrip, full: Bool) -> some View {
        if let title = takeTitle(t) {
            Button { take(t) } label: {
                Text(title).font(big ? .headline : .system(size: 17, weight: .bold)).monospacedDigit().foregroundStyle(.white)
                    .lineLimit(2).multilineTextAlignment(.center)
                    .padding(.horizontal, 20).frame(minHeight: 52)
                    .frame(maxWidth: full ? .infinity : nil)
                    .background(ResultsInk.go, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(DSPressStyle())
            .accessibilityHint(PlanPick.goHint(stop: Fmt.place(t.last.toStop)))
        }
    }
}
