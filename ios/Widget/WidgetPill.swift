import SwiftUI
import WidgetKit

/// 0.42.19: a line's pill that reads in every look of the home and lock screen. In full colour: the line's colour with
/// white text, as in the app. Tinted, clear or on the lock screen (`widgetRenderingMode` accented or vibrant) a fill
/// and white text come out as one grey block ("an empty grey rectangle"), so there it's an outline with the line in the
/// primary colour, both in the accent group (`widgetAccentable`).
struct WidgetLinePill: View {
    let text: String
    let fill: Color
    /// (0.44.0) The text on the fill: dark on the bus and the sprinter (`LiveLook.pillText`).
    var ink: Color = .white
    var size: CGFloat = 12
    var radius: CGFloat = 5
    var minWidth: CGFloat = 32
    var minHeight: CGFloat = 18
    var hPad: CGFloat = 5
    var vPad: CGFloat = 0
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let label = Text(text)
            .font(.system(size: size, weight: .bold)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.7)
            .padding(.horizontal, hPad).padding(.vertical, vPad)
            .frame(minWidth: minWidth, minHeight: minHeight)
        if mode == .fullColor {
            label.foregroundStyle(ink)
                .background(fill, in: shape)
        } else {
            label.foregroundStyle(.primary)
                .overlay(shape.strokeBorder(.primary, lineWidth: 1.5))
                .widgetAccentable()
        }
    }
}
