import SwiftUI

extension DS {
    /// A button inside a part: its words, an icon, what it does.
    struct Action {
        let title: String
        var icon: String? = nil
        let run: () -> Void
    }

    enum TagKind: String, CaseIterable { case fastest, surest, full, tight, cancelled }

    /// Tag(kind): one shape, five words ("Fastest", "Surest", "Often full", "Tight change", "Cancelled"); read as part
    /// of its row.
    struct Tag: View {
        let text: String
        var kind: TagKind = .fastest
        var body: some View {
            let good = kind == .fastest || kind == .surest
            Text(text).font(DS.caption).lineLimit(1).fixedSize()
                .foregroundStyle(good ? DS.accentSoftText : (kind == .cancelled ? DS.danger : DS.warning))
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(good ? DS.accentSoft : (kind == .cancelled ? DS.dangerSoft : DS.warningSoft),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    /// The legs of a trip as chips: walk › 306 › IC › walk. Wraps at large text.
    struct Legs: View {
        let legs: [DSWords.Leg]
        var size: ChipSize = .m
        var body: some View {
            DSFlow(spacing: 5, lineSpacing: 4) {
                ForEach(Array(legs.enumerated()), id: \.offset) { i, l in
                    HStack(spacing: 5) {
                        if i > 0 { Image(systemName: "chevron.compact.right").font(.caption.weight(.semibold)).foregroundStyle(DS.secondary) }
                        if l.walk {
                            Image(systemName: "figure.walk").font(DS.icon(DS.iconS)).foregroundStyle(DS.secondary)
                        } else {
                            LineChip(line: l.line, mode: l.mode, size: size)
                        }
                    }
                }
            }
            .accessibilityHidden(true)
        }
    }

    enum TripRole: String, CaseIterable { case hero, option }

    /// TripCard(trip, role, selected, tag, action). Hero: the big leave time with the main button under it ("Take this
    /// trip"); option: the times, the legs and a note. VoiceOver reads it in one go ("Leave 07:12, there 08:58, bus 306
    /// then IC, change at Den Bosch 6 min"); the button stays its own element.
    struct TripCard: View {
        let leave: String
        let arrive: String
        var legs: [DSWords.Leg] = []
        var role: TripRole = .option
        var header: String? = nil
        /// "in 9 min" (hero).
        var inText: String? = nil
        var duration: String? = nil
        var note: String? = nil
        var change: String? = nil
        var changeMinutes: Int? = nil
        var selected = false
        var tag: (String, TagKind)? = nil
        var action: Action? = nil
        var onTap: (() -> Void)? = nil

        private var words: String {
            DSWords.trip(leave: leave, arrive: arrive, legs: legs, change: change, changeMinutes: changeMinutes, tag: tag?.0)
        }

        var body: some View {
            VStack(alignment: .leading, spacing: DS.s12) {
                info
                    .contentShape(Rectangle())
                    .onTapGesture { onTap?() }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(words)
                    .accessibilityAddTraits(onTap != nil ? .isButton : [])
                    .accessibilityAddTraits(selected ? .isSelected : [])
                if let a = action {
                    DS.Button(title: a.title, kind: .primary, icon: a.icon, action: a.run)
                }
            }
            .padding(DS.s16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.surface, in: RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous))
            .overlay {
                if selected { RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous).strokeBorder(DS.accent, lineWidth: 2.5) }
            }
            .dsElevation(HWTokens.elevation_e2)
        }

        @ViewBuilder private var info: some View {
            VStack(alignment: .leading, spacing: role == .hero ? 6 : DS.s8) {
                if role == .hero {
                    HStack(alignment: .firstTextBaseline) {
                        if let header { Text(header).font(DS.footnoteStrong).foregroundStyle(DS.secondary) }
                        Spacer(minLength: DS.s8)
                        if let tag { Tag(text: tag.0, kind: tag.1) }
                    }
                    Text("Leave \(leave)").font(DS.number).monospacedDigit().foregroundStyle(DS.text)
                        .lineLimit(2).minimumScaleFactor(0.9)
                    Text([inText, "there \(arrive)", duration].compactMap { $0 }.joined(separator: " · "))
                        .font(DS.sub).monospacedDigit().foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
                    if !legs.isEmpty { Legs(legs: legs).padding(.top, 6) }
                } else {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(leave) → \(arrive)").font(DS.title).monospacedDigit().foregroundStyle(DS.text)
                        Spacer(minLength: DS.s8)
                        if let duration { Text(duration).font(DS.sub).monospacedDigit().foregroundStyle(DS.secondary) }
                    }
                    HStack(alignment: .center) {
                        Legs(legs: legs)
                        Spacer(minLength: DS.s8)
                        if let tag { Tag(text: tag.0, kind: tag.1) }
                    }
                    if let note { Text(note).font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true) }
                }
            }
        }
    }

    /// TripRow(trip, selected, note, warn): one row, one button, at least 60 pt tall; a check when it's the one picked.
    struct TripRow: View {
        let leave: String
        let arrive: String
        var legs: [DSWords.Leg] = []
        var duration: String? = nil
        var note: String? = nil
        var warn = false
        var change: String? = nil
        var changeMinutes: Int? = nil
        var selected = false
        var action: () -> Void = {}

        var body: some View {
            SwiftUI.Button(action: action) {
                HStack(spacing: DS.s12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("\(leave) → \(arrive)").font(DS.bodyStrong).monospacedDigit().foregroundStyle(DS.text)
                            Spacer(minLength: DS.s8)
                            if let duration { Text(duration).font(DS.sub).monospacedDigit().foregroundStyle(DS.secondary) }
                        }
                        DSFlow(spacing: DS.s8, lineSpacing: 4) {
                            Legs(legs: legs, size: .s)
                            if let note {
                                Text(note).font(DS.footnote).monospacedDigit().foregroundStyle(warn ? DS.warning : DS.secondary)
                            }
                        }
                    }
                    if selected {
                        Image(systemName: "checkmark").font(DS.icon(DS.iconM)).foregroundStyle(DS.accentText).accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, DS.s16).padding(.vertical, DS.s8)
                .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                .background(DS.surface)
                .contentShape(Rectangle())
            }
            .buttonStyle(DSPressStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(DSWords.trip(leave: leave, arrive: arrive, legs: legs, change: change, changeMinutes: changeMinutes)
                                + (note.map { ". \($0)" } ?? ""))
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }

    /// StopRow(stop, walk, lines, when, tag): "Veghel, Bolkenplein · 305 306 · 5 min walk · leave 07:12 ›".
    struct StopRow: View {
        let name: String
        var walk: String? = nil
        var lines: [DSWords.Leg] = []
        var leave: String? = nil
        var tag: (String, TagKind)? = nil
        var action: () -> Void = {}

        var body: some View {
            SwiftUI.Button(action: action) {
                HStack(spacing: DS.s12) {
                    Image(systemName: "mappin").font(DS.icon(17)).foregroundStyle(DS.secondary)
                        .frame(width: 32, height: 32).background(DS.surface3, in: Circle())
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: DS.s8) {
                            Text(name).font(DS.bodyStrong).foregroundStyle(DS.text).lineLimit(2)
                            if let tag { Tag(text: tag.0, kind: tag.1) }
                        }
                        DSFlow(spacing: 6, lineSpacing: 4) {
                            ForEach(Array(lines.enumerated()), id: \.offset) { _, l in LineChip(line: l.line, mode: l.mode, size: .s) }
                            Text([walk, leave.map { "leave \($0)" }].compactMap { $0 }.joined(separator: " · "))
                                .font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary)
                        }
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(DS.icon(DS.iconS)).foregroundStyle(DS.secondary)
                }
                .padding(.horizontal, DS.s16).padding(.vertical, DS.s8)
                .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                .background(DS.surface)
                .contentShape(Rectangle())
            }
            .buttonStyle(DSPressStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(DSWords.stop(name: name, walk: walk, lines: lines.map(\.line), leave: leave, tag: tag?.0))
            .accessibilityAddTraits(.isButton)
        }
    }

    /// Rows in a group: radius 20, hairline dividers between them, the card's elevation.
    struct RowGroup<Content: View>: View {
        @ViewBuilder let content: Content
        var body: some View {
            VStack(spacing: 0) {
                content
            }
            .background(DS.surface)
            .clipShape(RoundedRectangle(cornerRadius: DS.groupRadius, style: .continuous))
            .dsElevation(HWTokens.elevation_e1)
        }
    }

    /// The hairline between two rows of a group.
    struct Divider: View {
        var body: some View { Rectangle().fill(DS.divider).frame(height: 1).padding(.leading, DS.s16).accessibilityHidden(true) }
    }
}

/// A row that wraps its children onto the next line when they don't fit (chips at large text).
struct DSFlow: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, lineH: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            let w = min(sz.width, maxW)
            if x > 0 && x + w > maxW { y += lineH + lineSpacing; x = 0; lineH = 0 }
            x += w + spacing
            lineH = max(lineH, sz.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, maxW), height: y + lineH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x: CGFloat = bounds.minX, y: CGFloat = bounds.minY, lineH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            let w = min(sz.width, bounds.width)
            if x > bounds.minX && x + w > bounds.maxX { y += lineH + lineSpacing; x = bounds.minX; lineH = 0 }
            s.place(at: CGPoint(x: x, y: y + (lineH > 0 ? 0 : 0)), anchor: .topLeading, proposal: ProposedViewSize(width: w, height: sz.height))
            x += w + spacing
            lineH = max(lineH, sz.height)
        }
    }
}
