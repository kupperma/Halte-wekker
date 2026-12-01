import SwiftUI

// (0.44.0, overhaul phase 1) The DS library: one set of parts with the same names and props as Android's (ui/ds).
// Every part: a hit area of at least 44 pt, AA text in light and dark, Dynamic Type without cutting numbers, and the
// VoiceOver words from `DSWords` (docs/ds-label-vectors.json). Only tokens (Design.swift, Shared/Tokens.swift).

extension DS {
    enum ButtonKind: String, CaseIterable { case primary, secondary, text, danger, round }
    enum ButtonSize: String, CaseIterable { case regular, small }
    enum ButtonState: String, CaseIterable { case enabled, disabled, loading }

    /// Button(kind, size, icon, state, hold). One primary per screen: the trip's main action ("Take this trip").
    /// Regular is 56 pt tall, small 44; round is a 44 pt circle with only its icon (its title is what VoiceOver says).
    /// `hold`: hold to confirm for that many seconds (a sleepy tap never stops the alarm).
    struct Button: View {
        let title: String
        var kind: ButtonKind = .primary
        var size: ButtonSize = .regular
        var icon: String? = nil
        var state: ButtonState = .enabled
        var hold: Double? = nil
        /// Fill the width (regular buttons only by default).
        var full: Bool? = nil
        var lines = 1
        /// The label's colour instead of the kind's (kept for the old quiet button's accent words, until phase 4).
        var tint: Color? = nil
        let action: () -> Void

        private var height: CGFloat { size == .small ? DS.hit : DS.cta }
        private var fills: Bool { full ?? (size == .regular && kind != .text) }

        private var fg: Color {
            if state == .disabled { return DS.secondary }
            if let tint { return tint }
            switch kind {
            case .primary: return DS.onAccent
            case .secondary, .round: return DS.text
            case .text: return DS.accentText
            case .danger: return DS.danger
            }
        }
        private var bg: Color {
            if state == .disabled { return kind == .text ? .clear : DS.surface3 }
            switch kind {
            case .primary: return DS.accent
            case .secondary: return DS.surface3
            case .text: return .clear
            case .danger: return DS.dangerSoft
            case .round: return DS.surface
            }
        }

        var body: some View {
            if let hold, kind != .round {
                DSHoldButton(title: title, seconds: hold, icon: icon, fill: kind == .danger ? DS.dangerSoft : DS.surface3, action: action)
                    .accessibilityLabel(DSWords.hold(title: title))
            } else if kind == .round {
                SwiftUI.Button(action: action) {
                    Image(systemName: icon ?? "circle").font(DS.icon(DS.iconM)).foregroundStyle(fg)
                        .frame(width: DS.hit, height: DS.hit)
                        .background(bg, in: Circle())
                        .dsFloat()
                }
                .buttonStyle(DSPressStyle())
                .disabled(state != .enabled)
                .accessibilityLabel(title)
            } else {
                SwiftUI.Button(action: action) { label }
                    .buttonStyle(DSPressStyle())
                    .disabled(state != .enabled)
                    .accessibilityLabel(title)
                    .accessibilityValue(state == .loading ? "Loading" : "")
            }
        }

        private var label: some View {
            HStack(spacing: DS.s8) {
                if state == .loading {
                    ProgressView().controlSize(.small).tint(fg)
                } else if let icon {
                    Image(systemName: icon).font(DS.icon(size == .small ? 17 : DS.iconM)).accessibilityHidden(true)
                }
                Text(title).font(size == .small ? DS.subStrong : DS.bodyStrong).monospacedDigit()
                    .lineLimit(lines).minimumScaleFactor(0.8).multilineTextAlignment(.center)
            }
            .foregroundStyle(fg)
            .padding(.horizontal, size == .small ? DS.s16 : DS.s20)
            .padding(.vertical, lines > 1 ? 6 : 0)
            .frame(maxWidth: fills ? .infinity : nil, minHeight: height)
            .background(bg, in: Capsule())
            .opacity(state == .disabled ? 0.55 : 1)
            .shadow(color: kind == .primary && state == .enabled ? DS.accent.opacity(0.35) : .clear, radius: 9, y: 6)
            .frame(minWidth: DS.hit, minHeight: DS.hit)
            .contentShape(Capsule())
        }
    }
}
