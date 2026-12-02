import SwiftUI
import UserNotifications
import os

/// A notification shown inside the app while it's open: the same headline and line as on the lock screen, as a paper
/// banner at the top. One at a time; the next waits its turn.
struct Notice: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let body: String
    let kind: String            // "late", "cancelled", "faster", "go", "ok", "info"
}

@MainActor
final class Notices: ObservableObject {
    static let shared = Notices()
    @Published private(set) var current: Notice?
    private var queue: [Notice] = []
    private var timer: Task<Void, Never>?

    func show(title: String, body: String, kind: String) {
        let n = Notice(title: title, body: body, kind: kind)
        if current == nil { present(n) } else if !queue.contains(where: { $0.title == title && $0.body == body }) { queue.append(n) }
    }

    func dismiss() {
        timer?.cancel(); timer = nil
        withAnimation(.easeIn(duration: 0.2)) { current = nil }
        guard !queue.isEmpty else { return }
        let n = queue.removeFirst()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            self.present(n)
        }
    }

    private func present(_ n: Notice) {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) { current = n }
        timer?.cancel()
        timer = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(6, min(10, Double(n.body.count) / 12))) * 1_000_000_000)
            guard !Task.isCancelled, self?.current?.id == n.id else { return }
            self?.dismiss()
        }
    }

    /// What kind it is, from the notification (or else its words).
    nonisolated static func kind(of title: String, _ info: [AnyHashable: Any]) -> String {
        if let k = info["kind"] as? String { return k }
        let t = title.lowercased()
        if t.contains("cancel") { return "cancelled" }
        if t.contains("late") || t.contains("early") || t.contains("left") { return "late" }
        if t.contains("faster") { return "faster" }
        if t.contains("time to go") || t.contains("wake") || t.contains("get off") { return "go" }
        if t.contains("on time") || t.contains("you’re on") { return "ok" }
        return "info"
    }
}

// MARK: the notifications you had

/// One notification, kept so you can read it again later.
struct LoggedNotice: Codable, Identifiable, Equatable {
    var id: String { "\(key)|\(Int(at.timeIntervalSince1970))" }
    let key: String             // the notification's own identifier
    let title: String
    let body: String
    let kind: String
    let at: Date
}

/// Every notification the app sent (the last week, at most 150): taken off the lock screen when you open the app, and
/// kept here instead.
@MainActor
final class NoticeLog: ObservableObject {
    static let shared = NoticeLog()
    @Published private(set) var items: [LoggedNotice]
    @Published private(set) var unread: Int

    private init() {
        let d = UserDefaults.standard
        let all = d.data(forKey: "noticeLog").flatMap { try? JSONDecoder().decode([LoggedNotice].self, from: $0) } ?? []
        items = all.filter { $0.at > Date().addingTimeInterval(-7 * 86400) }
        unread = d.integer(forKey: "noticeUnread")
    }

    private func persist() {
        UserDefaults.standard.set(try? JSONEncoder().encode(items), forKey: "noticeLog")
        UserDefaults.standard.set(unread, forKey: "noticeUnread")
    }

    /// Keep one (once: the same notification seen twice within a few seconds is the same one).
    func add(key: String, title: String, body: String, kind: String, at: Date = Date()) {
        guard !title.isEmpty, !items.contains(where: { $0.key == key && abs($0.at.timeIntervalSince(at)) < 15 && $0.title == title }) else { return }
        items.insert(LoggedNotice(key: key, title: title, body: body, kind: kind, at: at), at: 0)
        items.sort { $0.at > $1.at }
        if items.count > 150 { items.removeLast(items.count - 150) }
        unread += 1
        persist()
    }

    func markRead() { unread = 0; persist() }
    func clear() { items = []; unread = 0; persist() }

    /// You opened the app: what came in while it was closed goes into the list, and off the lock screen.
    func collectDelivered() async {
        let c = UNUserNotificationCenter.current()
        let delivered = await c.deliveredNotifications()
        for n in delivered {
            let content = n.request.content
            add(key: n.request.identifier, title: content.title, body: content.body, kind: Notices.kind(of: content.title, content.userInfo), at: n.date)
        }
        c.removeAllDeliveredNotifications()
    }
}

/// Takes old notifications off the lock screen while the app is awake in the background (a ride's GPS, a region, a
/// background refresh): what's old is `NoticeExpiry`'s rule per kind. At most once a minute (0.24.2).
/// (0.42.25) And a ride's notices that no longer apply (`NoticeExpiry.clearedOn`): the next leg starts, the ride ends, a
/// stop passes; "started by itself" sooner while the Live Activity shows the ride (`liveActivity`).
enum NoticeSweep {
    private static let last = OSAllocatedUnfairLock<Date>(initialState: .distantPast)
    private static let activity = OSAllocatedUnfairLock<Bool>(initialState: false)

    /// The ride's Live Activity is on the lock screen (the trip says so as it starts and ends one).
    static func liveActivity(_ on: Bool) { activity.withLock { $0 = on } }

    static func soon(now: Date = Date()) {
        let go = last.withLock { (t: inout Date) -> Bool in
            guard now.timeIntervalSince(t) >= 60 else { return false }
            t = now; return true
        }
        guard go else { return }
        let la: Bool = activity.withLock { $0 }
        Task.detached(priority: .utility) {
            let c = UNUserNotificationCenter.current()
            let delivered = await c.deliveredNotifications().map { (id: $0.request.identifier, at: $0.date) }
            let old = NoticeExpiry.due(delivered, now: Date(), liveActivity: la)
            if !old.isEmpty { c.removeDeliveredNotifications(withIdentifiers: old) }
        }
    }

    /// A moment of the ride: its notices that no longer apply go now. `onlyWithActivity`: only while the Live Activity
    /// shows the ride (a stop passing: else the notice is all the lock screen has).
    /// Only those delivered before the moment: not one the moment itself just posted.
    static func drop(_ m: NoticeExpiry.Moment, onlyWithActivity: Bool = false) {
        if onlyWithActivity, !activity.withLock({ $0 }) { return }
        let at = Date()
        Task.detached(priority: .utility) {
            let c = UNUserNotificationCenter.current()
            let ids: [String] = await c.deliveredNotifications().filter { $0.date < at }.map { $0.request.identifier }
            let gone: [String] = NoticeExpiry.due(ids, on: m)
            if !gone.isEmpty { c.removeDeliveredNotifications(withIdentifiers: gone) }
        }
    }
}
