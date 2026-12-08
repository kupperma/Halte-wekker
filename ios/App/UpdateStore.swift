import Foundation
import SwiftUI
import UIKit

/// (0.54.10) Is there a newer Haltewekker? Field logs showed every phone on an old version, so people kept reporting
/// bugs that were already fixed. Asked when the app comes to the front, at most every hour (0.54.21; `UpdateCheck.shouldCheck`),
/// on the background lane, never during a ride or an alarm; quiet when offline. It reads the same public file
/// SideStore and AltStore read (latest-ios/source.json on the GitHub release), no sign-in, with its ETag so an
/// unchanged file comes back as a 304 without a body. The home's banner and You › About read `latest`.
@MainActor
final class UpdateStore: ObservableObject {
    static let shared = UpdateStore()

    static let sourceURL = URL(string: "https://github.com/kupperma/Halte-wekker/releases/download/latest-ios/source.json")!
    /// Where iPhone users update: the install page's iPhone part (Sideloadly with the newest .ipa, `install.html`).
    static let updateURL = URL(string: "https://kupperma.github.io/Halte-wekker/install.html#iphone")!

    private let d = UserDefaults.standard
    private enum K {
        static let latest = "update.latest", etag = "update.etag", ok = "update.okAt", tried = "update.triedAt", dismissed = "update.dismissed"
    }

    /// The newest version known (nil before the first answer).
    @Published private(set) var latest: String?
    /// The version whose banner you closed.
    @Published private(set) var dismissed: String?
    private var running = false

    let current: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    private init() {
        latest = d.string(forKey: K.latest)
        dismissed = d.string(forKey: K.dismissed)
    }

    /// The home banner's words, or nil.
    var banner: String? { UpdateCheck.banner(current: current, latest: latest, dismissed: dismissed) }
    var aboutLine: String { UpdateCheck.aboutLine(current: current, latest: latest) }

    func dismiss() {
        guard let latest else { return }
        dismissed = latest
        d.set(latest, forKey: K.dismissed)
    }

    /// Update: the install page, whose iPhone part links the release that's always the newest (latest-ios), and (0.54.21)
    /// a fresh ask at once, so the banner and About say that version too.
    func openUpdate() {
        UIApplication.shared.open(Self.updateURL)
        guard !running else { return }
        running = true
        d.set(Date().timeIntervalSince1970, forKey: K.tried)
        Task { await fetch(); running = false }
    }

    /// The app came to the front: ask, if it's time and nothing is riding or ringing.
    func tick(busy: Bool) {
        let now: TimeInterval = Date().timeIntervalSince1970
        let ok: TimeInterval? = d.object(forKey: K.ok) as? Double
        let tried: TimeInterval? = d.object(forKey: K.tried) as? Double
        guard !running, UpdateCheck.shouldCheck(now: now, lastOk: ok, lastTry: tried, busy: busy) else { return }
        running = true
        d.set(now, forKey: K.tried)
        Task {
            // after the first screen's own requests
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            await fetch()
            running = false
        }
    }

    private func fetch() async {
        var r = URLRequest(url: Self.sourceURL, cachePolicy: .reloadIgnoringLocalCacheData)
        // (0.54.21) the ETag only with the version it came with
        if let e = UpdateCheck.sendETag(etag: d.string(forKey: K.etag), latest: latest) { r.setValue(e, forHTTPHeaderField: "If-None-Match") }
        let box = HeaderBox()
        let send: Net.Send = { req in
            let (data, resp) = try await Net.session(for: .background).data(for: req)
            box.etag = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "ETag")
            return (data, resp)
        }
        guard let a = try? await Net.response(r, lane: .background, send: send, label: "update/source.json") else { return }
        if a.status == 304 {
            d.set(Date().timeIntervalSince1970, forKey: K.ok)
            return
        }
        guard (200..<300).contains(a.status), let got = UpdateCheck.iosLatest(json: a.data),
              let v = UpdateCheck.keep(known: latest, got: got) else { return }
        d.set(Date().timeIntervalSince1970, forKey: K.ok)
        if let e = box.etag { d.set(e, forKey: K.etag) }
        d.set(v, forKey: K.latest)
        if latest != v { withAnimation(DS.quick) { latest = v } }
    }

    private final class HeaderBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value: String?
        var etag: String? {
            get { lock.lock(); defer { lock.unlock() }; return value }
            set { lock.lock(); value = newValue; lock.unlock() }
        }
    }
}

/// (0.54.10) The home's calm update banner: "New version 0.54.11", Update (the install page), × to hide it for that
/// version. A row among the home's cards (as works on your route), never a pop-up over what you're doing.
struct UpdateBanner: View {
    @ObservedObject private var store = UpdateStore.shared

    var body: some View {
        if let words = store.banner {
            row(words).transition(.opacity)
        }
    }

    private func row(_ words: String) -> some View {
        HStack(spacing: DS.s12) {
            Image(systemName: "arrow.clockwise").font(.body.weight(.semibold)).foregroundStyle(DS.accentText)
                .frame(width: 32, height: 32).accessibilityHidden(true)
            Text(words).font(DS.subStrong).monospacedDigit().foregroundStyle(DS.text)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button { store.openUpdate() } label: {
                Text("Update").font(DS.subStrong).foregroundStyle(DS.accentText)
                    .frame(minWidth: DS.hit, minHeight: DS.hit).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Update to \(store.latest ?? "")")
            Button { withAnimation(DS.quick) { store.dismiss() } } label: {
                Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(DS.secondary)
                    .frame(width: DS.hit, height: DS.hit).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Not now")
        }
        .padding(.leading, DS.s12)
        .background(DS.surface, in: RoundedRectangle(cornerRadius: DS.chipRadius, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
        .accessibilityElement(children: .contain)
    }
}

/// (0.54.10) You › Advanced › About: "You're on 0.54.9 · newest 0.54.10", and Update when there's a newer one.
struct UpdateAboutRows: View {
    @ObservedObject private var store = UpdateStore.shared

    var body: some View {
        SettingsValueRow(title: "Haltewekker", value: store.aboutLine)
            .monospacedDigit()
        if let latest = store.latest, UpdateCheck.newer(latest, than: store.current) {
            Button("Update to \(latest)") { store.openUpdate() }
                .foregroundStyle(DS.accentText)
                .monospacedDigit()
        }
    }
}
