import SwiftUI

/// (0.52.1) What NS says about the trains of a ride or trip, one line each (`NSStore.noticeLines`, words from
/// `TrainNotice`): "Ends at Tilburg (broken-down train) — you need another train to Breda" in the warning colour when it
/// cuts your ride short, with "Find another way" (planned again from here and now, `GoStore.anotherWay`) while a trip is
/// open and not riding yet. Nothing at all when NS says nothing.
struct TrainNoticeLines: View {
    let rides: [Ride]
    /// Your ride: each train's exit is where you get off it. False: a board's row (no exit).
    var yours = true
    /// The ink on a filled dock (else the warning colour or the secondary one).
    var ink: Color? = nil
    /// Offer "Find another way" here.
    var action = true
    /// At most this many lines.
    var limit = 3
    /// Only "Find another way" (the dock: its lines are in the bar, the button under it).
    var onlyAction = false
    @ObservedObject private var ns = NSStore.shared

    private var lines: [NSStore.NoticeLine] {
        let all: [NSStore.NoticeLine] = rides.filter(\.isTrain).flatMap { r in
            ns.noticeLines(r, exit: yours ? Fmt.place(r.toStop) : nil)
        }
        return Array(all.prefix(limit))
    }

    var body: some View {
        let ls: [NSStore.NoticeLine] = lines
        let cut: NSStore.NoticeLine? = action && yours && GoStore.shared.canFindAnother
            ? ls.first(where: { $0.kind == .endsEarly && $0.cut != .no }) : nil
        if !ls.isEmpty && (!onlyAction || cut != nil) {
            VStack(alignment: .leading, spacing: 4) {
                if !onlyAction { ForEach(ls) { l in TrainNoticeRow(line: l, ink: ink) } }
                if let c = cut {
                    Button { withAnimation(DS.quick) { GoStore.shared.anotherWay(avoid: c.num) } } label: {
                        Label(TrainNotice.dutch(Locale.preferredLanguages) ? "Zoek een andere weg" : "Find another way",
                              systemImage: "arrow.triangle.branch")
                            .font(DS.subStrong).foregroundStyle(ink ?? DS.accentText)
                            .frame(minHeight: DS.hit, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Plans again from here, now, without this train")
                }
            }
        }
    }

}

/// One line of what NS says about a train.
struct TrainNoticeRow: View {
    let line: NSStore.NoticeLine
    var ink: Color? = nil
    var body: some View {
        Label {
            Text(line.text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: line.warn ? "exclamationmark.triangle.fill" : "info.circle")
        }
        .font(line.warn ? DS.footnoteStrong : DS.footnote)
        .foregroundStyle(ink ?? (line.warn ? DS.warning : DS.secondary))
        .accessibilityElement(children: .combine)
    }
}

/// (0.52.1) A station board's train row: what NS says about it ("Ends at Tilburg (broken-down train)"), by its planned
/// time and where it goes. One line.
struct TrainBoardNotice: View {
    let d: DepartureGroups.Departure
    @ObservedObject private var ns = NSStore.shared
    var body: some View {
        if let code = NSStore.railCode(stopId: d.stopId, name: d.stopName, lat: nil, lon: nil),
           let l = ns.boardLines(code: code, planned: d.scheduled, headsign: d.headsign).first {
            TrainNoticeRow(line: l)
        }
    }
}
