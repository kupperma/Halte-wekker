import SwiftUI

/// (0.43.3) What to wear, design D1 "Answer first": read top to bottom once with a coat half on. Which ride, what to
/// wear (the sentence is the icons' own list), how cold, why (one part of the real trip); then the trip step by step
/// with the parts outside marked, the way back in one line and the feels-like from leaving until home. Now | Out | Back
/// on top (only the ones there are, and only with two or more); after the last ride it is tomorrow's.
struct WearScreen: View {
    @ObservedObject var store: WearStore = .shared
    /// A probe's made-up rides instead of the store's.
    var fixed: [WearShown]? = nil
    var planRide: (() -> Void)? = nil
    /// With `fixed`: the ride it opens on.
    var startAt = 0
    /// (0.51.0) A page of the You tab: the navigation bar has the back button, so not this screen's own.
    var inPage = false
    @Environment(\.dismiss) private var dismiss
    @State private var fixedPick = 0

    private var all: [WearShown] { fixed ?? store.shown }
    private var pick: Int { fixed == nil ? store.selected : fixedPick }
    private var shown: WearShown? { all.indices.contains(pick) ? all[pick] : all.first }
    /// Plan a ride: this screen goes, Plan opens.
    private var planAndClose: (() -> Void)? {
        guard let p = planRide else { return nil }
        let close: DismissAction = dismiss
        return { close(); p() }
    }

    var body: some View {
        VStack(spacing: 0) {
            // (0.52.x) no row at all in a page with one ride: the header line under it says which
            if !inPage || WearNow.picker(all.count) { top }
            ScrollView {
                if let s = shown {
                    WearBody(s: s, other: { if all.count > 1 { select((pick + 1) % all.count) } }, retry: { Task { await store.refresh(force: true) } },
                             plan: planAndClose)
                        .id(pick)
                        .transition(.opacity.combined(with: .offset(y: 8)))
                } else {
                    WearEmpty(loading: store.loading, plan: planAndClose)
                }
            }
            .animation(.easeOut(duration: 0.18), value: pick)
            .refreshable { await store.refresh(force: true) }
        }
        // (0.51.0) the whole width as a page too (a sheet gave it that; pushed, it shrank to its rows)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(DS.page.ignoresSafeArea())
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .onAppear { fixedPick = startAt }
        .task { if fixed == nil { await store.refresh() } }
    }

    private func select(_ i: Int) {
        guard all.indices.contains(i) else { return }
        withAnimation(.easeOut(duration: 0.18)) {
            if fixed == nil { store.selected = i } else { fixedPick = i }
        }
    }

    /// Back, and Now | Out | Back (each with its leave time): the picker only with two or more (one alone was a lone grey
    /// bar, and none an empty strip).
    private var top: some View {
        HStack(spacing: 6) {
            if !inPage {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 20, weight: .semibold)).foregroundStyle(DS.accentText)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
            }
            if WearNow.picker(all.count) { picker } else { Spacer(minLength: 0) }
        }
        .frame(minHeight: 44)
        .padding(.leading, 6).padding(.trailing, 16).padding(.top, 2).padding(.bottom, 4)
    }

    /// (0.52.x) Up to three: at large text a segment's time goes under its word (two lines, nothing cut off).
    private var picker: some View {
        HStack(spacing: 2) {
            ForEach(Array(all.enumerated()), id: \.offset) { i, s in
                Button { select(i) } label: {
                    (Text(s.segment + " ").font(DS.subStrong) + Text(s.segmentTime).font(.subheadline.weight(.bold)).monospacedDigit())
                        .foregroundStyle(i == pick ? DS.text : DS.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2).minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .padding(.horizontal, 2)
                        .background {
                            if i == pick {
                                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(DS.surface3)
                                    .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(s.segment), leave \(s.segmentTime)")
                .accessibilityAddTraits(i == pick ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(3)
        .frame(minHeight: 44)
        .background(DS.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// The tone's colours: text/icon and its soft background (AA on the page in light and dark).
enum WearInk {
    static func fg(_ t: WearTrip.Tone) -> Color {
        switch t {
        case .cold: return DS.dynamic(0x1764A8, 0x8CCBFF)
        case .rain: return DS.dynamic(0x1D5FC4, 0x7DB8FF)
        case .heat: return DS.dynamic(0x8A5200, 0xF2B356)
        case .mild: return DS.dynamic(0x3A424B, 0xC9D1D9)
        }
    }
    static func bg(_ t: WearTrip.Tone) -> Color {
        switch t {
        case .cold: return DS.dynamic(0xDCEBFA, 0x16273A)
        case .rain: return DS.dynamic(0xDDE7FB, 0x162540)
        case .heat: return DS.dynamic(0xFBEBD3, 0x3A2A12)
        case .mild: return DS.dynamic(0xE6E8EB, 0x23282E)
        }
    }
    static let band = DS.dynamic(0xE3ECF6, 0x1E262F)
    static let warn = DS.dynamic(0x8A5200, 0xF2B356)
    static let warnBg = DS.dynamic(0xFBEBD3, 0x2E2614)
    static let skeleton = DS.dynamic(0xE3E6EA, 0x23272D)
    static let quiet = DS.dynamic(0x5F6873, 0x8C959F)

    static func icon(_ key: String) -> String {
        switch key {
        case "rain": return "cloud.rain"
        case "sun": return "sun.max"
        case "wind": return "wind"
        default: return "thermometer.medium"
        }
    }
}

private struct WearBody: View {
    let s: WearShown
    let other: () -> Void
    let retry: () -> Void
    let plan: (() -> Void)?
    @ScaledMetric(relativeTo: .largeTitle) private var bigTemp: CGFloat = 64
    @ScaledMetric(relativeTo: .largeTitle) private var advice: CGFloat = 30
    @ScaledMetric(relativeTo: .body) private var timeCol: CGFloat = 48

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let b = s.banner { banner(b) }
            VStack(alignment: .leading, spacing: 12) {
                lead
                if s.waiting { skeletonHero } else { hero }
            }
            VStack(alignment: .leading, spacing: 4) {
                label(s.tripTitle, right: s.tripTime)
                steps
            }
            if !s.waiting && !s.homeTitle.isEmpty { homeRow }
            if !s.waiting, let c = s.chart {
                VStack(alignment: .leading, spacing: 6) {
                    label(s.chartTitle, right: "shaded = trip")
                    WearChart(c: c).frame(height: 96)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(chartSpoken(c))
                }
            }
            if !s.waiting {
                Text("Forecast by Open-Meteo, for each stop of the trip at the time you’re there. “Feels” counts the wind.")
                    .font(DS.footnote).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 40)
    }

    // MARK: the answer

    private var lead: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(s.lead).font(.headline.weight(.semibold)).monospacedDigit().foregroundStyle(DS.text)
                .fixedSize(horizontal: false, vertical: true)
            if let n = s.soon { Text(n).font(.headline.weight(.bold)).monospacedDigit().foregroundStyle(DS.accentText) }
        }
        .accessibilityElement(children: .combine)
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 12) {
            ChipFlow(spacing: 10) {
                ForEach(Array(s.items.enumerated()), id: \.offset) { i, it in
                    HStack(spacing: 7) {
                        WearItemIcon(item: it, size: advice * 0.9)
                        Text((i == 0 ? it.word : it.inner) + (i < s.items.count - 1 ? "," : ""))
                            .font(.system(size: advice, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(DS.text)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Wear: " + WearTrip.sentence(s.items))
            .accessibilityAddTraits(.isHeader)
            HStack(alignment: .center, spacing: 16) {
                Text(s.temp).font(.system(size: bigTemp, weight: .bold)).monospacedDigit()
                    .contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.6)
                VStack(alignment: .leading, spacing: 4) {
                    Text("feels \(s.feels)").font(.title3.weight(.bold)).monospacedDigit().foregroundStyle(WearInk.fg(s.tone))
                    HStack(spacing: 6) {
                        Image(systemName: s.skyIcon).font(.subheadline.weight(.medium))
                        Text(s.sky).font(DS.sub).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(DS.secondary)
                    if let a = s.asOf { Text(a).font(DS.footnoteStrong).monospacedDigit().foregroundStyle(WearInk.warn) }
                }
            }
            .foregroundStyle(DS.text)
            .accessibilityElement(children: .combine)
            if let r = s.reason { callout(WearInk.icon(r.icon), r.text, tone: r.tone) }
            if let c = s.change { callout("clock", c.title, tone: .heat, sub: c.detail) }
        }
    }

    private func callout(_ icon: String, _ text: String, tone: WearTrip.Tone, sub: String? = nil) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 20, weight: .medium)).foregroundStyle(WearInk.fg(tone)).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                // (no break between "feels" and its number)
                Text(text.replacingOccurrences(of: "feels ", with: "feels\u{00A0}")).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(DS.text)
                if let sub { Text(sub).font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(minHeight: 44)
        .background(WearInk.bg(tone), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var skeletonHero: some View {
        VStack(alignment: .leading, spacing: 14) {
            bar(0.86, 32); bar(0.52, 32)
            HStack(spacing: 16) {
                RoundedRectangle(cornerRadius: 14).fill(WearInk.skeleton).frame(width: 96, height: 68)
                VStack(alignment: .leading, spacing: 8) { bar(0.6, 20); bar(0.44, 14) }
            }
            RoundedRectangle(cornerRadius: 16).fill(WearInk.skeleton).frame(height: 48)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Getting the weather")
    }

    private func bar(_ f: CGFloat, _ h: CGFloat) -> some View {
        GeometryReader { g in RoundedRectangle(cornerRadius: 8).fill(WearInk.skeleton).frame(width: g.size.width * f, height: h) }
            .frame(height: h)
    }

    // MARK: the trip

    private func label(_ t: String, right: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(t).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Text(right)
        }
        .font(DS.footnoteStrong).monospacedDigit().foregroundStyle(DS.secondary)
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(s.rows.enumerated()), id: \.offset) { _, r in row(r) }
        }
        .background(alignment: .topLeading) {
            Rectangle().fill(DS.divider).frame(width: 2).padding(.vertical, 22).padding(.leading, timeCol + 10 + 16)
        }
    }

    @ViewBuilder private func row(_ r: WearShown.Row) -> some View {
        if r.kind == .ride {
            HStack(spacing: 10) {
                Text(r.time).font(.subheadline.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    .frame(width: timeCol, alignment: .leading)
                Image(systemName: r.train ? "tram" : "bus").font(.system(size: 15, weight: .medium))
                    .frame(width: 34, height: 26).background(DS.page)
                DSLinePill(line: r.line, train: r.train)
                Text(r.title).font(DS.sub).lineLimit(2)
                Spacer(minLength: 4)
                Text("inside").font(DS.footnote)
            }
            .foregroundStyle(WearInk.quiet)
            .frame(minHeight: 30)
            .accessibilityElement(children: .combine)
        } else {
            HStack(spacing: 10) {
                Text(r.time).font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(DS.text).lineLimit(1).minimumScaleFactor(0.6)
                    .frame(width: timeCol, alignment: .leading)
                Image(systemName: r.kind == .walk ? "figure.walk" : "clock").font(.system(size: 17, weight: .medium))
                    .foregroundStyle(WearInk.fg(r.tone))
                    .frame(width: 34, height: 34).background(WearInk.bg(r.tone), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(r.title).font(.body.weight(.bold)).foregroundStyle(DS.text)
                    Text(r.detail).font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if let f = r.feels {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(f).font(.title3.weight(.heavy)).monospacedDigit().foregroundStyle(WearInk.fg(r.tone))
                        Text("feels").font(.caption2).foregroundStyle(DS.secondary)
                    }
                } else if s.waiting {
                    RoundedRectangle(cornerRadius: 8).fill(WearInk.skeleton).frame(width: 36, height: 18)
                }
            }
            .frame(minHeight: 46)
            .padding(.vertical, 3)
            .accessibilityElement(children: .combine)
        }
    }

    private var homeRow: some View {
        Button(action: other) {
            HStack(spacing: 12) {
                Image(systemName: s.homeIcon).font(.system(size: 17, weight: .medium)).foregroundStyle(WearInk.fg(.mild))
                    .frame(width: 34, height: 34).background(WearInk.bg(.mild), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(s.homeTitle).font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(DS.text)
                    Text(s.homeLine).font(DS.sub).monospacedDigit().foregroundStyle(DS.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(WearInk.quiet)
            }
            .padding(.vertical, 6)
            .frame(minHeight: 52)
            .overlay(alignment: .top) { Rectangle().fill(DS.divider).frame(height: 1) }
            .overlay(alignment: .bottom) { Rectangle().fill(DS.divider).frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPressStyle())
        .accessibilityElement(children: .combine)
    }

    // MARK: the banners

    @ViewBuilder private func banner(_ b: WearShown.Banner) -> some View {
        switch b {
        case .loading:
            bannerBox(icon: "arrow.clockwise", tint: DS.accentText, title: "Getting the weather for your trip",
                      sub: "Your ride is known; the forecast takes a second.", button: nil, warn: false, action: {})
        case .offline(let sub):
            bannerBox(icon: "wifi.slash", tint: WearInk.warn, title: "No internet", sub: sub, button: "Try again", warn: true, action: retry)
        case .noRide(let sub):
            bannerBox(icon: "calendar", tint: DS.accentText, title: "No ride planned today", sub: sub,
                      button: plan == nil ? nil : "Plan a ride", warn: false, action: { plan?() })
        }
    }

    private func bannerBox(icon: String, tint: Color, title: String, sub: String, button: String?, warn: Bool, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 20, weight: .medium)).foregroundStyle(tint).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(DS.text)
                Text(sub).font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let button {
                Button(action: action) {
                    Text(button).font(.subheadline.weight(.bold)).foregroundStyle(DS.text).padding(.horizontal, 14)
                        .frame(minHeight: 44).background(DS.surface3, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(DSPressStyle())
            }
        }
        .padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 10)
        .background(warn ? WearInk.warnBg : DS.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func chartSpoken(_ c: WearShown.Chart) -> String {
        let lo = c.points.map(\.feels).min() ?? 0, hi = c.points.map(\.feels).max() ?? 0
        return "Feels-like from \(WearTrip.clock(c.start)) to \(WearTrip.clock(c.end)): from \(WearTrip.deg(lo)) to \(WearTrip.deg(hi))"
    }
}

/// The feels-like from leaving until home: one line, the trip's hours shaded, rain as a bar under it.
struct WearChart: View {
    let c: WearShown.Chart
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { ctx, size in
            let w: CGFloat = size.width, h: CGFloat = size.height
            guard c.end > c.start, c.points.count > 0 else { return }
            let vals: [Double] = c.points.map(\.feels)
            var lo: Double = vals.min() ?? 0, hi: Double = vals.max() ?? 0
            if hi - lo < 6 { let pad = (6 - (hi - lo)) / 2; lo -= pad; hi += pad }
            let padX: CGFloat = 14, top: CGFloat = 26, bot: CGFloat = h - 30
            let span: CGFloat = CGFloat(c.end - c.start)
            func x(_ m: Int) -> CGFloat { padX + CGFloat(m - c.start) / span * (w - 2 * padX) }
            func y(_ v: Double) -> CGFloat { bot - CGFloat((v - lo) / (hi - lo)) * (bot - top) }
            func at(_ m: Int) -> Double {
                var best: WearTrip.Hour = c.points[0]
                for p in c.points where p.minute <= m { best = p }
                return best.feels
            }
            for b in c.bands {
                let r = CGRect(x: x(b.lowerBound), y: top - 10, width: max(2, x(b.upperBound) - x(b.lowerBound)), height: bot - top + 20)
                ctx.fill(Path(roundedRect: r, cornerRadius: 6), with: .color(WearInk.band))
            }
            for b in c.rain {
                let r = CGRect(x: x(b.lowerBound), y: bot + 6, width: max(4, x(b.upperBound) - x(b.lowerBound)), height: 6)
                ctx.fill(Path(roundedRect: r, cornerRadius: 3), with: .color(WearInk.fg(.rain)))
            }
            var line = Path()
            for (i, p) in c.points.enumerated() {
                let pt = CGPoint(x: x(p.minute), y: y(p.feels))
                if i == 0 { line.move(to: pt) } else { line.addLine(to: pt) }
            }
            ctx.stroke(line, with: .color(DS.text), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
            for l in c.labels {
                let px: CGFloat = x(l.minute)
                let v: Double = at(l.minute)
                let py: CGFloat = y(v)
                ctx.fill(Path(ellipseIn: CGRect(x: px - 3, y: py - 3, width: 6, height: 6)), with: .color(DS.text))
                let anchorX: CGFloat = px < 22 ? 0 : (px > w - 22 ? 1 : 0.5)
                let tx: CGFloat = px < 22 ? 2 : (px > w - 22 ? w - 2 : px)
                ctx.draw(Text(WearTrip.deg(v)).font(.caption.weight(.bold)).monospacedDigit().foregroundColor(DS.text),
                         at: CGPoint(x: tx, y: py - 10), anchor: UnitPoint(x: anchorX, y: 1))
                ctx.draw(Text(l.text).font(.caption).monospacedDigit().foregroundColor(DS.secondary),
                         at: CGPoint(x: tx, y: h - 2), anchor: UnitPoint(x: anchorX, y: 1))
            }
        }
    }
}

/// Nothing to show yet: getting the ride, or no ride and no usual one known.
private struct WearEmpty: View {
    let loading: Bool
    let plan: (() -> Void)?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if loading {
                HStack(spacing: 10) { ProgressView(); Text("Finding your ride…").font(DS.body).foregroundStyle(DS.text) }
            } else {
                Text("No ride planned").font(DS.title).foregroundStyle(DS.text)
                Text("Plan a ride, or take your trip to school once, and What to wear follows it: the walks, the waits and the weather on the way.")
                    .font(DS.sub).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
                if let plan {
                    Button(action: plan) {
                        Text("Plan a ride").font(DS.bodyStrong).foregroundStyle(DS.accentSoftText)
                            .frame(maxWidth: .infinity, minHeight: 48).background(DS.accentSoft, in: Capsule())
                    }
                    .buttonStyle(DSPressStyle())
                }
            }
        }
        .padding(16)
    }
}

/// The Next leave card's bottom line (design Wear2Entry): what to wear for this same ride, and the weather; the whole
/// row opens What to wear.
struct WearEntryRow: View {
    let trip: DoorTrip
    let toHome: Bool
    let dest: String
    let open: () -> Void
    @ObservedObject private var store = WearStore.shared

    var body: some View {
        Group {
            if let e = store.entry, e.tripId == trip.id, !e.items.isEmpty {
                Button(action: open) {
                    HStack(spacing: 12) {
                        WearItemIcon(item: e.items[0], size: 20).foregroundStyle(WearInk.fg(e.tone))
                            .frame(width: 36, height: 36).background(WearInk.bg(e.tone), in: Circle())
                        VStack(alignment: .leading, spacing: 1) {
                            Text(WearTrip.sentence(e.items)).font(.body.weight(.bold)).foregroundStyle(DS.text)
                            Text(e.line).font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(WearInk.quiet)
                    }
                    .frame(minHeight: 56)
                    .overlay(alignment: .top) { Rectangle().fill(DS.divider).frame(height: 1) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(DSPressStyle())
                .accessibilityElement(children: .combine)
                .accessibilityHint("What to wear for this ride")
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.18), value: store.entry?.tripId)
        .task(id: trip.id) { store.offer(trip, toHome: toHome, dest: dest) }
    }
}
