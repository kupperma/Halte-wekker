import SwiftUI

/// (0.44.0) Every DS part in its states and sizes, for the probe's screenshots and Xcode's previews. Not reachable from
/// the app's screens.
struct DSGallery: View {
    var page = "buttons"
    @State private var seg = 0
    @State private var seg2 = 3

    private let way: [DSWords.Leg] = [.walking, .ride("306", .bus), .ride("IC", .intercity), .walking]
    private let way2: [DSWords.Leg] = [.ride("305", .bus), .ride("IC", .intercity)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.s16) {
                Text("DS · \(page)").font(DS.largeTitle).foregroundStyle(DS.text)
                switch page {
                case "buttons": buttons
                case "chips": chips
                case "cards": cards
                case "sheets": sheets
                case "states": states
                case "hereline": hereLine
                default: dock
                }
            }
            .padding(.horizontal, DS.edge).padding(.vertical, DS.s24)
        }
        .background(DS.page.ignoresSafeArea())
    }

    private func sample(_ k: DS.ButtonKind) -> String {
        switch k {
        case .danger: return "Stop the alarm"
        case .text: return "Show the whole trip"
        case .secondary: return "Other times"
        default: return "Take this trip"
        }
    }

    private func label(_ t: String) -> some View { Text(t.uppercased()).font(DS.caption).foregroundStyle(DS.secondary) }

    @ViewBuilder private var buttons: some View {
        ForEach(DS.ButtonKind.allCases.filter { $0 != .round }, id: \.self) { k in
            label(k.rawValue)
            ForEach(DS.ButtonState.allCases, id: \.self) { st in
                DS.Button(title: sample(k), kind: k, icon: k == .primary ? "bell" : nil, state: st) {}
            }
        }
        label("small 44 · round · hold")
        DSFlow(spacing: DS.s8, lineSpacing: DS.s8) {
            DS.Button(title: "I’m on it", size: .small, full: false) {}
            DS.Button(title: "Leave in 10", kind: .secondary, size: .small, full: false) {}
            DS.Button(title: "Edit", kind: .text, size: .small) {}
            DS.Button(title: "Back", kind: .round, icon: "chevron.left") {}
            DS.Button(title: "Where am I", kind: .round, icon: "location.fill") {}
        }
        DS.Button(title: "Stop the alarm", kind: .danger, hold: 1) {}
        label("old names, now these")
        DSPrimaryButton(title: "DSPrimaryButton", icon: "bell") {}
        DSFlow(spacing: DS.s8, lineSpacing: DS.s8) { DSQuietButton(title: "DSQuietButton") {}; DSRoundButton(icon: "xmark", label: "Close") {} }
        label("segmented and section")
        DS.Segmented(options: ["Leave now", "Leave at", "Arrive by", "By train"], selected: $seg)
        DS.Segmented(options: ["Times", "Map"], selected: $seg2)
        DS.Section(title: "Around you", action: DS.Action(title: "See all") {})
        DS.Section(title: "Your trips today")
    }

    @ViewBuilder private var chips: some View {
        ForEach(DS.ChipSize.allCases, id: \.self) { z in
            label("size \(z.rawValue)")
            DSFlow(spacing: 6, lineSpacing: 6) {
                DS.LineChip(line: "306", mode: .bus, size: z)
                DS.LineChip(line: "IC", mode: .intercity, size: z)
                DS.LineChip(line: "SPR", mode: .sprinter, size: z)
                DS.LineChip(line: "1", mode: .tram, size: z)
                DS.LineChip(line: "F1", mode: .ferry, size: z)
                DS.LineChip(line: "306", mode: .bus, size: z, state: .planned)
                DS.LineChip(line: "IC", mode: .intercity, size: z, state: .cancelled)
            }
        }
        label("widget: tinted · clear")
        DSFlow(spacing: 6, lineSpacing: 6) {
            DS.LineChip(line: "306", mode: .bus, widget: .tinted)
            DS.LineChip(line: "IC", mode: .intercity, widget: .tinted)
            DS.LineChip(line: "306", mode: .bus, widget: .clear).padding(4).background(Color.gray, in: RoundedRectangle(cornerRadius: 8))
        }
        label("tags")
        DSFlow(spacing: 6, lineSpacing: 6) {
            DS.Tag(text: "Fastest", kind: .fastest); DS.Tag(text: "Surest", kind: .surest); DS.Tag(text: "Often full", kind: .full)
            DS.Tag(text: "Tight change", kind: .tight); DS.Tag(text: "Cancelled", kind: .cancelled)
        }
        label("DSLinePill (old name)")
        DSFlow(spacing: 6, lineSpacing: 6) { DSLinePill(line: "306", train: false); DSLinePill(line: "IC", train: true); DSLinePill(line: "SPR", train: true) }
    }

    @ViewBuilder private var cards: some View {
        label("trip card · hero")
        DS.TripCard(leave: "07:12", arrive: "08:58", legs: way, role: .hero, header: "Fastest way to BUas", inText: "in 9 min", duration: "1 h 46",
                    change: "Den Bosch", changeMinutes: 6, tag: ("Fastest", .fastest), action: DS.Action(title: "Take this trip", icon: "bell") {})
        label("trip card · option, selected")
        DS.TripCard(leave: "07:12", arrive: "08:58", legs: way, duration: "1 h 46", note: "Change at Den Bosch · 6 min", change: "Den Bosch",
                    changeMinutes: 6, selected: true, tag: ("Surest", .surest))
        label("trip rows")
        DS.RowGroup {
            DS.TripRow(leave: "07:42", arrive: "09:28", legs: way2, duration: "1 h 46", note: "Change 4 min")
            DS.Divider()
            DS.TripRow(leave: "08:12", arrive: "09:58", legs: way2, duration: "1 h 46", note: "Change 2 min", warn: true, selected: true)
            DS.Divider()
            DS.TripRow(leave: "08:42", arrive: "10:28", legs: way2, duration: "1 h 46", note: "Change 4 min")
        }
        label("stop rows")
        DS.RowGroup {
            DS.StopRow(name: "Veghel, Bolkenplein", walk: "5 min walk", lines: [.ride("305", .bus), .ride("306", .bus)], leave: "07:12", tag: ("Fastest", .fastest))
            DS.Divider()
            DS.StopRow(name: "Veghel, Oprit N265", walk: "17 min walk", lines: [.ride("305", .bus), .ride("306", .bus)], leave: "07:01")
        }
        label("map cards")
        DSFlow(spacing: DS.s8, lineSpacing: DS.s8) {
            DS.MapCard(kind: .stop, lines: [.ride("306", .bus), .ride("305", .bus)], main: "leave 07:12 · 5 min walk", sub: "there 08:58")
            DS.MapCard(kind: .vehicle, lines: [.ride("306", .bus)], title: "to Eindhoven", main: "live · 2 min late · Bolkenplein", sub: "07:14")
        }
    }

    @ViewBuilder private var sheets: some View {
        label("sheet, pushed inside itself")
        DS.Sheet(title: "Bolkenplein", back: {}, close: {}) {
            DS.Segmented(options: ["Times", "Map"], selected: $seg)
            DS.TripRow(leave: "07:12", arrive: "08:58", legs: way2, duration: "1 h 46", note: "Change 6 min")
            DS.TripRow(leave: "07:42", arrive: "09:28", legs: way2, duration: "1 h 46", note: "Change 4 min")
            DS.Button(title: "Take the 07:12", icon: "bell") {}
        }
        .frame(height: 360)
        .clipShape(RoundedRectangle(cornerRadius: DS.sheetRadius, style: .continuous))
        label("banners and toast")
        DS.Banner(kind: .info, text: "Works on the IC tonight: buses from Den Bosch", action: DS.Action(title: "Details") {})
        DS.Banner(kind: .warning, text: "No headphones: the alarm will only buzz", action: DS.Action(title: "Out loud") {})
        DS.Banner(kind: .danger, text: "Your 07:12 is cancelled", action: DS.Action(title: "Next one") {})
        DS.Toast(text: "Trip cleared", undo: {}, seconds: 3600)
    }

    @ViewBuilder private var states: some View {
        label("empty")
        DS.EmptyState(icon: "bus", title: "No buses from here before 05:32", text: "The last way home left at 00:19.",
                      action: DS.Action(title: "Plan for the morning") {})
            .background(DS.surface, in: RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous))
        label("loading")
        DS.LoadingState(rows: 3, title: "Finding the ways there…")
            .background(DS.surface, in: RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous))
        label("error")
        DS.ErrorState(text: "No connection", age: "07:01", retry: {})
            .background(DS.surface, in: RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous))
        DS.ErrorState(text: "Couldn’t get this stop’s times just now. The alarm still works.", icon: "exclamationmark.triangle", retry: {})
            .background(DS.surface, in: RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous))
    }

    /// (0.54.10, H3) The trip line with you in each demo state: the design's trip (late bus, tight change), a late
    /// train, a short train, a cancelled one with the next way, one that ends early, nothing known about how busy.
    private var hereLine: some View {
        let now: Double = (Date().timeIntervalSince1970 / 60).rounded(.down) * 60
        return VStack(alignment: .leading, spacing: DS.s24) {
            ForEach(HereLine.Demo.allCases, id: \.self) { s in
                let d: HereLine.DemoTrip = HereLine.demo(s, now: now, fmt: { Fmt.hhmm(Date(timeIntervalSince1970: $0)) })
                VStack(alignment: .leading, spacing: DS.s8) {
                    label(s.rawValue)
                    HereLineView(legs: d.legs, end: d.end, place: d.place, tight: d.tight, next: d.next, onAnother: { _ in })
                }
                .dsCard()
            }
        }
    }

    private func dockMain(_ title: String, _ lines: [DSWords.Leg], _ status: String, warn: Bool = false, fill: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            DSFlow(spacing: 6, lineSpacing: 3) {
                Text(title).font(DS.bodyStrong).monospacedDigit().foregroundStyle(fill ? DS.onAccent : DS.text).lineLimit(1)
                ForEach(Array(lines.enumerated()), id: \.offset) { _, l in DS.LineChip(line: l.line, mode: l.mode, size: .s) }
            }
            Text(status).font(DS.footnoteStrong).monospacedDigit().foregroundStyle(fill ? DS.onAccent : warn ? DS.warning : DS.accentText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: DS.hit, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(DSWords.dock(title: title, status: status))
    }

    /// The docks as the real one draws them: words capped at xxLarge (`TripDockBar`).
    private var dock: some View {
        VStack(alignment: .leading, spacing: DS.s16) { docks }.dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    @ViewBuilder private var docks: some View {
        let both: [DSWords.Leg] = [.ride("306", .bus), .ride("IC", .intercity)]
        label("picked")
        DS.Dock(onClear: {}) { dockMain("07:12 → 08:58", both, "Leave at 07:12 · tomorrow") } control: { EmptyView() } extra: { EmptyView() }
        label("watching")
        DS.Dock(onClear: {}) { dockMain("07:12 → 08:58", both, "Leave in 9 min · watching for the 306") } control: { DS.DockPill(title: "I’m on it") {} } extra: { EmptyView() }
        label("leave soon (fill)")
        DS.Dock(tone: .fill, onClear: {}) { dockMain("07:12 → 08:58", both, "Leave now · 5 min walk to Bolkenplein", fill: true) } control: { DS.DockPill(title: "I’m on it", tone: .fill) {} } extra: { EmptyView() }
        label("boarding")
        DS.Dock(onClear: {}) { dockMain("On the 306?", [.ride("306", .bus)], "Checking… it starts by itself", warn: true) } control: { DS.DockPill(title: "Yes") {} } extra: { EmptyView() }
        label("missed · next")
        DS.Dock(onClear: {}) { dockMain("07:12 has left", [.ride("306", .bus)], "Next 07:42 · there 09:28", warn: true) } control: { DS.DockPill(title: "Take 07:42") {} } extra: { EmptyView() }
    }
}

#Preview("Buttons") { DSGallery(page: "buttons") }
#Preview("Chips") { DSGallery(page: "chips") }
#Preview("Cards") { DSGallery(page: "cards") }
#Preview("Sheets") { DSGallery(page: "sheets") }
#Preview("States") { DSGallery(page: "states") }
#Preview("Dock") { DSGallery(page: "dock") }
#Preview("H3 line") { DSGallery(page: "hereline") }
