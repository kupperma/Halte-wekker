import AppIntents
import SwiftUI
import WidgetKit

// 0.43.3 (design Wear2Widgets, Wear2Lock): "What to wear" on the home screen (small) and the lock screen (round and
// wide): the temperature when you leave for your next ride and what to wear, the same items as the app's sentence.
// Like Next leave it has no App Group: the same settings (your home and school, by `NextLeaveIntent`), its own
// planner question for the next ride and its own Open-Meteo answer at both ends. After the evening it is tomorrow
// morning's ride. Tap: What to wear in the app.

struct WearEntry: TimelineEntry {
    let date: Date
    let set: Bool
    var leave: Date? = nil
    var line: String = ""
    var tomorrow = false
    var wear: WearForecast.Line? = nil
}

struct WearProvider: AppIntentTimelineProvider {
    static let sample: WearEntry = WearEntry(
        date: Date(), set: true, leave: Date().addingTimeInterval(20 * 60), line: "305",
        wear: WearForecast.Line(items: [.winterCoat, .scarf, .gloves], temp: 1, feels: -3, code: 3, wet: false, wetLater: false, day: true, uv: 0))

    func placeholder(in context: Context) -> WearEntry { Self.sample }

    func snapshot(for configuration: NextLeaveIntent, in context: Context) async -> WearEntry {
        if context.isPreview { return Self.sample }
        return await make(configuration, now: Date())
    }

    func timeline(for configuration: NextLeaveIntent, in context: Context) async -> Timeline<WearEntry> {
        let now = Date()
        let e = await make(configuration, now: now)
        // ask again in half an hour, or just after the ride's leave time
        var reload: Date = now.addingTimeInterval(30 * 60)
        if let l = e.leave, l > now, l.addingTimeInterval(60) < reload { reload = l.addingTimeInterval(60) }
        return Timeline(entries: [e], policy: e.set ? .after(reload) : .never)
    }

    private func make(_ c: NextLeaveIntent, now: Date) async -> WearEntry {
        guard let h = c.home?.stop, let s = c.school?.stop else { return WearEntry(date: now, set: false) }
        let cal = Calendar.current
        let minute: Int = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
        let switchAt: Int = min(23, max(0, c.switchHour)) * 60
        // the evening: tomorrow morning's ride to school; else the commute leg of now
        let tomorrow: Bool = minute >= WearDay.evening
        let out: Bool = tomorrow || LeaveCore.toSchool(minute: minute, switchAt: switchAt)
        let from: StopBoardCore.Stop = out ? h : s
        let to: StopBoardCore.Stop = out ? s : h
        let walk: Int = min(60, max(0, out ? c.walkHome : c.walkSchool))
        let at: Date = tomorrow ? (cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) ?? now).addingTimeInterval(7 * 3600) : now
        let b: Int = LeaveCore.buffer(c.buffer)
        var leave: Date? = nil
        var arrive: Date? = nil
        var lineName = ""
        if let url = LeaveCore.planURL(from: WidgetSourceCore.planPlace(from.id), to: WidgetSourceCore.planPlace(to.id), at: at) {
            var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
            r.setValue(StopBoardCore.userAgent, forHTTPHeaderField: "User-Agent")
            if let (data, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 {
                let list = LeaveCore.parsePlan(data, walk: WidgetSourceCore.isPlace(from.id) ? nil : walk, toDoor: WidgetSourceCore.isPlace(to.id))
                if let o = LeaveCore.pick(list, now: at, buffer: b, beThere: nil) {
                    leave = LeaveCore.leaveAt(o, buffer: b); arrive = o.arrival; lineName = o.line
                }
            }
        }
        let go: Date = leave ?? at
        async let a = WearForecast.hours(lat: from.lat, lon: from.lon, userAgent: StopBoardCore.userAgent)
        async let d = WearForecast.hours(lat: to.lat, lon: to.lon, userAgent: StopBoardCore.userAgent)
        let (here, there) = await (a, d)
        let w = WearForecast.line(from: here, to: there, leave: go, arrive: arrive ?? go.addingTimeInterval(3600))
        return WearEntry(date: now, set: true, leave: leave, line: lineName, tomorrow: tomorrow, wear: w)
    }
}

private let wearClock: DateFormatter = {
    let f = DateFormatter(); f.dateFormat = "HH:mm"; return f
}()
private let wearDay: DateFormatter = {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.dateFormat = "EEE"; return f
}()

struct WearWidgetView: View {
    let entry: WearEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetRenderingMode) private var mode

    private var look: LiveLook { LiveLook.of(scheme) }

    var body: some View {
        content
            .widgetURL(WearForecast.link)
            .containerBackground(for: .widget) { look.surface }
    }

    /// "Leave 07:12", after the evening "Tue 07:12".
    private var lead: String {
        guard let l = entry.leave else { return entry.tomorrow ? "Tomorrow" : "Now" }
        return entry.tomorrow ? "\(wearDay.string(from: l)) \(wearClock.string(from: l))" : "Leave \(wearClock.string(from: l))"
    }

    @ViewBuilder private var content: some View {
        if !entry.set {
            VStack(alignment: .leading, spacing: 2) {
                Text("What to wear").font(.headline)
                Text(family == .systemSmall ? "Touch and hold, then Edit Widget to pick your home and school." : "Hold to edit")
                    .font(.caption).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if let w = entry.wear {
            switch family {
            case .accessoryCircular: circular(w)
            case .accessoryRectangular: rectangular(w)
            default: small(w)
            }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("What to wear").font(.headline)
                Text("No forecast just now").font(.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func small(_ w: WearForecast.Line) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(lead).font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(look.secondary).lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: WearWidgetView.sky(w)).font(.caption.weight(.semibold)).foregroundStyle(look.secondary)
            }
            Text(WearTrip.deg(w.temp)).font(.system(size: 46, weight: .bold)).monospacedDigit().foregroundStyle(look.text)
                .lineLimit(1).minimumScaleFactor(0.6).padding(.top, 4)
            Text("feels \(WearTrip.deg(w.feels))").font(.subheadline.weight(.bold)).monospacedDigit()
                .foregroundStyle(mode == .fullColor && w.tone == .cold ? Color(hex: scheme == .dark ? 0x8CCBFF : 0x1764A8) : look.text)
            Spacer(minLength: 0)
            WearIconRow(items: w.items, look: look, size: 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(lead). \(WearTrip.deg(w.temp)), feels \(WearTrip.deg(w.feels)). Wear: \(w.sentence)")
    }

    /// Round: a thermometer (never a sky that could show sun on a grey day), the temperature, the feels under it.
    private func circular(_ w: WearForecast.Line) -> some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: "thermometer.medium").font(.system(size: 11, weight: .semibold))
                Text(WearTrip.deg(w.temp)).font(.system(size: 20, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                Text(WearTrip.deg(w.feels)).font(.system(size: 11, weight: .semibold)).monospacedDigit()
            }
            .widgetAccentable()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(WearTrip.deg(w.temp)), feels \(WearTrip.deg(w.feels))")
    }

    /// Wide: the leave time and line on top, the items as icons, then the temperature.
    private func rectangular(_ w: WearForecast.Line) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(entry.line.isEmpty ? lead : "\(lead) · \(entry.line)").font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            HStack(spacing: 6) {
                ForEach(Array(w.items.prefix(4).enumerated()), id: \.offset) { _, it in WearItemIcon(item: it, size: 18) }
                Text(WearTrip.deg(w.temp)).font(.subheadline.weight(.semibold)).monospacedDigit()
                Spacer(minLength: 0)
            }
            .widgetAccentable()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(lead). Wear: \(w.sentence). \(WearTrip.deg(w.temp))")
    }

    static func sky(_ w: WearForecast.Line) -> String {
        switch w.code {
        case 0: return w.day ? "sun.max" : "moon.stars"
        case 1, 2: return w.day ? "cloud.sun" : "cloud.moon"
        case 45, 48: return "cloud.fog"
        case 51...57: return "cloud.drizzle"
        case 61...67, 80...82: return "cloud.rain"
        case 71...77, 85, 86: return "cloud.snow"
        case 95...99: return "cloud.bolt.rain"
        default: return "cloud"
        }
    }
}

struct WhatToWearWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "WhatToWear", intent: NextLeaveIntent.self, provider: WearProvider()) { entry in
            WearWidgetView(entry: entry)
        }
        .configurationDisplayName("What to wear")
        .description("The temperature when you leave for your next ride, and what to wear for its walks and waits.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}
