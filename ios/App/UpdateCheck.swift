import Foundation

/// (0.54.10, Android 0.21.12 `UpdateCheck.kt`) The update banner's rules: which version is newer, the newest Android
/// release in GitHub's release list, the newest iPhone version in the SideStore source (source.json), when to ask (at
/// most every hour, a failed ask again after 15 min, never during a ride or an alarm), the banner's words and the About
/// line.
/// (0.54.21) Field case 8 Dec: the banner said "New version 0.54.18" at 10:26 while 0.54.20 had been out since 09:20.
/// The file was right (GitHub replaces the release asset, so its ETag and CDN copy are new); the phone had asked
/// before 0.54.19 and the 6 h wait kept it from asking again. Now an hour (an unchanged file is a 304 without a body),
/// the newest version known is kept (`keep`), an ETag is sent only with the version it belongs to (`sendETag`), and
/// Update asks again at once (`UpdateStore.openUpdate`). Plain values; tested in `UpdateCheckTests` against docs/update-check-vectors.json (Android checks the same file).
enum UpdateCheck {
    /// Asked at most this often (seconds), when the app comes to the front.
    static let every: TimeInterval = 3600
    /// A failed ask (offline, a server error) is tried again after this.
    static let retry: TimeInterval = 15 * 60

    /// "0.21.11", "v0.21.11", "android-v0.21.11", "0.54.9 (201)": its numbers, from the first digit up to the first
    /// character that isn't a digit or a dot; nil without a number.
    static func parse(_ s: String) -> [Int]? {
        let t: Substring = Substring(s.trimmingCharacters(in: .whitespaces))
        guard let start = t.firstIndex(where: { $0.isASCII && $0.isNumber }) else { return nil }
        let run: Substring = t[start...].prefix { ($0.isASCII && $0.isNumber) || $0 == "." }
        let parts: [Int] = run.split(separator: ".", omittingEmptySubsequences: true).compactMap { Int($0) }
        return parts.isEmpty ? nil : parts
    }

    /// -1, 0 or 1; a missing number counts as 0 ("0.21" is "0.21.0"); what doesn't read counts as the lowest.
    static func compare(_ a: String, _ b: String) -> Int {
        let x: [Int] = parse(a) ?? []
        let y: [Int] = parse(b) ?? []
        for i in 0..<max(x.count, y.count) {
            let p: Int = i < x.count ? x[i] : 0
            let q: Int = i < y.count ? y[i] : 0
            if p != q { return p < q ? -1 : 1 }
        }
        return 0
    }

    static func newer(_ a: String, than b: String) -> Bool { compare(a, b) > 0 }

    struct Release: Equatable, Sendable {
        let tag: String
        let title: String
        let draft: Bool
    }

    /// The newest Android version: releases tagged android-v…, titled "Android app …" (the iPhone's share the list), not
    /// a draft or a test build (a debug key, which can't update a signed install).
    static func androidLatest(_ releases: [Release]) -> String? {
        let ok: [String] = releases.compactMap { r in
            guard !r.draft, r.tag.hasPrefix("android-v"), r.title.hasPrefix("Android app"),
                  !r.title.lowercased().contains("test build"), parse(r.tag) != nil else { return nil }
            return String(r.tag.dropFirst("android-v".count))
        }
        return ok.max { compare($0, $1) < 0 }
    }

    /// GitHub's release list (JSON): its releases; nil if it doesn't read.
    static func releases(json: Data) -> [Release]? {
        guard let a = try? JSONSerialization.jsonObject(with: json) as? [[String: Any]] else { return nil }
        return a.map { Release(tag: $0["tag_name"] as? String ?? "", title: $0["name"] as? String ?? "", draft: $0["draft"] as? Bool ?? false) }
    }

    /// The newest version in a SideStore / AltStore source (`apps[0].versions[].version`).
    static func iosLatest(source: [String: Any]) -> String? {
        guard let apps = source["apps"] as? [[String: Any]], let app = apps.first,
              let versions = app["versions"] as? [[String: Any]] else { return nil }
        let all: [String] = versions.compactMap { $0["version"] as? String }.filter { parse($0) != nil }
        return all.max { compare($0, $1) < 0 }
    }

    static func iosLatest(json: Data) -> String? {
        guard let d = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { return nil }
        return iosLatest(source: d)
    }

    /// (0.54.21) The version to keep after an answer: the newest of what was known and what came (a CDN's older copy
    /// never takes the banner back).
    static func keep(known: String?, got: String?) -> String? {
        guard let got, parse(got) != nil else { return known }
        guard let known, parse(known) != nil else { return got }
        return compare(got, known) >= 0 ? got : known
    }

    /// (0.54.21) The ETag to send: only with the version it was answered with (a "not modified" for a version the
    /// phone doesn't hold would keep it on nothing, or on an older one).
    static func sendETag(etag: String?, latest: String?) -> String? {
        guard let etag, !etag.isEmpty, let latest, parse(latest) != nil else { return nil }
        return etag
    }

    /// Ask now? Not during a ride or an alarm (`busy`); else when the last answer is 6 h old (or from the future: the
    /// clock went back) and the last try, if it failed, 15 min old. (0.54.21: an hour, was 6 h.)
    static func shouldCheck(now: TimeInterval, lastOk: TimeInterval?, lastTry: TimeInterval?, busy: Bool) -> Bool {
        if busy { return false }
        if let ok = lastOk, ok <= now, now - ok < every { return false }
        if let t = lastTry, t <= now, now - t < retry { return false }
        return true
    }

    /// The banner's words ("New version 0.21.11"), or nil: not newer than this one, not known, or dismissed for it.
    static func banner(current: String, latest: String?, dismissed: String?) -> String? {
        guard let latest, newer(latest, than: current) else { return nil }
        if let dismissed, compare(dismissed, latest) == 0 { return nil }
        return "New version \(latest)"
    }

    /// About: "You're on 0.21.5 · newest 0.21.11", "… · the newest", or the version alone before an answer.
    static func aboutLine(current: String, latest: String?) -> String {
        let on: String = "You're on \(current)"
        guard let latest else { return on }
        return newer(latest, than: current) ? "\(on) · newest \(latest)" : "\(on) · the newest"
    }
}
