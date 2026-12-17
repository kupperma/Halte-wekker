import AppIntents
import SwiftUI
import WidgetKit

// 0.42.18: "Next leave" on the home screen (small, medium) and the lock screen: when to walk out the door for the next
// ride of your commute (to school in the morning, home from the hour you pick), its line, departure, arrival and live
// delay; once its leave time has gone, the next one. Like "Next departures" (`StopWidget`) it asks Transitous itself
// (`LeaveCore.planURL`, its planner from stop to stop) on its own timeline, with what it needs in the widget's own
// settings (your home stop, your school stop, the walks): no App Group, nothing shared with the app.

struct NextLeaveIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Next leave"
    static var description = IntentDescription("When to walk out the door for your next ride to school or home.")

    // (0.42.19) a stop, or an address or a place: then the walk from it is the planner's
    @Parameter(title: "Home (stop or address)")
    var home: StopEntity?

    @Parameter(title: "School (stop or address)")
    var school: StopEntity?

    @Parameter(title: "Walk to the home stop (min)", default: 5)
    var walkHome: Int

    @Parameter(title: "Walk to the school stop (min)", default: 5)
    var walkSchool: Int

    @Parameter(title: "Head home from (hour)", default: 12)
    var switchHour: Int

    @Parameter(title: "Buffer (min)", default: 1)
    var buffer: Int

    init() {}
}

struct LeaveEntry: TimelineEntry {
    let date: Date
    let option: LeaveCore.Option?
    let then: LeaveCore.Option?
    let toSchool: Bool
    let buffer: Int
    /// Home and school stops picked.
    let set: Bool
    var origin: StopBoardCore.Stop? = nil
    /// "Not refreshed" (an older answer), or nil.
    var note: String? = nil
    /// (0.43.3) What to wear for the ride (its own Open-Meteo answer), when known.
    var wear: WearForecast.Line? = nil
}

/// The last answer per direction, in the widget's own defaults (not shared with the app).
private enum LeaveCache {
    static func load(_ key: String) -> [LeaveCore.Option]? {
        guard let d = UserDefaults.standard.data(forKey: "leave." + key) else { return nil }
        return try? JSONDecoder().decode([LeaveCore.Option].self, from: d)
    }
    static func save(_ key: String, _ list: [LeaveCore.Option]) {
        if let d = try? JSONEncoder().encode(list) { UserDefaults.standard.set(d, forKey: "leave." + key) }
    }
}

struct LeaveProvider: AppIntentTimelineProvider {
    static let sample: LeaveEntry = {
        let now = Date()
        func o(_ line: String, _ m: Double, _ late: Double) -> LeaveCore.Option {
            LeaveCore.Option(line: line, train: false, from: "Veghel, Busstation", departure: now.addingTimeInterval((m + late) * 60),
                             scheduled: now.addingTimeInterval(m * 60), arrival: now.addingTimeInterval((m + late + 34) * 60),
                             live: true, cancelled: false, walk: 6)
        }
        return LeaveEntry(date: now, option: o("305", 12, 2), then: o("306", 27, 0), toSchool: true, buffer: 1, set: true)
    }()

    func placeholder(in context: Context) -> LeaveEntry { Self.sample }

    private struct Leg {
        let from: StopBoardCore.Stop
        let to: StopBoardCore.Stop
        let walk: Int
        let toSchool: Bool
        var key: String { from.id + ">" + to.id }
        /// From an address or a place: the planner's own walk from there.
        var walkFromPlan: Bool { WidgetSourceCore.isPlace(from.id) }
        var toDoor: Bool { WidgetSourceCore.isPlace(to.id) }
    }

    private func leg(_ c: NextLeaveIntent, at now: Date) -> Leg? {
        guard let h = c.home?.stop, let s = c.school?.stop else { return nil }
        let minute: Int = Calendar.current.component(.hour, from: now) * 60 + Calendar.current.component(.minute, from: now)
        let switchAt: Int = min(23, max(0, c.switchHour)) * 60
        let out: Bool = LeaveCore.toSchool(minute: minute, switchAt: switchAt)
        let walk: Int = min(60, max(0, out ? c.walkHome : c.walkSchool))
        return out ? Leg(from: h, to: s, walk: walk, toSchool: true) : Leg(from: s, to: h, walk: walk, toSchool: false)
    }

    private func fetch(_ l: Leg, now: Date) async -> [LeaveCore.Option]? {
        let a: String = WidgetSourceCore.planPlace(l.from.id)
        let b: String = WidgetSourceCore.planPlace(l.to.id)
        guard let url = LeaveCore.planURL(from: a, to: b, at: now) else { return nil }
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        r.setValue(StopBoardCore.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: r),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        let walk: Int? = l.walkFromPlan ? nil : l.walk
        let list: [LeaveCore.Option] = LeaveCore.parsePlan(data, walk: walk, toDoor: l.toDoor)
        return list.isEmpty ? nil : list
    }

    private func entry(_ list: [LeaveCore.Option], at t: Date, leg l: Leg, buffer b: Int, note: String?,
                       wear: WearForecast.Line? = nil) -> LeaveEntry {
        let o: LeaveCore.Option? = LeaveCore.pick(list, now: t, buffer: b, beThere: nil)
        let then: LeaveCore.Option? = o.flatMap { LeaveCore.after($0, in: list) }
        return LeaveEntry(date: t, option: o, then: then, toSchool: l.toSchool, buffer: b, set: true, origin: l.from, note: note, wear: wear)
    }

    /// (0.43.3) What to wear for the next ride: the forecast where you set off and where you're going.
    private func wear(_ list: [LeaveCore.Option], leg l: Leg, buffer b: Int, now: Date) async -> WearForecast.Line? {
        guard let o = LeaveCore.pick(list, now: now, buffer: b, beThere: nil) else { return nil }
        async let a = WearForecast.hours(lat: l.from.lat, lon: l.from.lon, userAgent: StopBoardCore.userAgent)
        async let c = WearForecast.hours(lat: l.to.lat, lon: l.to.lon, userAgent: StopBoardCore.userAgent)
        let (here, there) = await (a, c)
        return WearForecast.line(from: here, to: there, leave: LeaveCore.leaveAt(o, buffer: b), arrive: o.arrival)
    }

    func snapshot(for configuration: NextLeaveIntent, in context: Context) async -> LeaveEntry {
        let now = Date()
        guard let l = leg(configuration, at: now) else {
            return context.isPreview ? Self.sample : LeaveEntry(date: now, option: nil, then: nil, toSchool: true, buffer: 1, set: false)
        }
        let b: Int = LeaveCore.buffer(configuration.buffer)
        let list: [LeaveCore.Option] = await fetch(l, now: now) ?? LeaveCache.load(l.key) ?? []
        let w: WearForecast.Line? = await wear(list, leg: l, buffer: b, now: now)
        return entry(list, at: now, leg: l, buffer: b, note: nil, wear: w)
    }

    func timeline(for configuration: NextLeaveIntent, in context: Context) async -> Timeline<LeaveEntry> {
        let now = Date()
        guard let l = leg(configuration, at: now) else {
            return Timeline(entries: [LeaveEntry(date: now, option: nil, then: nil, toSchool: true, buffer: 1, set: false)], policy: .never)
        }
        let b: Int = LeaveCore.buffer(configuration.buffer)
        let fresh: [LeaveCore.Option]? = await fetch(l, now: now)
        if let fresh { LeaveCache.save(l.key, fresh) }
        let list: [LeaveCore.Option] = fresh ?? LeaveCache.load(l.key) ?? []
        let note: String? = fresh == nil ? "Not refreshed" : nil
        let w: WearForecast.Line? = await wear(list, leg: l, buffer: b, now: now)
        // ask again in 12 minutes (10 without an answer), and at the hour it turns round; (power P3, 2.4) while the leave
        // is more than 90 minutes off an hour before it (an hour at most by day, 2 hours at night: `WidgetPace.leave`)
        let picked: LeaveCore.Option? = LeaveCore.pick(list, now: now, buffer: b, beThere: nil)
        let leaveIn: TimeInterval? = picked.map { LeaveCore.leaveAt($0, buffer: b).timeIntervalSince(now) }
        var reload: Date = now.addingTimeInterval(WidgetPace.leave(leaveIn: leaveIn, minute: WidgetPace.minute(of: now), failed: fresh == nil))
        let cal = Calendar.current
        let hour: Int = min(23, max(0, configuration.switchHour))
        if let turn = cal.nextDate(after: now, matching: DateComponents(hour: hour, minute: 0), matchingPolicy: .nextTime), turn < reload {
            reload = turn
        }
        // a line a minute ("Leave in 6 min"), and just after each leave time goes
        var times: [Date] = LeaveCore.changes(list, now: now, buffer: b, until: reload)
        var m: Date = now
        while times.count < 40 {
            let s: Double = (m.timeIntervalSince1970 / 60).rounded(.down) * 60 + 60
            m = Date(timeIntervalSince1970: s)
            if m >= reload { break }
            times.append(m)
        }
        let sorted: [Date] = Array(Set(times)).sorted()
        let entries: [LeaveEntry] = sorted.map { entry(list, at: $0, leg: l, buffer: b, note: note, wear: w) }
        return Timeline(entries: entries, policy: .after(reload))
    }
}

private let leaveClock: DateFormatter = {
    let f = DateFormatter(); f.dateFormat = "HH:mm"; return f
}()
private func lhm(_ d: Date) -> String { leaveClock.string(from: d) }

struct LeaveView: View {
    let entry: LeaveEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme

    private var look: LiveLook { LiveLook.of(scheme) }

    var body: some View {
        content
            .widgetURL(entry.origin.flatMap { o in WidgetSourceCore.isPlace(o.id) ? nil : StopBoardCore.link(o) })
            .containerBackground(for: .widget) { look.surface }
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .accessoryRectangular: rectangular
        default: home
        }
    }

    private var direction: String { entry.toSchool ? "To school" : "Home" }

    private func kind(_ o: LeaveCore.Option) -> VehicleKind { o.train ? (o.line == "SPR" ? .sprinter : .ic) : .bus }

    private func warn(_ o: LeaveCore.Option) -> Bool { o.cancelled || o.delay >= 3 }

    // MARK: lock screen

    @ViewBuilder private var rectangular: some View {
        if !entry.set {
            VStack(alignment: .leading, spacing: 2) {
                Text("Next leave").font(.headline)
                Text("Hold to edit and pick your stops").font(.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if let o = entry.option {
            VStack(alignment: .leading, spacing: 1) {
                Text(LeaveCore.leaveText(o, now: entry.date, buffer: entry.buffer, hhmm: lhm)).font(.headline).monospacedDigit().lineLimit(1)
                HStack(spacing: 4) {
                    Text(o.line).font(.caption.weight(.bold))
                    Text(lhm(o.departure)).font(.caption.weight(.semibold)).monospacedDigit()
                    if !LeaveCore.delayText(o).isEmpty {
                        Text(LeaveCore.delayText(o)).font(.caption).monospacedDigit().lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                Text("\(direction) \(lhm(o.arrival))").font(.caption).monospacedDigit().lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(direction).font(.headline)
                Text("No ride found just now").font(.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: home screen

    @ViewBuilder private var home: some View {
        if !entry.set {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: "figure.walk.departure").font(.title3.weight(.semibold)).foregroundStyle(look.accent)
                Text("Next leave").font(.headline).foregroundStyle(look.text)
                Text("Touch and hold, then Edit Widget to pick your home and school: a stop or an address.").font(.caption).foregroundStyle(look.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    header
                    if let o = entry.option {
                        ride(o)
                    } else {
                        Spacer(minLength: 0)
                        Text("No ride found just now.").font(.footnote).foregroundStyle(look.secondary)
                        Spacer(minLength: 0)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                if family == .systemMedium, entry.option != nil, let w = entry.wear {
                    Rectangle().fill(look.secondary.opacity(0.25)).frame(width: 1)
                    Link(destination: WearForecast.link) { WearColumn(line: w, look: look) }
                        .frame(width: 132)
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 5) {
            Image(systemName: entry.toSchool ? "graduationcap.fill" : "house.fill").font(.caption.weight(.bold)).foregroundStyle(look.accent)
            Text(direction).font(.caption.weight(.bold)).foregroundStyle(look.text).lineLimit(1)
            Spacer(minLength: 0)
            if let n = entry.note {
                Text(n).font(.caption2).foregroundStyle(look.secondary).lineLimit(1)
            } else if family == .systemSmall, let w = entry.wear {
                // (0.43.3) the temperature when you leave; the medium one has the whole outfit
                Text(WearTrip.deg(w.temp)).font(.caption.weight(.bold)).monospacedDigit().foregroundStyle(look.text)
            }
        }
    }

    @ViewBuilder private func ride(_ o: LeaveCore.Option) -> some View {
        let leave: Date = LeaveCore.leaveAt(o, buffer: entry.buffer)
        let words: String = LeaveCore.leaveText(o, now: entry.date, buffer: entry.buffer, hhmm: lhm)
        let delay: String = LeaveCore.delayText(o)
        VStack(alignment: .leading, spacing: 3) {
            Text(lhm(leave)).font(.system(size: family == .systemSmall ? 30 : 34, weight: .bold)).monospacedDigit()
                .foregroundStyle(look.text).lineLimit(1).minimumScaleFactor(0.7)
            Text(words).font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(look.accent).lineLimit(1)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                pill(o)
                Text(lhm(o.departure)).font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(look.text)
                    .strikethrough(o.cancelled)
                if !delay.isEmpty {
                    Text(delay).font(.caption2.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(warn(o) ? look.warning : look.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 4) {
                Text("arrive \(lhm(o.arrival))").font(.caption2).monospacedDigit().foregroundStyle(look.secondary).lineLimit(1)
                if family != .systemSmall {
                    Text("· from \(o.from)").font(.caption2).foregroundStyle(look.secondary).lineLimit(1)
                    Spacer(minLength: 4)
                    if let t = entry.then {
                        Text("Then \(lhm(t.departure))").font(.caption2.weight(.semibold)).monospacedDigit().foregroundStyle(look.secondary)
                            .lineLimit(1).layoutPriority(1)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func pill(_ o: LeaveCore.Option) -> some View {
        // (0.42.19) readable tinted and on the lock screen too
        WidgetLinePill(text: o.line, fill: look.pill(kind(o)), ink: look.pillText(kind(o)))
    }
}

/// (0.43.3, design Wear2Widgets) The medium Next leave's right half: the temperature when you leave and its feels,
/// the outfit in words and the same items as icons. Tinted and clear: one colour, the icons outlined.
struct WearColumn: View {
    let line: WearForecast.Line
    let look: LiveLook
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(WearTrip.deg(line.temp)).font(.system(size: 28, weight: .bold)).monospacedDigit().foregroundStyle(look.text)
                Text("feels \(WearTrip.deg(line.feels))").font(.caption.weight(.bold)).monospacedDigit()
                    .foregroundStyle(mode == .fullColor && line.tone == .cold ? Color(hex: 0x8CCBFF) : look.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            Text(line.sentence).font(.caption.weight(.bold)).foregroundStyle(look.text).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            WearIconRow(items: line.items, look: look, size: 18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(WearTrip.deg(line.temp)), feels \(WearTrip.deg(line.feels)). Wear: \(line.sentence)")
    }
}

/// The items as icons on soft squares (accented in tinted and clear looks).
struct WearIconRow: View {
    let items: [WearTrip.Item]
    let look: LiveLook
    var size: CGFloat = 20
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        HStack(spacing: 5) {
            ForEach(Array(items.prefix(4).enumerated()), id: \.offset) { _, it in
                WearItemIcon(item: it, size: size)
                    .foregroundStyle(look.text)
                    .frame(width: size + 10, height: size + 10)
                    .background(look.text.opacity(mode == .fullColor ? 0.08 : 0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .widgetAccentable()
            }
        }
    }
}

struct NextLeaveWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "NextLeave", intent: NextLeaveIntent.self, provider: LeaveProvider()) { entry in
            LeaveView(entry: entry)
        }
        .configurationDisplayName("Next leave")
        .description("When to walk out the door for your next ride to school or home, with live delays.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}
