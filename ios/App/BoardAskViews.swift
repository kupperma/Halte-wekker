import CoreLocation
import SwiftUI

/// (0.52.5) The buses and trains the home map has around you just now, how far each is from you and its next stop,
/// and whether you move like a bus or train: what the dock's "On the 306 now?" and its short list read (`BoardAsk`),
/// and the map's card. Only what the home map already has; nothing is fetched for it.
@MainActor
final class DockNearby: ObservableObject {
    static let shared = DockNearby()
    @Published private(set) var vehicles: [BoardAsk.Vehicle] = []
    @Published private(set) var nextStops: [String: String] = [:]
    @Published private(set) var moving = false
    @Published private(set) var at: Date?

    /// s: older than this, it says nothing (the map went off screen).
    static let fresh: TimeInterval = 90

    func set(_ v: [BoardAsk.Vehicle], stops: [String: String], moving m: Bool) {
        vehicles = v; nextStops = stops; moving = m; at = Date()
    }

    func freshVehicles(now: Date) -> [BoardAsk.Vehicle] {
        guard let a = at, now.timeIntervalSince(a) <= Self.fresh else { return [] }
        return vehicles
    }

    func freshMoving(now: Date) -> Bool {
        guard let a = at, now.timeIntervalSince(a) <= Self.fresh else { return false }
        return moving
    }
}

/// (0.52.5) What the dock asks: "On the 306 now?" with one green "Yes, I'm on it" (the one primary action in the
/// dock) and "I'm on another bus"; or "Which one are you on?", the nearest 2 or 3, each one tap. Inside the dock, never
/// a sheet over it. `back`: the list opened by hand goes back to the dock as it was.
struct BoardAskBlock: View {
    let prompt: BoardAsk.Prompt
    let own: BoardAsk.Vehicle
    let rows: [BoardAsk.Row]
    let yes: () -> Void
    let pick: (BoardAsk.Row) -> Void
    let another: () -> Void
    var back: (() -> Void)? = nil
    /// (0.54.0) The words of "I'm on another bus" and Back: the D6 dock has no green words (`DS.text` there).
    var ink: Color = DS.accentText

    var body: some View {
        VStack(alignment: .leading, spacing: DS.s8) {
            if prompt == .confirm {
                Text(BoardAsk.question(line: own.isTrain ? Transit.trainLabel(own.line) : own.line, isTrain: own.isTrain))
                    .font(DS.title).foregroundStyle(DS.text).fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                DSPrimaryButton(title: BoardAsk.yes, icon: own.isTrain ? "tram.fill" : "bus.fill", action: yes)
                Button(action: another) {
                    Text(BoardAsk.another(isTrain: own.isTrain)).font(DS.subStrong).foregroundStyle(ink)
                        .frame(maxWidth: .infinity, minHeight: DS.hit, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows the buses and trains around you")
            } else if prompt == .pick {
                Text(BoardAsk.pickTitle).font(DS.headline).foregroundStyle(DS.text).accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { k, r in
                        if k > 0 { Divider().overlay(DS.divider) }
                        row(r)
                    }
                }
                if let back {
                    Button(BoardAsk.back, action: back)
                        .font(DS.subStrong).foregroundStyle(ink)
                        .frame(minWidth: DS.hit, minHeight: DS.hit, alignment: .leading)
                }
            }
        }
        .padding(.trailing, 10)
        .padding(.vertical, 4)
    }

    private func row(_ r: BoardAsk.Row) -> some View {
        let v = r.vehicle
        let line: String = v.isTrain ? Transit.trainLabel(v.line) : v.line
        let title: String = BoardAsk.rowTitle(line: line, isTrain: v.isTrain, headsign: v.headsign)
        let detail: String = BoardAsk.rowDetail(metres: v.metres, yours: r.yours)
        return Button { pick(r) } label: {
            HStack(spacing: DS.s12) {
                DSLinePill(line: line.isEmpty ? (v.isTrain ? "NS" : "?") : line, train: v.isTrain).frame(width: 46, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(DS.bodyStrong).foregroundStyle(DS.text).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    if !detail.isEmpty { Text(detail).font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary) }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(DS.secondary)
            }
            .padding(.vertical, 6)
            .frame(minHeight: DS.hit)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(detail.isEmpty ? title : "\(title), \(detail)")
        .accessibilityHint(BoardAsk.onThisOne)
        .accessibilityAddTraits(.isButton)
    }
}

/// (0.52.5) A bus or train tapped on the home map: a small card over the map (not a sheet), its line, where it is and
/// its next stop, "I'm on this one" when it could be yours (green, the card's one primary action), "Where it goes"
/// for its live sheet, and × (44 pt).
struct VehicleCard: View {
    let line: String
    let isTrain: Bool
    let detail: String
    let onIt: (() -> Void)?
    let more: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.s12) {
            HStack(alignment: .top, spacing: DS.s12) {
                DSLinePill(line: line.isEmpty ? (isTrain ? "NS" : "?") : line, train: isTrain)
                VStack(alignment: .leading, spacing: 2) {
                    Text(BoardAsk.rowTitle(line: line, isTrain: isTrain, headsign: "")).font(DS.headline).foregroundStyle(DS.text)
                    if !detail.isEmpty {
                        Text(detail).font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 4)
                Button(action: close) {
                    Image(systemName: "xmark").font(.body.weight(.bold)).foregroundStyle(DS.secondary)
                        .frame(width: DS.hit, height: DS.hit).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            if let onIt {
                DSPrimaryButton(title: BoardAsk.onThisOne, icon: isTrain ? "tram.fill" : "bus.fill", action: onIt)
            }
            Button(action: more) {
                Text("Where it goes").font(DS.subStrong).foregroundStyle(DS.accentText)
                    .frame(maxWidth: .infinity, minHeight: DS.hit, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Its live position and next stops")
        }
        .padding(DS.s16)
        .background(DS.surface, in: RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous))
        .dsFloat()
        .padding(.horizontal, DS.edge)
    }
}
