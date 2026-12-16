import Foundation

/// (0.54.5, Android 0.21.5 `CalLinkRules`) The rules of a calendar link, plain and tested against docs/ics-vectors.json:
/// what a pasted link becomes (always HTTPS), its name, when it may be fetched again (never within 30 minutes), and
/// what a failed fetch says. The link itself is a secret (a Google "secret address" opens your whole calendar): it is
/// never logged, never sent to the relay, and kept in the Keychain (`CalLinkStore`).
enum CalLinkRules {
    /// Never fetched more often than this, in front or in the background.
    static let minGap: TimeInterval = 30 * 60
    /// "Try again" after a failure (nothing was read): not more often than this.
    static let retryGap: TimeInterval = 10
    static let maxLength = 4096

    /// A pasted link as the HTTPS address to fetch: webcal(s):// and http:// become https://, a bare "host/path" gets
    /// https://, spaces and <> or quotes around it go. Nil: not a web link to a host.
    static func normalize(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "<>\"'"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, s.count <= maxLength, !s.contains(where: { $0.isWhitespace }) else { return nil }
        let lower = s.lowercased()
        let rest: Substring
        if lower.hasPrefix("https://") { rest = s.dropFirst(8) }
        else if lower.hasPrefix("http://") { rest = s.dropFirst(7) }
        else if lower.hasPrefix("webcals://") { rest = s.dropFirst(10) }
        else if lower.hasPrefix("webcal://") { rest = s.dropFirst(9) }
        else if lower.contains("://") { return nil }
        else { rest = Substring(s) }
        guard let h = host(String(rest)), h.contains("."), !h.hasPrefix("."), !h.hasSuffix(".") else { return nil }
        return "https://" + rest
    }

    /// The host of "host[:port]/path…" (lower case, no port), if it is one.
    private static func host(_ rest: String) -> String? {
        let hp = String(rest.prefix { $0 != "/" && $0 != "?" && $0 != "#" })
        guard !hp.contains("@") else { return nil }                  // no user:password@ in a link
        let parts = hp.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let h = String(parts.first ?? "").lowercased()
        guard !h.isEmpty, h.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }) else { return nil }
        if parts.count > 1 {
            let port = parts[1]
            guard !port.isEmpty, port.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        }
        return h
    }

    /// The host of a normalized link ("calendar.google.com"), without "www.".
    static func hostOf(_ url: String) -> String {
        let rest = url.range(of: "://").map { String(url[$0.upperBound...]) } ?? url
        guard var h = host(rest) else { return "Calendar link" }
        if h.hasPrefix("www.") { h.removeFirst(4) }
        return h
    }

    /// The row's name: the calendar's own (X-WR-CALNAME), else the host.
    static func name(_ calName: String?, url: String) -> String {
        let t = (calName ?? "").replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? hostOf(url) : String(t.prefix(60))
    }

    /// May it be fetched now? Not within `minGap` of the last try (a failure counts too); `retry`: the user's "Try again"
    /// after a failure, `retryGap` apart.
    static func due(lastTry: TimeInterval?, now: TimeInterval, failed: Bool = false, retry: Bool = false) -> Bool {
        guard let lastTry else { return true }
        let gap = now - lastTry
        if gap < 0 { return true }                                      // the clock went back
        return retry && failed ? gap >= retryGap : gap >= minGap
    }

    /// What went wrong, from the answer: nil when it's a calendar.
    static func error(status: Int?, isCalendar: Bool, tooBig: Bool = false) -> String? {
        guard let status else { return "offline" }
        if [401, 403, 404, 410].contains(status) { return "gone" }
        if !(200...299).contains(status) { return "server" }
        if tooBig { return "tooBig" }
        return isCalendar ? nil : "notCalendar"
    }

    /// (power P2, ios-net-L12) The validators the link's server gave last time, kept per link: sent back with the next
    /// fetch (`If-None-Match` / `If-Modified-Since`), so an unchanged calendar costs a header, not the whole file.
    struct Validators: Codable, Equatable, Sendable {
        var etag: String?
        var lastModified: String?
    }

    /// The headers for a fetch: the kept validators when the text they belong to is on the phone, else none (all of it).
    static func conditional(_ v: Validators?, haveText: Bool) -> [String: String] {
        guard haveText, let v else { return [:] }
        var h: [String: String] = [:]
        if let e = v.etag, !e.isEmpty { h["If-None-Match"] = e }
        if let m = v.lastModified, !m.isEmpty { h["If-Modified-Since"] = m }
        return h
    }

    /// The validators an answer brings (nil: none, so nothing to send next time).
    static func validators(etag: String?, lastModified: String?) -> Validators? {
        let e = etag.flatMap { $0.isEmpty ? nil : $0 }, m = lastModified.flatMap { $0.isEmpty ? nil : $0 }
        return e == nil && m == nil ? nil : Validators(etag: e, lastModified: m)
    }

    /// 304: the calendar didn't change since the text on the phone (only when validators were sent).
    static func unchanged(status: Int?, sent: Bool) -> Bool { sent && status == 304 }

    /// (power P2 review) The validators kept after a fetch: only when the text they belong to is on the phone (written,
    /// or the same as the text there). A text that couldn't be written keeps none, so the next check asks for all of it
    /// again; else every later check would get a 304 and the phone would keep the old classes (the school alarm's) for good.
    static func keep(_ v: Validators?, saved: Bool) -> Validators? { saved ? v : nil }

    /// The error's words for its row (the row adds "Try again").
    static func message(_ code: String) -> String {
        switch code {
        case "offline": return "Couldn’t load this link. Check your connection."
        case "gone": return "This link no longer works. Copy it again from your calendar app."
        case "notCalendar": return "This isn’t a calendar link. Look for the iCal or ICS address."
        case "tooBig": return "This calendar is too big to read."
        default: return "Couldn’t load this link."
        }
    }

    /// "Updated 14:05", "Updated yesterday 14:05", "Updated 3 Dec", "Not loaded yet".
    static func updated(_ lastOK: Date?, now: Date, clock: (Date) -> String, dayKey: (Date) -> String, shortDate: (Date) -> String) -> String {
        guard let lastOK else { return "Not loaded yet" }
        let k = dayKey(lastOK)
        if k == dayKey(now) { return "Updated \(clock(lastOK))" }
        if k == dayKey(now.addingTimeInterval(-86400)) { return "Updated yesterday \(clock(lastOK))" }
        return "Updated \(shortDate(lastOK))"
    }
}
