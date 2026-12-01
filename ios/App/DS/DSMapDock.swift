import SwiftUI

extension DS {
    enum MapCardKind: String, CaseIterable { case stop, vehicle, friend }

    /// MapCard(stop | vehicle | friend, lines, leave, arrive): the small card beside a pin. The card is a button, read
    /// before its pin.
    struct MapCard: View {
        var kind: MapCardKind = .stop
        var lines: [DSWords.Leg] = []
        /// "to Eindhoven" (a vehicle), a friend's name.
        var title: String? = nil
        /// "leave 07:12 · 5 min walk", "live · 2 min late · Bolkenplein".
        let main: String
        /// "there 08:58".
        var sub: String? = nil
        var action: () -> Void = {}

        private var words: String {
            var parts: [String] = []
            if !lines.isEmpty { parts.append(DSWords.list(lines.map { DSWords.chip(line: $0.line, mode: $0.mode) })) }
            if let title { parts.append(title) }
            parts.append(main)
            if let sub { parts.append(sub) }
            return parts.joined(separator: ", ")
        }

        var body: some View {
            SwiftUI.Button(action: action) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, l in LineChip(line: l.line, mode: l.mode, size: .s) }
                        if let title { Text(title).font(DS.subStrong).foregroundStyle(DS.text).lineLimit(1) }
                    }
                    Text(main).font(kind == .stop ? DS.footnoteStrong : DS.footnote).monospacedDigit()
                        .foregroundStyle(kind == .stop ? DS.text : DS.secondary).fixedSize(horizontal: false, vertical: true)
                    if let sub { Text(sub).font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary) }
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .frame(minWidth: DS.hit, minHeight: DS.hit, alignment: .leading)
                .background(DS.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .dsElevation(HWTokens.elevation_e1)
            }
            .buttonStyle(DSPressStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(words)
            .accessibilityAddTraits(.isButton)
            .accessibilitySortPriority(1)
        }
    }

    enum DockTone: String, CaseIterable { case plain, fill }

    /// Dock(state, the trip; open, onIt, takeNext, clear): the bar the trip you picked lives in (0.43.5's trip dock,
    /// `TripDockBar`, draws itself in this). Radius 22, a handle, × to clear; its padding and float shadow as 0.43.5
    /// (phase 2 moves it to e3 when it goes over every sheet). What it says and does stays the dock's (`TripDock`):
    /// this is only its shape.
    struct Dock<Main: View, Control: View, Extra: View>: View {
        var tone: DockTone = .plain
        var clearLabel = "Clear this trip. This stops the watching."
        var onClear: (() -> Void)? = nil
        @ViewBuilder let main: Main
        @ViewBuilder let control: Control
        @ViewBuilder let extra: Extra

        var body: some View {
            let ink: Color = tone == .fill ? DS.onAccent : DS.secondary
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    main
                    control
                    if let onClear {
                        SwiftUI.Button(action: onClear) {
                            Image(systemName: "xmark").font(.body.weight(.bold)).foregroundStyle(ink)
                                .frame(width: DS.hit, height: DS.hit).contentShape(Rectangle())
                        }
                        .buttonStyle(DSPressStyle())
                        .accessibilityLabel(clearLabel)
                    }
                }
                extra
            }
            .padding(.leading, 14).padding(.trailing, 4).padding(.vertical, 8)
            .background(tone == .fill ? DS.accent : DS.surface, in: RoundedRectangle(cornerRadius: DS.dockRadius, style: .continuous))
            .overlay(alignment: .top) {
                Capsule().fill((tone == .fill ? DS.onAccent : DS.secondary).opacity(0.4)).frame(width: 36, height: 4).padding(.top, 4)
                    .accessibilityHidden(true)
            }
            .dsElevation(HWTokens.elevation_e1)
        }
    }

    /// The dock's own pill button ("I'm on it", "Take 07:42"): 40 pt tall inside a 44 pt hit area.
    struct DockPill: View {
        let title: String
        var hint: String = ""
        var tone: DockTone = .plain
        let action: () -> Void
        var body: some View {
            SwiftUI.Button(action: action) {
                Text(title).font(DS.subStrong).monospacedDigit().foregroundStyle(tone == .fill ? DS.accent : DS.onAccent).lineLimit(1).fixedSize()
                    .padding(.horizontal, 14).frame(minHeight: 40)
                    .background(tone == .fill ? DS.onAccent : DS.accent, in: Capsule())
                    .frame(minHeight: DS.hit).contentShape(Rectangle())
            }
            .buttonStyle(DSPressStyle())
            .accessibilityHint(hint)
        }
    }
}
