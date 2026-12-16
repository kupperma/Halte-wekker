import Foundation

/// (0.54.5) A calendar link as its row shows it. The link itself isn't here: it's a secret (`CalLinkStore`).
struct CalLink: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    var added: Date
    var lastTry: Date?
    var lastOK: Date?
    /// The last fetch's error (`CalLinkRules.error`), nil when it worked.
    var error: String?
    var events: Int
}

/// (0.54.5, Android 0.21.5 `CalLinkStore`) Calendar links (ICS): any app's "iCal address" (Google Calendar's secret
/// address, Outlook's published calendar, a school roster). Fetched straight from this iPhone over HTTPS (never through
/// the relay), at most every 30 minutes (while the app is open, and on the background refresh), read with `Ics` and
/// added to the calendars you picked. The link is a secret: in the Keychain (as the Spotify sign-in), never logged;
/// the rows (name, last update) are in `school.links`, the last text fetched in Application Support (not backed up).
@MainActor
final class CalLinkStore: ObservableObject {
    static let shared = CalLinkStore()
    static let key = "school.links"

    @Published private(set) var links: [CalLink] = []
    /// The ids being fetched right now (their rows say "Loading…").
    @Published private(set) var loading: Set<String> = []
    private var running = false

    private init() {
        if let d = UserDefaults.standard.data(forKey: Self.key), let l = try? JSONDecoder().decode([CalLink].self, from: d) { links = l }
    }

    var hasLinks: Bool { !links.isEmpty }
    /// The ids, for reading off the main thread.
    var ids: [String] { links.map(\.id) }

    private func save() { UserDefaults.standard.set(try? JSONEncoder().encode(links), forKey: Self.key) }

    nonisolated static var dir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        var u = base.appendingPathComponent("CalLinks", isDirectory: true)
        if !FileManager.default.fileExists(atPath: u.path) {
            try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
            var v = URLResourceValues()
            v.isExcludedFromBackup = true
            try? u.setResourceValues(v)
        }
        return u
    }
    nonisolated static func file(_ id: String) -> URL { dir.appendingPathComponent("\(id).ics") }
    private static func secret(_ id: String) -> String { "callink.\(id)" }

    // MARK: fetching

    /// No redirect from HTTPS down to HTTP; no cookies, no cache.
    private final class NoDowngrade: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(request.url?.scheme?.lowercased() == "https" ? request : nil)
        }

        /// (0.56.0, power P1) Its real bytes, for the battery and data log ("calendar links"; the link itself never).
        func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
            let b = MetricsReader.bytes(metrics)
            BatteryLog.shared.wire(.calendar, bytes: b.bytes, mobile: b.mobile)
        }
    }

    nonisolated private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20
        c.timeoutIntervalForResource = 40
        c.httpCookieStorage = nil
        c.urlCache = nil
        c.httpAdditionalHeaders = ["Accept": "text/calendar, text/plain;q=0.8, */*;q=0.5"]
        return URLSession(configuration: c, delegate: NoDowngrade(), delegateQueue: nil)
    }()

    /// The answer to one fetch: the text, or what went wrong; `unchanged`: 304, the text on the phone still holds.
    private struct Got: Sendable {
        let text: String?
        let error: String?
        var unchanged = false
        var validators: CalLinkRules.Validators? = nil
    }

    nonisolated private static func fetch(_ link: String, headers: [String: String] = [:]) async -> Got {
        guard let url = URL(string: link), url.scheme == "https" else { return Got(text: nil, error: "notCalendar") }
        do {
            var req = URLRequest(url: url)
            for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
            let (data, resp) = try await session.data(for: req)
            BatteryLog.shared.request(.calendar, body: data.count)        // (0.56.0, power P1: its own row)
            let http = resp as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            // (power P2, ios-net-L12) nothing new since the text on the phone: a header, not the file
            if CalLinkRules.unchanged(status: status, sent: !headers.isEmpty) { return Got(text: nil, error: nil, unchanged: true) }
            if let e = CalLinkRules.error(status: status, isCalendar: true, tooBig: data.count > Ics.maxBytes) { return Got(text: nil, error: e) }
            let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
            if let e = CalLinkRules.error(status: status, isCalendar: text.range(of: "BEGIN:VCALENDAR", options: .caseInsensitive) != nil) {
                return Got(text: nil, error: e)
            }
            let v = CalLinkRules.validators(etag: http?.value(forHTTPHeaderField: "ETag"),
                                            lastModified: http?.value(forHTTPHeaderField: "Last-Modified"))
            return Got(text: text, error: nil, validators: v)
        } catch {
            // (0.56.0, power P1) one that failed counts too (its bytes are counted either way, from its metrics)
            if (error as? URLError)?.code != .cancelled { BatteryLog.shared.request(.calendar, body: 0) }
            return Got(text: nil, error: "offline")
        }
    }

    enum AddResult { case added(CalLink), failed(String) }

    /// Add a pasted link: fetched once right away, kept only when it's a calendar. Failed: "invalid" (not a link),
    /// "duplicate", or a fetch error (`CalLinkRules.message`).
    func add(_ raw: String) async -> AddResult {
        guard let url = CalLinkRules.normalize(raw) else { return .failed("invalid") }
        if links.contains(where: { Keychain.get(Self.secret($0.id)) == url }) { return .failed("duplicate") }
        let got = await Self.fetch(url)
        guard let text = got.text else { return .failed(got.error ?? "server") }
        let feed = await Task.detached { Ics.parse(text) }.value
        let id = UUID().uuidString
        Keychain.set(Self.secret(id), url)
        let saved: Bool = (try? Data(text.utf8).write(to: Self.file(id), options: .atomic)) != nil
        FeedCache.shared.drop(id)
        setValidators(id, CalLinkRules.keep(got.validators, saved: saved))       // (review: only for a text on the phone)
        let now = Date()
        let link = CalLink(id: id, name: CalLinkRules.name(feed.name, url: url), added: now, lastTry: now, lastOK: now, error: nil, events: feed.events.count)
        links.append(link)
        save()
        return .added(link)
    }

    func remove(_ id: String) {
        links.removeAll { $0.id == id }
        save()
        Keychain.set(Self.secret(id), nil)
        setValidators(id, nil)
        try? FileManager.default.removeItem(at: Self.file(id))
        FeedCache.shared.drop(id)
    }

    /// Fetch the links that are due (`CalLinkRules.due`: 30 minutes since the last try); `retry`: the user's "Try again"
    /// on that one link after a failure. True when a calendar's text changed (plan again then).
    @discardableResult
    func refresh(retry: String? = nil) async -> Bool {
        guard !running else { return false }
        running = true
        defer { running = false }
        var changed = false
        let now = Date()
        for l in links {
            let manual = l.id == retry
            guard CalLinkRules.due(lastTry: l.lastTry?.timeIntervalSince1970, now: now.timeIntervalSince1970, failed: l.error != nil, retry: manual) else { continue }
            guard let url = Keychain.get(Self.secret(l.id)) else { update(l.id) { $0.lastTry = now; $0.error = "gone" }; continue }
            loading.insert(l.id)
            let haveText = FileManager.default.fileExists(atPath: Self.file(l.id).path)
            let got = await Self.fetch(url, headers: CalLinkRules.conditional(validators[l.id], haveText: haveText))
            loading.remove(l.id)
            if got.unchanged { update(l.id) { $0.lastTry = now; $0.lastOK = now; $0.error = nil }; continue }
            guard let text = got.text else { update(l.id) { $0.lastTry = now; $0.error = got.error }; continue }
            let id = l.id
            let (feed, differs, saved) = await Task.detached { () -> (Ics.Feed, Bool, Bool) in
                let f = Self.file(id)
                let old = try? String(contentsOf: f, encoding: .utf8)
                var saved: Bool = old == text
                if old != text {
                    saved = (try? Data(text.utf8).write(to: f, options: .atomic)) != nil
                    FeedCache.shared.drop(id)
                }
                return (Ics.parse(text), old != text, saved)
            }.value
            // (power P2 review) the validators only once their text is on the phone: a text that couldn't be written
            // keeps none, so the next check fetches all of it again instead of a 304 that keeps the old text
            setValidators(l.id, CalLinkRules.keep(got.validators, saved: saved))
            if differs { changed = true }
            let name = CalLinkRules.name(feed.name, url: url)
            update(l.id) { $0.lastTry = now; $0.lastOK = now; $0.error = nil; $0.events = feed.events.count; $0.name = name }
        }
        return changed
    }

    // MARK: validators (power P2, ios-net-L12)

    private static let validatorsKey = "calLinks.validators.v1"
    /// Per link, what its server said last (ETag / Last-Modified); kept on the phone only, dropped with the link.
    private lazy var validators: [String: CalLinkRules.Validators] = {
        guard let d = UserDefaults.standard.data(forKey: Self.validatorsKey),
              let v = try? JSONDecoder().decode([String: CalLinkRules.Validators].self, from: d) else { return [:] }
        return v
    }()

    private func setValidators(_ id: String, _ v: CalLinkRules.Validators?) {
        guard validators[id] != v else { return }
        validators[id] = v
        if let d = try? JSONEncoder().encode(validators) { UserDefaults.standard.set(d, forKey: Self.validatorsKey) }
    }

    private func update(_ id: String, _ f: (inout CalLink) -> Void) {
        guard let i = links.firstIndex(where: { $0.id == id }) else { return }
        f(&links[i])
        save()
    }

    // MARK: reading

    /// The links' events between `from` and `to`, each repeat on its own, from the last text fetched (any thread).
    nonisolated static func events(ids: [String], from: Date, to: Date) -> [IcsOccurrence] {
        var out: [IcsOccurrence] = []
        for id in ids {
            guard let feed = FeedCache.shared.feed(id) else { continue }
            out += IcsExpand.occurrences(feed, from: from, to: to)
        }
        return out
    }
}

/// The links' calendars read once and kept while their text doesn't change.
final class FeedCache: @unchecked Sendable {
    static let shared = FeedCache()
    private let lock = NSLock()
    private var feeds: [String: Ics.Feed] = [:]

    func drop(_ id: String) { lock.lock(); feeds[id] = nil; lock.unlock() }

    func feed(_ id: String) -> Ics.Feed? {
        lock.lock()
        if let f = feeds[id] { lock.unlock(); return f }
        lock.unlock()
        guard let text = try? String(contentsOf: CalLinkStore.file(id), encoding: .utf8) else { return nil }
        let f = Ics.parse(text)
        lock.lock(); feeds[id] = f; lock.unlock()
        return f
    }
}
