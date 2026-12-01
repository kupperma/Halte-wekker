import SwiftUI
import UIKit

/// The new look's design tokens (0.19): colours, type, shapes and spacing. Every new screen uses only these.
/// Light values from the design; dark ones derived to keep the same contrast (text ≥ WCAG AA on its surface).
enum DS {
    // MARK: colours

    /// A colour that follows the phone's light or dark setting.
    static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(rgb: dark) : UIColor(rgb: light) })
    }

    /// (0.44.0) A colour from the token file (design/tokens.json → Shared/Tokens.swift), light and dark.
    static func token(_ k: KeyPath<HWTokens.Palette, UInt32>) -> Color { dynamic(HWTokens.light[keyPath: k], HWTokens.dark[keyPath: k]) }

    static let text = token(\.text)
    static let secondary = token(\.secondary)
    /// Cards and sheets.
    static let surface = token(\.surface)
    /// Grouped rows inside a card, the page behind lists.
    static let surface2 = token(\.surface2)
    /// Quiet buttons and chips. (0.44.0: no longer the page's colour.)
    static let surface3 = token(\.surface3)
    static let divider = token(\.divider)
    /// The one accent: fills (white text on it, 5.3:1).
    static let accent = token(\.accent)
    /// The accent as text or an icon on a surface.
    static let accentText = token(\.accentText)
    static let accentSoft = token(\.accentSoft)
    static let accentSoftText = token(\.accentSoftText)
    /// Late, cancelled, a tight change.
    static let warning = token(\.warning)
    static let warningSoft = token(\.warningSoft)
    /// (0.44.0) The one red: stop, remove, an error (replaces the four reds used before).
    static let danger = token(\.danger)
    static let dangerSoft = token(\.dangerSoft)
    static let onAccent = token(\.onAccent)
    /// A toast: dark on light, light on dark.
    static let toast = token(\.toast)
    static let onToast = token(\.onToast)
    static let toastAction = token(\.toastAction)

    // line chips, by mode (0.44.0: from the token file; dark text on the bus and the sprinter, 5.1:1 and 5.0:1)
    /// A train: the intercity's indigo (a sprinter's is `sprinter`; `mode` picks by the line).
    static let train = modeFill(HWTokens.intercity)
    static let sprinter = modeFill(HWTokens.sprinter)
    static let bus = modeFill(HWTokens.bus)
    static let tram = modeFill(HWTokens.tram)
    static let ferry = modeFill(HWTokens.ferry)
    static func modeFill(_ m: HWTokens.Mode) -> Color { dynamic(m.fill, m.fillDark) }

    // "Next trip first" (0.19.1, concept B): dark-first, the same tokens plus these two
    /// The page behind its cards: the week view and the bottom bar (the map's dark ground).
    static let page = token(\.page)
    /// The walk and wait parts of a leg bar (a shape, ≥ 3:1 on the card: 3.2:1 light, 3.5:1 dark).
    static let legQuiet = token(\.legQuiet)

    /// The pill colour for a line: a bus, a train (a sprinter cyan, else indigo, by its line: `VehicleKind`), or (by
    /// the live data's mode name) tram, metro or ferry.
    static func mode(train: Bool, mode: String = "", line: String = "") -> Color {
        let m = mode.uppercased()
        if m.contains("TRAM") || m.contains("SUBWAY") || m.contains("METRO") { return tram }
        if m.contains("FERRY") { return ferry }
        guard train else { return bus }
        return VehicleKind.of(mode: "RAIL", line: line, isTrain: true) == .sprinter ? sprinter : DS.train
    }

    /// (0.44.0) The token mode for a line (the same choice as `mode`).
    static func chipMode(train: Bool, mode: String = "", line: String = "") -> DSWords.Mode {
        let m = mode.uppercased()
        if m.contains("TRAM") || m.contains("SUBWAY") || m.contains("METRO") { return .tram }
        if m.contains("FERRY") { return .ferry }
        guard train else { return .bus }
        return VehicleKind.of(mode: "RAIL", line: line, isTrain: true) == .sprinter ? .sprinter : .intercity
    }
    static func tokens(_ m: DSWords.Mode) -> HWTokens.Mode {
        switch m {
        case .bus: return HWTokens.bus
        case .intercity: return HWTokens.intercity
        case .sprinter: return HWTokens.sprinter
        case .tram: return HWTokens.tram
        case .ferry: return HWTokens.ferry
        }
    }
    /// (0.44.0) The text on a line's chip: dark on the bus orange and the sprinter cyan, white on the rest.
    static func onMode(train: Bool, mode: String = "", line: String = "") -> Color {
        Color(hex: tokens(chipMode(train: train, mode: mode, line: line)).text)
    }

    // MARK: type (system font; text styles so Dynamic Type works)

    static let largeTitle = Font.system(.title, design: .default, weight: .bold)
    static let title = Font.system(.title2, design: .default, weight: .bold)
    static let headline = Font.system(.headline, design: .default, weight: .bold)
    static let body = Font.system(.body, design: .default, weight: .regular)
    static let bodyStrong = Font.system(.body, design: .default, weight: .semibold)
    static let callout = Font.system(.callout, design: .default, weight: .regular)
    static let calloutStrong = Font.system(.callout, design: .default, weight: .semibold)
    static let sub = Font.system(.subheadline, design: .default, weight: .regular)
    static let subStrong = Font.system(.subheadline, design: .default, weight: .semibold)
    static let footnote = Font.system(.footnote, design: .default, weight: .regular)
    static let footnoteStrong = Font.system(.footnote, design: .default, weight: .semibold)
    static let caption = Font.system(.caption, design: .default, weight: .bold)
    /// Big numbers (times, countdowns): rounded; always with `.monospacedDigit()`.
    static let bigNumber = Font.system(.title2, design: .rounded, weight: .bold)
    /// The one big number of a screen (the next trip's countdown): rounded, at a size the view scales with
    /// `@ScaledMetric`; always with `.monospacedDigit()`.
    static func hero(_ size: CGFloat) -> Font { .system(size: size, weight: .bold, design: .rounded) }

    // MARK: shapes and spacing

    static let cardRadius = CGFloat(HWTokens.radius_card)
    /// (0.44.0) Kept for the old callers until phase 4: now the dock's radius (the plan drops the 22 card).
    static let cardRadiusSmall = CGFloat(HWTokens.radius_dock)
    static let chipRadius = CGFloat(HWTokens.radius_group)
    static let groupRadius = CGFloat(HWTokens.radius_group)
    static let dockRadius = CGFloat(HWTokens.radius_dock)
    static let fieldRadius = CGFloat(HWTokens.radius_field)
    static let pillRadius = CGFloat(HWTokens.radius_pill)
    static let sheetRadius = CGFloat(HWTokens.radius_sheet)
    /// Inner radius = outer radius − padding.
    static func inner(_ outer: CGFloat, padding: CGFloat) -> CGFloat { max(4, outer - padding) }

    static let s4 = CGFloat(HWTokens.space_s4), s8 = CGFloat(HWTokens.space_s8), s12 = CGFloat(HWTokens.space_s12)
    static let s16 = CGFloat(HWTokens.space_s16), s20 = CGFloat(HWTokens.space_s20), s24 = CGFloat(HWTokens.space_s24)
    static let s32 = CGFloat(HWTokens.space_s32)
    /// The side margin over the map (0.44.0: 12 → 16).
    static let edge = CGFloat(HWTokens.space_edge)
    static let hit = CGFloat(HWTokens.space_hit)
    static let cta = CGFloat(HWTokens.space_cta)

    /// Icon sizes (SF Symbols at weight 600, semibold).
    static let iconS = CGFloat(HWTokens.icon_s), iconM = CGFloat(HWTokens.icon_m), iconL = CGFloat(HWTokens.icon_l)
    static func icon(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold) }

    /// The big number (34 rounded bold, the large title's text style so it follows Dynamic Type).
    static let number = Font.system(.largeTitle, design: .rounded, weight: .bold)

    // MARK: motion: short, eased, for feedback only
    static let press = Animation.easeOut(duration: HWTokens.motion_press.ms / 1000)
    static let quick = Animation.easeOut(duration: HWTokens.motion_quick.ms / 1000)
    static let move = Animation.spring(response: HWTokens.motion_move.ms / 1000, dampingFraction: HWTokens.motion_move.damping)
    static let morph = Animation.spring(response: HWTokens.motion_morph.ms / 1000, dampingFraction: HWTokens.motion_morph.damping)
}

/// The window's light or dark: the new home follows the phone, the screens still in the old look stay dark. (Set on
/// the window as well as by `preferredColorScheme`, which doesn't always let go of a forced dark when given nil.)
@MainActor
enum WindowStyle {
    static func apply(dark: Bool) {
        for scene in UIApplication.shared.connectedScenes {
            guard let ws = scene as? UIWindowScene else { continue }
            for w in ws.windows { w.overrideUserInterfaceStyle = dark ? .dark : .unspecified }
        }
    }
}

private extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(red: CGFloat((rgb >> 16) & 0xff) / 255, green: CGFloat((rgb >> 8) & 0xff) / 255, blue: CGFloat(rgb & 0xff) / 255, alpha: 1)
    }
}

extension View {
    /// A card: the surface, the radius and one soft shadow.
    func dsCard(radius: CGFloat = DS.cardRadius, padding: CGFloat = DS.s16) -> some View {
        self.padding(padding)
            .background(DS.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .dsElevation(HWTokens.elevation_e2)
    }

    /// Something floating over the map (search field, chips, round buttons): a lighter shadow.
    func dsFloat() -> some View { dsElevation(HWTokens.elevation_e1) }

    /// (0.44.0) One of the token file's elevations: e0 flat, e1 float, e2 card, e3 dock and sheet.
    func dsElevation(_ e: HWTokens.Elevation) -> some View {
        shadow(color: .black.opacity(e.opacity), radius: CGFloat(e.blur), y: CGFloat(e.y))
    }
}

/// A line's pill: "IC", "306", in its mode's colour. (0.44.0: the DS line chip; kept as a name for its callers.)
struct DSLinePill: View {
    let line: String
    let train: Bool
    var mode: String = ""
    var body: some View { DS.LineChip(line: line, train: train, mode: mode) }
}

/// The main button of a screen: 56 pt, accent filled. (0.44.0: the DS button, primary.)
struct DSPrimaryButton: View {
    let title: String
    var icon: String? = nil
    var lines = 1
    let action: () -> Void
    var body: some View { DS.Button(title: title, kind: .primary, icon: icon, lines: lines, action: action) }
}

/// A short squash on press: the feedback that a tap landed.
struct DSPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? CGFloat(HWTokens.motion_press.scale) : 1)
            .animation(DS.press, value: configuration.isPressed)
    }
}

/// A grey placeholder row while something loads.
struct DSSkeletonRow: View {
    @State private var dim = false
    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: DS.pillRadius).frame(width: 38, height: 18)
            RoundedRectangle(cornerRadius: 4).frame(height: 14)
            RoundedRectangle(cornerRadius: 4).frame(width: 46, height: 14)
        }
        .foregroundStyle(DS.surface3)
        .opacity(dim ? 0.55 : 1)
        .padding(.vertical, 6)
        .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { dim = true } }
        .accessibilityHidden(true)
    }
}
