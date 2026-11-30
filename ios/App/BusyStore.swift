import Foundation
import UserNotifications

/// 0.42.18: your "Was it full?" answers after a bus ride, on this phone only, and what they say about a ride you'd take
/// ("Often full", "Less busy: 07:41"). Trains go by their crowd forecast (NS, iRail). The rules are `BusyBus`'s.
@MainActor
final class BusyStore: ObservableObject {
    static let shared = BusyStore()
    static let key = "busy.reports"
    nonisolated static let categoryId = "BUSYASK"
    nonisolated static let idPrefix = "busy-"
    nonisolated static let actionFull = "BUSY_FULL"
    nonisolated static let actionBusy = "BUSY_BUSY"
    nonisolated static let actionFine = "BUSY_FINE"

    @Published private(set) var reports: [BusyBus.Report] = []

    private init() {
        if let d = UserDefaults.standard.data(forKey: Self.key), let r = try? JSONDecoder().decode([BusyBus.Report].self, from: d) {
            reports = r
        }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(reports) { UserDefaults.standard.set(d, forKey: Self.key) }
    }

    /// The question's buttons: Full, Busy, Fine (each answers in the background, the app stays shut).
    nonisolated static var category: UNNotificationCategory {
        let full = UNNotificationAction(identifier: actionFull, title: BusyBus.Level.full.word, options: [])
        let busy = UNNotificationAction(identifier: actionBusy, title: BusyBus.Level.busy.word, options: [])
        let fine = UNNotificationAction(identifier: actionFine, title: BusyBus.Level.fine.word, options: [])
        return UNNotificationCategory(identifier: categoryId, actions: [full, busy, fine], intentIdentifiers: [], options: [])
    }

    // MARK: asking

    /// After a bus ride: the quiet question (no sound), a minute after you got off.
    func ask(line: String, stop: String, scheduled: Date) {
        let cal = Calendar.current
        let w = BusyBus.ask(line: line)
        let c = UNMutableNotificationContent()
        c.title = w.title
        c.body = w.body
        c.sound = nil
        c.interruptionLevel = .passive
        c.categoryIdentifier = Self.categoryId
        c.userInfo = ["kind": "info", "busyLine": line, "busyStop": BusyBus.stopKey(stop),
                      "busyWeekday": BusyBus.weekday(scheduled, calendar: cal), "busyMinute": NearbySlot.minute(scheduled, calendar: cal)]
        let id = Self.idPrefix + "ask"                 // (0.42.25) one at a time: a new one replaces the last (as Android)
        let t = UNTimeIntervalNotificationTrigger(timeInterval: 60, repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: t)) { _ in }
    }

    /// An answer from the question's buttons (nil: not one of them).
    nonisolated static func report(action: String, info: [AnyHashable: Any], at: Date) -> BusyBus.Report? {
        let level: BusyBus.Level
        switch action {
        case actionFull: level = .full
        case actionBusy: level = .busy
        case actionFine: level = .fine
        default: return nil
        }
        guard let line = info["busyLine"] as? String, let stop = info["busyStop"] as? String,
              let wd = (info["busyWeekday"] as? NSNumber)?.intValue, let m = (info["busyMinute"] as? NSNumber)?.intValue else { return nil }
        return BusyBus.Report(line: line, stop: stop, weekday: wd, minute: m, level: level, at: at)
    }

    func add(_ r: BusyBus.Report) {
        reports = BusyBus.add(reports, r, now: Date())
        save()
        FieldLog.shared.add(.ride, "busy · \(r.line): \(r.level.word.lowercased())")
    }

    // MARK: what it says

    /// How full a ride usually is: a bus by your answers, a train by its crowd forecast (`crowd`: 0 not known).
    func level(_ r: Ride, crowd: Int) -> BusyBus.Level? {
        if r.isTrain { return BusyBus.fromCrowd(crowd) }
        let cal = Calendar.current
        let at: Date = r.scheduledDeparture
        return BusyBus.predict(reports, line: r.line, stop: BusyBus.stopKey(r.fromStop), weekday: BusyBus.weekday(at, calendar: cal),
                               minute: NearbySlot.minute(at, calendar: cal), now: Date())
    }

    /// A way's level: its fullest ride that's known.
    func level(_ t: DoorTrip, crowd: (Ride) -> Int) -> BusyBus.Level? {
        let known: [BusyBus.Level] = t.rides.compactMap { level($0, crowd: crowd($0)) }
        return known.max { $0.rawValue < $1.rawValue }
    }

    /// For one way among others: often full, and the less busy one that still gets you there in time ("07:41").
    func note(for t: DoorTrip, among: [DoorTrip], beThere: Date?, crowd: (Ride) -> Int) -> (full: Bool, less: String?) {
        guard !reports.isEmpty || t.rides.contains(where: \.isTrain) else { return (false, nil) }
        guard level(t, crowd: crowd) == .full else { return (false, nil) }
        let full = BusyBus.Choice(id: t.id, departure: t.first.departure, arrival: t.end, level: .full)
        let others: [BusyBus.Choice] = among.map { BusyBus.Choice(id: $0.id, departure: $0.first.departure, arrival: $0.end, level: level($0, crowd: crowd)) }
        let by: Date = BusyBus.deadline(beThere: beThere, fullArrival: t.end)
        let less: BusyBus.Choice? = BusyBus.lessBusy(full, among: others, deadline: by, now: Date())
        return (true, less.map { Fmt.hhmm($0.departure) })
    }
}
