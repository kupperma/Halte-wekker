import SwiftUI
import WidgetKit

extension DS {
    enum ChipSize: String, CaseIterable { case s, m, l }
    enum ChipState: String, CaseIterable { case live, planned, cancelled }
    /// How a widget draws it: full colour, tinted (an outline in the tint) or clear (a white outline).
    enum ChipWidget: String, CaseIterable { case full, tinted, clear }

    /// LineChip(line, mode, size, state): "306" on the bus orange, "IC" on NS blue. Filled when live, an outline when
    /// planned, grey and struck through when cancelled. Dark text on the bus and the sprinter (5.1:1, 5.0:1), white on
    /// the rest. It never shrinks below its number: at large text the row around it wraps.
    struct LineChip: View {
        let line: String
        var mode: DSWords.Mode = .bus
        var size: ChipSize = .m
        var state: ChipState = .live
        var widget: ChipWidget = .full
        @ScaledMetric(relativeTo: .caption) private var scale: CGFloat = 1

        /// The chip for a line, its mode chosen as `DS.mode` chooses the colour.
        init(line: String, train: Bool, mode: String = "", size: ChipSize = .m, state: ChipState = .live) {
            self.line = line
            self.mode = DS.chipMode(train: train, mode: mode, line: line)
            self.size = size
            self.state = state
        }
        init(line: String, mode: DSWords.Mode = .bus, size: ChipSize = .m, state: ChipState = .live, widget: ChipWidget = .full) {
            self.line = line
            self.mode = mode
            self.size = size
            self.state = state
            self.widget = widget
        }

        private var metrics: (font: CGFloat, h: CGFloat, v: CGFloat, w: CGFloat) {
            switch size {
            case .s: return (11, 5, 1, 26)
            case .m: return (13, 7, 3, 34)
            case .l: return (17, 8, 4, 44)
            }
        }

        var body: some View {
            let t = DS.tokens(mode)
            let m = metrics
            let shape = RoundedRectangle(cornerRadius: DS.pillRadius, style: .continuous)
            let fill: Color = DS.modeFill(t)
            let text = Text(DSWords.chipText(line, mode: mode))
                .font(.system(size: m.font * scale, weight: .bold)).monospacedDigit()
                .strikethrough(state == .cancelled)
                .lineLimit(1).fixedSize()
                .padding(.horizontal, m.h).padding(.vertical, m.v)
                .frame(minWidth: m.w * scale)
            Group {
                switch (widget, state) {
                case (.tinted, _):
                    text.foregroundStyle(.primary).overlay(shape.strokeBorder(.primary, lineWidth: 1.5)).widgetAccentable()
                case (.clear, _):
                    text.foregroundStyle(.white).overlay(shape.strokeBorder(.white, lineWidth: 1.5))
                case (.full, .live):
                    text.foregroundStyle(Color(hex: t.text)).background(fill, in: shape)
                case (.full, .planned):
                    text.foregroundStyle(DS.text).overlay(shape.strokeBorder(fill, lineWidth: 1.5))
                case (.full, .cancelled):
                    text.foregroundStyle(DS.secondary).background(DS.surface3, in: shape)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(DSWords.chip(line: line, mode: mode, state: state.rawValue))
        }
    }
}
