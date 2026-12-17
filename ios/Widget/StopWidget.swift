import AppIntents
import SwiftUI
import WidgetKit

// 0.37: the home-screen and lock-screen widget — the next departures from a stop you pick in the widget's own settings
// (Transitous's stop search), with live delays. It asks Transitous itself on its timeline (every 12 minutes or so, as
// WidgetKit allows), so it needs nothing from the app: no App Group. A tap opens the app on that stop.
// 0.42.19: one stop, two stops (two sections; one list on the lock screen), or Near me (the nearest stops with something
// leaving, where you are: the location the app was allowed, `WidgetLocator`; without a fix the last ones it found). A
// stop can be an address or a place too: then the nearest stop around it (`WidgetSourceCore`).

enum StopSource: String, AppEnum {
    case one, two, nearMe

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Show"
    static var caseDisplayRepresentations: [StopSource: DisplayRepresentation] = [
        .one: "One stop",
        .two: "Two stops",
        .nearMe: "Near me"
    ]

    var core: WidgetSourceCore.Source {
        switch self {
        case .one: return .one
        case .two: return .two
        case .nearMe: return .nearMe
        }
    }
}

struct PickStopIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Pick a stop"
    static var description = IntentDescription("The next buses and trains from one or two stops you pick, or from the stops near you.")

    @Parameter(title: "Show", default: .one)
    var source: StopSource

    @Parameter(title: "Stop")
    var stop: StopEntity?

    @Parameter(title: "Second stop")
    var stop2: StopEntity?

    static var parameterSummary: some ParameterSummary {
        Switch(\.$source) {
            Case(.two) {
                Summary("\(\.$source)") {
                    \.$stop
                    \.$stop2
                }
            }
            Case(.nearMe) {
                Summary("\(\.$source)")
            }
            DefaultCase {
                Summary("\(\.$source)") {
                    \.$stop
                }
            }
        }
    }

    init() {}
}

struct StopBoardEntry: TimelineEntry {
    struct Board: Equatable {
        let stop: StopBoardCore.Stop
        /// Everything it knows (the view shows what's still to leave at the entry's date).
        let departures: [StopBoardCore.Departure]
    }

    let date: Date
    let boards: [Board]
    /// Something picked (a stop, two, or Near me).
    var set: Bool = true
    /// Near me: the stops around you.
    var near: Bool = false
    /// Near me without your location and with nothing found before.
    var needsLocation: Bool = false
    /// "Not refreshed", "Last known stops" (an older answer), or nil.
    var note: String? = nil

    var stop: StopBoardCore.Stop? { boards.first?.stop }
}

/// The last answer per stop, and the last stops found near you or around a place, in the widget's own defaults (not
/// shared with the app): shown when Transitous doesn't answer or there's no fix, for as long as they still have
/// departures to come.
private enum BoardCache {
    static func load(_ id: String) -> [StopBoardCore.Departure]? {
        guard let d = UserDefaults.standard.data(forKey: "board." + id) else { return nil }
        return try? JSONDecoder().decode([StopBoardCore.Departure].self, from: d)
    }
    static func save(_ id: String, _ deps: [StopBoardCore.Departure]) {
        if let d = try? JSONEncoder().encode(deps) { UserDefaults.standard.set(d, forKey: "board." + id) }
    }
    static func loadStops(_ key: String) -> [StopBoardCore.Stop] {
        let ids: [String] = UserDefaults.standard.stringArray(forKey: "stops." + key) ?? []
        return ids.compactMap(StopBoardCore.decode)
    }
    static func saveStops(_ key: String, _ stops: [StopBoardCore.Stop]) {
        let ids: [String] = stops.map(StopBoardCore.encode)
        UserDefaults.standard.set(ids, forKey: "stops." + key)
    }
}

struct StopBoardProvider: AppIntentTimelineProvider {
    /// Rows for one stop.
    private static func count(_ f: WidgetFamily) -> Int {
        switch f {
        case .systemSmall: return 3
        case .systemMedium: return 4
        case .accessoryInline: return 1
        default: return 2
        }
    }

    /// Stops near you: two on the medium widget, else one.
    private static func nearCount(_ f: WidgetFamily) -> Int { f == .systemMedium ? 2 : 1 }

    static let sample: StopBoardEntry = {
        let now = Date()
        func d(_ line: String, _ to: String, _ m: Double, _ late: Double) -> StopBoardCore.Departure {
            .init(line: line, headsign: to, time: now.addingTimeInterval((m + late) * 60), scheduled: now.addingTimeInterval(m * 60),
                  live: true, cancelled: false, train: false)
        }
        let s = StopBoardCore.Stop(id: "sample", name: "Veghel, Busstation", lat: 51.6, lon: 5.5)
        let deps: [StopBoardCore.Departure] = [d("305", "Den Bosch", 4, 2), d("306", "Uden", 15, 0), d("158", "Eindhoven", 22, 0),
                                                d("305", "Den Bosch", 34, 0)]
        return StopBoardEntry(date: now, boards: [StopBoardEntry.Board(stop: s, departures: deps)])
    }()

    func placeholder(in context: Context) -> StopBoardEntry { Self.sample }

    private struct Answer {
        var boards: [StopBoardEntry.Board] = []
        var fresh = true
        var near = false
        var needsLocation = false
        var older = false
    }

    /// The departures from one stop: asked, else the kept answer (false: not answered).
    private func board(_ s: StopBoardCore.Stop, now: Date) async -> (StopBoardEntry.Board, Bool) {
        let fresh: [StopBoardCore.Departure]? = await StopBoardFetch.departures(s.id, from: now.addingTimeInterval(-60))
        if let fresh { BoardCache.save(s.id, fresh) }
        let deps: [StopBoardCore.Departure] = fresh ?? BoardCache.load(s.id) ?? []
        return (StopBoardEntry.Board(stop: s, departures: deps), fresh != nil)
    }

    /// The nearest stops around a spot with something leaving (nil: Transitous didn't answer).
    private func around(lat: Double, lon: Double, want: Int, now: Date) async -> [StopBoardEntry.Board]? {
        guard let near = await StopBoardFetch.nearby(lat: lat, lon: lon) else { return nil }
        let cands: [StopBoardCore.Stop] = Array(near.prefix(4)).map(\.stop)
        let from: Date = now.addingTimeInterval(-60)
        var boards: [String: [StopBoardCore.Departure]] = [:]
        await withTaskGroup(of: (String, [StopBoardCore.Departure]?).self) { g in
            for s in cands {
                let id: String = s.id
                g.addTask { (id, await StopBoardFetch.departures(id, from: from)) }
            }
            for await (id, deps) in g {
                if let deps { boards[id] = deps }
            }
        }
        let picked: [StopBoardCore.Stop] = WidgetSourceCore.pick(cands, boards: boards, want: want, now: now)
        for s in picked { BoardCache.save(s.id, boards[s.id] ?? []) }
        return picked.map { StopBoardEntry.Board(stop: $0, departures: boards[$0.id] ?? []) }
    }

    /// The last stops found for `key` again, with their kept (or new) departures.
    private func again(_ key: String, now: Date) async -> [StopBoardEntry.Board] {
        var out: [StopBoardEntry.Board] = []
        for s in BoardCache.loadStops(key) {
            let (b, _) = await board(s, now: now)
            out.append(b)
        }
        return out
    }

    private func answer(_ c: PickStopIntent, family: WidgetFamily, now: Date) async -> Answer? {
        let first: StopBoardCore.Stop? = c.stop?.stop
        let second: StopBoardCore.Stop? = c.stop2?.stop
        let slots: [WidgetSourceCore.Slot] = WidgetSourceCore.slots(c.source.core, first: first, second: second)
        guard !slots.isEmpty else { return nil }
        var a = Answer()
        for slot in slots {
            switch slot {
            case .stop(let s):
                let (b, ok) = await board(s, now: now)
                a.boards.append(b)
                if !ok { a.fresh = false }
            case .around(let p):
                let key: String = "around." + p.id
                let found: [StopBoardEntry.Board]? = await around(lat: p.lat, lon: p.lon, want: 1, now: now)
                if let found, !found.isEmpty {
                    BoardCache.saveStops(key, found.map(\.stop))
                    a.boards += found
                } else {
                    let last: [StopBoardEntry.Board] = await again(key, now: now)
                    a.boards += last
                    a.fresh = false
                }
            case .here:
                a.near = true
                let want: Int = Self.nearCount(family)
                var found: [StopBoardEntry.Board]? = nil
                if let fix = await WidgetLocator.fix() {
                    found = await around(lat: fix.coordinate.latitude, lon: fix.coordinate.longitude, want: want, now: now)
                }
                if let found, !found.isEmpty {
                    BoardCache.saveStops("near", found.map(\.stop))
                    a.boards += found
                } else {
                    let last: [StopBoardEntry.Board] = await again("near", now: now)
                    let allowed: Bool = WidgetLocator.allowed
                    a.boards += Array(last.prefix(want))
                    a.older = !last.isEmpty
                    a.needsLocation = last.isEmpty && !allowed
                    if last.isEmpty && allowed { a.fresh = false }
                }
            }
        }
        return a
    }

    private func note(_ a: Answer) -> String? {
        if a.older { return "Last known stops" }
        return a.fresh ? nil : "Not refreshed"
    }

    func snapshot(for configuration: PickStopIntent, in context: Context) async -> StopBoardEntry {
        let now = Date()
        guard let a = await answer(configuration, family: context.family, now: now) else {
            return context.isPreview ? Self.sample : StopBoardEntry(date: now, boards: [], set: false)
        }
        if context.isPreview && a.boards.isEmpty { return Self.sample }
        return StopBoardEntry(date: now, boards: a.boards, near: a.near, needsLocation: a.needsLocation, note: note(a))
    }

    func timeline(for configuration: PickStopIntent, in context: Context) async -> Timeline<StopBoardEntry> {
        let now = Date()
        guard let a = await answer(configuration, family: context.family, now: now) else {
            return Timeline(entries: [StopBoardEntry(date: now, boards: [], set: false)], policy: .never)
        }
        let n: Int = Self.count(context.family)
        let all: [StopBoardCore.Departure] = a.boards.flatMap(\.departures)
        // (power P3, 2.4) the board's own refresh: 12 minutes with a departure within the hour, else an hour by day and
        // 2 hours at night (`WidgetPace.stop`); its earlier reloads when the board runs short stay
        let firstIn: TimeInterval? = StopBoardCore.upcoming(all, at: now, count: 1).first.map { $0.time.timeIntervalSince(now) }
        let refresh: TimeInterval = WidgetPace.stop(firstIn: firstIn, minute: WidgetPace.minute(of: now))
        let t = StopBoardCore.timeline(all, now: now, count: n, refresh: refresh)
        var reload: Date = t.reloadAt
        let per: Int = max(1, n / max(1, a.boards.count))
        for b in a.boards {
            let r: Date = StopBoardCore.timeline(b.departures, now: now, count: per, refresh: refresh).reloadAt
            if r < reload { reload = r }
        }
        // no answer, or nothing near you yet: try again in 10 minutes, not at the end of what it had
        if !a.fresh || a.older || a.needsLocation { reload = min(reload, now.addingTimeInterval(10 * 60)) }
        // near you: look again at least every 15 minutes (you may have moved)
        if a.near { reload = min(reload, now.addingTimeInterval(15 * 60)) }
        let dates: [Date] = t.entries.map(\.date).filter { $0 < reload }
        let n2: String? = note(a)
        let when: [Date] = dates.isEmpty ? [now] : dates
        let entries: [StopBoardEntry] = when.map { d in
            StopBoardEntry(date: d, boards: a.boards, near: a.near, needsLocation: a.needsLocation, note: n2)
        }
        return Timeline(entries: entries, policy: .after(reload))
    }
}

private let hhmm: DateFormatter = {
    let f = DateFormatter(); f.dateFormat = "HH:mm"; return f
}()
private func hm(_ d: Date) -> String { hhmm.string(from: d) }

/// A short stop name: "Veghel, Busstation" stays; "Station Breda" is "Breda".
private func shortName(_ s: StopBoardCore.Stop) -> String {
    var n = s.name
    if n.hasPrefix("Station ") { n = String(n.dropFirst(8)) }
    return n
}

/// The stop's name without its town, for a row on the lock screen ("Veghel, Busstation" is "Busstation").
private func rowName(_ s: StopBoardCore.Stop) -> String {
    let n: String = shortName(s)
    guard let i = n.firstIndex(of: ",") else { return n }
    let rest: String = String(n[n.index(after: i)...]).trimmingCharacters(in: .whitespaces)
    return rest.isEmpty ? n : rest
}

struct StopBoardView: View {
    let entry: StopBoardEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme

    private var look: LiveLook { LiveLook.of(scheme) }

    private var link: URL? {
        if entry.needsLocation { return URL(string: WidgetSourceCore.askLocationLink) }
        guard let s = entry.stop, !WidgetSourceCore.isPlace(s.id) else { return nil }
        return StopBoardCore.link(s)
    }

    var body: some View {
        content
            .widgetURL(link)
            .containerBackground(for: .widget) { look.surface }
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .accessoryInline: inline
        case .accessoryRectangular: rectangular
        default: board
        }
    }

    private func rows(_ b: StopBoardEntry.Board, _ n: Int) -> [StopBoardCore.Departure] {
        StopBoardCore.upcoming(b.departures, at: entry.date, count: n)
    }

    /// Two stops on the lock screen: one list, soonest first, each row with its stop.
    private func merged(_ n: Int) -> [WidgetSourceCore.Row] {
        guard entry.boards.count >= 2 else {
            let one: [StopBoardCore.Departure] = entry.boards.first.map { rows($0, n) } ?? []
            return one.map { WidgetSourceCore.Row(board: 0, departure: $0) }
        }
        return WidgetSourceCore.merge(entry.boards[0].departures, entry.boards[1].departures, count: n, now: entry.date)
    }

    private var unsetWords: String { "Pick a stop" }
    private var locationWords: String { "Allow location in Haltewekker" }

    // MARK: lock screen

    @ViewBuilder private var inline: some View {
        if !entry.set {
            Text(unsetWords)
        } else if entry.needsLocation {
            Text(locationWords)
        } else if let r = merged(1).first {
            Text(inlineWords(r))
        } else {
            Text("Nothing leaving soon")
        }
    }

    private func inlineWords(_ r: WidgetSourceCore.Row) -> String {
        let s: StopBoardCore.Stop = entry.boards[r.board].stop
        let t: String = StopBoardCore.timeText(r.departure, hhmm: hm)
        return "\(r.departure.line) \(t) · \(shortName(s))"
    }

    private var rectTitle: String {
        let names: [String] = entry.boards.prefix(2).map { shortName($0.stop) }
        return names.joined(separator: " · ")
    }

    private var rectEmptyTitle: String { entry.near ? "Near me" : "Haltewekker" }

    private var rectEmptyWords: String {
        if entry.needsLocation { return locationWords }
        if !entry.set { return "Hold to edit and pick a stop" }
        return entry.near ? "No stops found near you" : "Nothing leaving soon"
    }

    @ViewBuilder private var rectangular: some View {
        if !entry.set || entry.needsLocation || entry.boards.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(rectEmptyTitle).font(.headline)
                Text(rectEmptyWords).font(.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            let list: [WidgetSourceCore.Row] = merged(2)
            VStack(alignment: .leading, spacing: 1) {
                Text(rectTitle).font(.headline).lineLimit(1)
                if list.isEmpty {
                    Text("Nothing leaving soon").font(.caption)
                }
                ForEach(Array(list.enumerated()), id: \.offset) { _, r in
                    rectRow(r)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func rectRow(_ r: WidgetSourceCore.Row) -> some View {
        let d: StopBoardCore.Departure = r.departure
        let two: Bool = entry.boards.count >= 2
        let label: String = two ? rowName(entry.boards[r.board].stop) : d.headsign
        return HStack(spacing: 4) {
            Text(d.line).font(.caption.weight(.bold))
            Text(label).font(.caption).lineLimit(1)
            Spacer(minLength: 2)
            Text(StopBoardCore.timeText(d, hhmm: hm)).font(.caption.weight(.semibold)).monospacedDigit()
        }
    }

    // MARK: home screen

    @ViewBuilder private var board: some View {
        if !entry.set {
            placeholderView(icon: "bus.fill", title: unsetWords, words: "Touch and hold the widget, then Edit Widget.")
        } else if entry.needsLocation {
            placeholderView(icon: "location.fill", title: "Near me",
                            words: "Open Haltewekker and allow your location, then this shows the stops near you.")
        } else if entry.boards.isEmpty {
            placeholderView(icon: entry.near ? "location.fill" : "bus.fill", title: entry.near ? "Near me" : unsetWords,
                            words: entry.near ? "No stops found near you just now." : "Nothing found just now.")
        } else if entry.boards.count >= 2 {
            twoBoards
        } else {
            oneBoard(entry.boards[0])
        }
    }

    private func placeholderView(icon: String, title: String, words: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon).font(.title3.weight(.semibold)).foregroundStyle(look.accent).widgetAccentable()
            Text(title).font(.headline).foregroundStyle(look.text)
            Text(words).font(.caption).foregroundStyle(look.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func header(_ s: StopBoardCore.Stop, note: String?) -> some View {
        let icon: String = entry.near ? "location.fill" : (s.rail ? "tram.fill" : "bus.fill")
        return HStack(spacing: 5) {
            Image(systemName: icon).font(.caption.weight(.bold)).foregroundStyle(look.accent).widgetAccentable()
            Text(shortName(s)).font(.caption.weight(.bold)).foregroundStyle(look.text).lineLimit(1)
            Spacer(minLength: 0)
            if let n = note {
                Text(n).font(.caption2).foregroundStyle(look.secondary).lineLimit(1)
            }
        }
    }

    private func oneBoard(_ b: StopBoardEntry.Board) -> some View {
        let list: [StopBoardCore.Departure] = rows(b, family == .systemSmall ? 3 : 4)
        return VStack(alignment: .leading, spacing: family == .systemSmall ? 5 : 6) {
            header(b.stop, note: entry.note)
            if list.isEmpty {
                Spacer(minLength: 0)
                Text("Nothing leaving in the next while.").font(.footnote).foregroundStyle(look.secondary)
                Spacer(minLength: 0)
            } else {
                ForEach(Array(list.enumerated()), id: \.offset) { _, d in row(d, compact: false) }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Two stops: two sections, four rows between them (two each, more for one when the other has fewer).
    private var twoBoards: some View {
        let a: StopBoardEntry.Board = entry.boards[0]
        let b: StopBoardEntry.Board = entry.boards[1]
        let ra: [StopBoardCore.Departure] = rows(a, 4)
        let rb: [StopBoardCore.Departure] = rows(b, 4)
        let n: (Int, Int) = WidgetSourceCore.split(total: 4, a: max(1, ra.count), b: max(1, rb.count))
        let la: [StopBoardCore.Departure] = Array(ra.prefix(n.0))
        let lb: [StopBoardCore.Departure] = Array(rb.prefix(n.1))
        return VStack(alignment: .leading, spacing: 4) {
            section(a, la, note: entry.note)
            Rectangle().fill(look.secondary.opacity(0.25)).frame(height: 1)
            section(b, lb, note: nil)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func section(_ b: StopBoardEntry.Board, _ list: [StopBoardCore.Departure], note: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            header(b.stop, note: note)
            if list.isEmpty {
                Text("Nothing leaving soon").font(.caption2).foregroundStyle(look.secondary).lineLimit(1)
                    .frame(minHeight: 16, alignment: .leading)
            }
            ForEach(Array(list.enumerated()), id: \.offset) { _, d in row(d, compact: true) }
        }
    }

    private func pill(_ d: StopBoardCore.Departure, compact: Bool) -> some View {
        let kind: VehicleKind = d.train ? (d.line == "SPR" ? .sprinter : .ic) : .bus
        let size: CGFloat = compact ? 11 : 12
        let w: CGFloat = compact ? 30 : 32
        let h: CGFloat = compact ? 16 : 18
        return WidgetLinePill(text: d.line, fill: look.pill(kind), ink: look.pillText(kind), size: size, minWidth: w, minHeight: h)
    }

    private func row(_ d: StopBoardCore.Departure, compact: Bool) -> some View {
        let warn: Bool = d.cancelled || d.delay >= 3
        return HStack(spacing: 6) {
            pill(d, compact: compact)
            if family != .systemSmall {
                Text(d.headsign).font(.caption).foregroundStyle(look.text).lineLimit(1)
                Spacer(minLength: 4)
            } else {
                Spacer(minLength: 2)
            }
            Text(StopBoardCore.timeText(d, hhmm: hm)).font(.caption.weight(.semibold)).monospacedDigit()
                .foregroundStyle(warn ? look.warning : look.text)
                .strikethrough(d.cancelled)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .combine)
    }
}

struct StopBoardWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "StopDepartures", intent: PickStopIntent.self, provider: StopBoardProvider()) { entry in
            StopBoardView(entry: entry)
        }
        .configurationDisplayName("Next departures")
        .description("The next buses and trains from one or two stops you pick, or from the stops near you, with live delays.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}
