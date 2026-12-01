import SwiftUI
import UIKit

extension DS {
    /// EmptyState(icon, title, text, action): nothing here yet, and the one thing to do about it.
    struct EmptyState: View {
        var icon: String = "tray"
        let title: String
        var text: String? = nil
        var action: Action? = nil
        var body: some View {
            VStack(spacing: DS.s12) {
                Image(systemName: icon).font(DS.icon(DS.iconL)).foregroundStyle(DS.secondary)
                    .frame(width: 48, height: 48).background(DS.surface3, in: Circle()).accessibilityHidden(true)
                Text(title).font(DS.headline).foregroundStyle(DS.text).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                if let text {
                    Text(text).font(DS.sub).monospacedDigit().foregroundStyle(DS.secondary).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let a = action { DS.Button(title: a.title, kind: .secondary, size: .small, icon: a.icon, full: false, action: a.run) }
            }
            .padding(DS.s20)
            .frame(maxWidth: .infinity)
        }
    }

    /// LoadingState(rows, title): grey rows while it loads. VoiceOver hears "Loading" once; the rows are hidden.
    struct LoadingState: View {
        var rows = 3
        var title: String? = nil
        var body: some View {
            VStack(alignment: .leading, spacing: DS.s8) {
                if let title { Text(title).font(DS.subStrong).foregroundStyle(DS.text) }
                ForEach(0..<max(1, rows), id: \.self) { _ in DSSkeletonRow() }
            }
            .padding(DS.s16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title.map { "Loading. \($0)" } ?? "Loading")
        }
    }

    /// ErrorState(text, retry, age): what went wrong in plain words, how old the times still shown are ("Times from
    /// 07:01"), and Try again.
    struct ErrorState: View {
        let text: String
        var age: String? = nil
        var icon: String = "wifi.slash"
        var retry: (() -> Void)? = nil
        var body: some View {
            VStack(alignment: .leading, spacing: DS.s12) {
                HStack(alignment: .top, spacing: DS.s12) {
                    Image(systemName: icon).font(DS.icon(DS.iconM)).foregroundStyle(DS.danger).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(text).font(DS.bodyStrong).foregroundStyle(DS.text).fixedSize(horizontal: false, vertical: true)
                        if let age { Text("Times from \(age)").font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary) }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(DSWords.error(text: text, age: age))
                if let retry { DS.Button(title: "Try again", kind: .secondary, size: .small, icon: "arrow.clockwise", full: false, action: retry) }
            }
            .padding(DS.s16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    enum BannerKind: String, CaseIterable { case info, warning, danger }

    /// Banner(kind, text, action): a line over the page that matters now. Announced once when it appears.
    struct Banner: View {
        var kind: BannerKind = .info
        let text: String
        var action: Action? = nil

        private var tint: Color { kind == .info ? DS.text : (kind == .warning ? DS.warning : DS.danger) }
        private var bg: Color { kind == .info ? DS.surface : (kind == .warning ? DS.warningSoft : DS.dangerSoft) }

        var body: some View {
            HStack(spacing: DS.s12) {
                Image(systemName: kind == .info ? "info.circle" : "exclamationmark.triangle").font(DS.icon(DS.iconM))
                    .foregroundStyle(tint).accessibilityHidden(true)
                Text(text).font(DS.subStrong).monospacedDigit().foregroundStyle(kind == .info ? DS.text : tint)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(DSWords.banner(kind: kind.rawValue, text: text))
                if let a = action {
                    SwiftUI.Button(action: a.run) {
                        Text(a.title).font(DS.subStrong).foregroundStyle(kind == .info ? DS.accentText : tint)
                            .frame(minWidth: DS.hit, minHeight: DS.hit).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.leading, DS.s16).padding(.trailing, DS.s8).padding(.vertical, 4)
            .frame(minHeight: 52)
            .background(bg, in: RoundedRectangle(cornerRadius: DS.fieldRadius, style: .continuous))
            .dsElevation(HWTokens.elevation_e1)
            .onAppear { UIAccessibility.post(notification: .announcement, argument: DSWords.banner(kind: kind.rawValue, text: text)) }
        }
    }

    /// Toast(text, undo, seconds): a short word after something happened ("Trip cleared · Undo"). Stays its seconds
    /// (twice as long with VoiceOver on), then `done` is called; announced when it shows.
    struct Toast: View {
        let text: String
        var undo: (() -> Void)? = nil
        var seconds: Double = 5
        var done: () -> Void = {}

        var body: some View {
            HStack(spacing: DS.s12) {
                Text(text).font(DS.subStrong).monospacedDigit().foregroundStyle(DS.onToast)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let undo {
                    SwiftUI.Button { undo(); done() } label: {
                        Text("Undo").font(DS.subStrong).foregroundStyle(DS.toastAction)
                            .frame(minWidth: DS.hit, minHeight: DS.hit).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.leading, DS.s16).padding(.trailing, DS.s8)
            .frame(minHeight: 48)
            .background(DS.toast, in: Capsule())
            .dsElevation(HWTokens.elevation_e3)
            .onAppear { UIAccessibility.post(notification: .announcement, argument: text) }
            .task {
                let s = DSWords.toastSeconds(seconds, screenReader: UIAccessibility.isVoiceOverRunning)
                try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000))
                if !Task.isCancelled { done() }
            }
        }
    }
}
