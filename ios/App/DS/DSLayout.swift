import SwiftUI

extension DS {
    /// Section(title, action): a heading with a quiet action on the right ("See all"). A header for VoiceOver.
    struct Section: View {
        let title: String
        var action: Action? = nil
        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: DS.s8) {
                Text(title).font(DS.title).foregroundStyle(DS.text).accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: DS.s8)
                if let a = action {
                    SwiftUI.Button(action: a.run) {
                        Text(a.title).font(DS.subStrong).foregroundStyle(DS.accentText).frame(minHeight: DS.hit).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 4)
        }
    }

    /// Segmented(options, selected): a track of options, the picked one raised. Each option is a button with the
    /// selected trait; at accessibility sizes the options stack instead of cutting their words.
    struct Segmented: View {
        let options: [String]
        @Binding var selected: Int
        @Environment(\.dynamicTypeSize) private var typeSize

        var body: some View {
            Group {
                if typeSize.isAccessibilitySize {
                    VStack(spacing: 2) { items }
                } else {
                    HStack(spacing: 2) { items }
                }
            }
            .padding(3)
            .background(DS.surface3, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }

        private var items: some View {
            ForEach(Array(options.enumerated()), id: \.offset) { i, o in
                SwiftUI.Button {
                    withAnimation(DS.quick) { selected = i }
                } label: {
                    Text(o).font(DS.subStrong).monospacedDigit()
                        .foregroundStyle(i == selected ? DS.text : DS.secondary)
                        .lineLimit(2).multilineTextAlignment(.center)
                        .padding(.horizontal, DS.s8)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        // radius 9 inside the track's 12 with its padding of 3
                        .background {
                            if i == selected {
                                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(DS.surface)
                                    .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
                            }
                        }
                        .frame(minHeight: DS.hit)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(DSWords.segment(option: o, index: i, count: options.count))
                .accessibilityAddTraits(i == selected ? .isSelected : [])
            }
        }
    }

    enum SheetDetent: String, CaseIterable { case peek, half, large }

    /// Sheet(detents, title, back, close, dock inset): what's inside a sheet. A sheet never opens a sheet: it pushes
    /// inside itself with ‹ (`back`). The handle is the system's (hidden from VoiceOver); close is a labelled round ×.
    /// Keep the dock in its bottom inset with `dockInset`. Present it with `.dsSheet(detents:)`.
    struct Sheet<Content: View>: View {
        var title: String? = nil
        var back: (() -> Void)? = nil
        var close: (() -> Void)? = nil
        var dockInset: CGFloat = 0
        @ViewBuilder let content: Content

        var body: some View {
            VStack(alignment: .leading, spacing: DS.s12) {
                if title != nil || back != nil || close != nil {
                    HStack(spacing: DS.s8) {
                        if let back {
                            SwiftUI.Button(action: back) {
                                Image(systemName: "chevron.left").font(DS.icon(DS.iconM)).foregroundStyle(DS.text)
                                    .frame(width: DS.hit, height: DS.hit).contentShape(Rectangle())
                            }
                            .buttonStyle(DSPressStyle())
                            .accessibilityLabel("Back")
                        }
                        if let title {
                            Text(title).font(DS.title).foregroundStyle(DS.text).accessibilityAddTraits(.isHeader)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: DS.s8)
                        if let close {
                            SwiftUI.Button(action: close) {
                                Image(systemName: "xmark").font(DS.icon(DS.iconS).weight(.bold)).foregroundStyle(DS.secondary)
                                    .frame(width: 32, height: 32).background(DS.surface3, in: Circle())
                                    .frame(width: DS.hit, height: DS.hit).contentShape(Rectangle())
                            }
                            .buttonStyle(DSPressStyle())
                            .accessibilityLabel("Close")
                        }
                    }
                    .padding(.horizontal, DS.s8)
                }
                content
            }
            .padding(.top, DS.s12)
            .padding(.horizontal, DS.s8)
            .padding(.bottom, dockInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(DS.surface)
        }
    }
}

extension View {
    /// (0.44.0) A DS sheet's detents (peek, half, large), its handle and its radius.
    func dsSheet(detents: [DS.SheetDetent] = [.large]) -> some View {
        let d: Set<PresentationDetent> = Set(detents.map { k -> PresentationDetent in
            switch k {
            case .peek: return .height(180)
            case .half: return .medium
            case .large: return .large
            }
        })
        return presentationDetents(d)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(DS.sheetRadius)
            .presentationBackground(DS.surface)
    }
}
