import SwiftUI
import UIKit

/// Settings › Battery & data (0.20.7): what the app itself cost today (GPS, network, CPU, time behind the screen), the
/// mobile data of today and this week, and the last rides. From the app's own counts (`BatteryLog`): iOS gives an app
/// no energy figure of its own. No places, no coordinates. (0.56.0, power P1) Also: the battery outside rides, each
/// request kind's size and rate, the watches, the background wakes, each ride's lock-screen updates and version, and
/// the phone's own count (MetricKit).
struct BatteryDataScreen: View {
    @State private var saved = BatteryLog.shared.snapshot()
    @State private var now = Date()
    @State private var copied = false
    @State private var confirmClear = false

    private var log: BatteryLog { .shared }
    private var todayKey: String { log.dayKey(now) }
    private var today: BatteryDay { saved.days.last { $0.day == todayKey } ?? BatteryDay(day: todayKey) }
    private var mobile: (today: Int, week: Int, measured: Bool) {
        BatteryReport.mobile(saved.days, today: now, calendar: .current, key: { log.dayKey($0) })
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: DS.s4) {
                    Text(batteryLine).font(DS.headline).foregroundStyle(DS.text)
                    // (0.56.0) outside rides, and the readings an unseen charge spoiled
                    if let off = outsideLine {
                        Text(off).font(DS.sub).foregroundStyle(DS.secondary)
                    }
                    // (0.56.0) behind the screen is only the time it really ran; asleep apart
                    Text("On screen \(BatteryReport.duration(today.foreground)) · running behind the screen \(BatteryReport.duration(today.background))"
                         + " · asleep \(BatteryReport.duration(today.suspended))")
                        .font(DS.sub).foregroundStyle(DS.secondary)
                }
                .padding(.vertical, DS.s4)
                .accessibilityElement(children: .combine)
            }
            Section {
                ForEach(Array(BatteryReport.bars(today).enumerated()), id: \.offset) { _, b in BarRow(bar: b) }
            } header: { Text("Today") } footer: {
                Text("Each bar against today’s biggest, by rough weights (a minute of the best GPS counts 1, a radio wake 0.15, a CPU minute 1, a minute behind the screen 0.05). The battery drop is what really happened.")
            }
            Section {
                row("Today", BatteryReport.mb(mobile.today))
                row("This week", BatteryReport.mb(mobile.week))
                row("All data today, Wi‑Fi too", BatteryReport.mb(today.bytes))
            } header: { Text("Mobile data") } footer: {
                Text(mobile.measured || today.requests == 0
                     ? "The bytes really sent and received over the mobile network, headers included."
                     : "Not measured yet: the sizes of what came back are shown instead.")
            }
            let asked = askedRows
            if !asked.isEmpty {
                Section {
                    ForEach(Array(asked.enumerated()), id: \.offset) { _, k in
                        VStack(alignment: .leading, spacing: DS.s4) {
                            row(k.kind.label.prefix(1).uppercased() + k.kind.label.dropFirst(), k.value)
                            Text(k.detail).font(DS.footnote).foregroundStyle(DS.secondary).monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                    }
                } header: { Text("What it asked for today") } footer: {
                    Text("Every request the app made, by kind: the size of each, how many an hour today, and a day this week.")
                }
            }
            Section {
                if let w = saved.watch {
                    Text("Watching now: \(PowerReport.watchLabel(w.kind)), since \(Fmt.hhmm(w.start))").font(DS.sub).foregroundStyle(DS.secondary)
                }
                if saved.watches.isEmpty {
                    Text("No watches yet.").font(DS.sub).foregroundStyle(DS.secondary)
                }
                ForEach(Array(saved.watches.reversed().prefix(8).enumerated()), id: \.offset) { _, w in
                    VStack(alignment: .leading, spacing: DS.s4) {
                        Text(PowerReport.watchRow(w)).font(DS.footnote).foregroundStyle(DS.text).monospacedDigit()
                        Text("\(Fmt.hhmm(w.start)) · " + PowerReport.watchDetail(w)).font(DS.footnote).foregroundStyle(DS.secondary).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: { Text("Watching") } footer: {
                Text("What a watch cost: before a trip (Fastest trip or a trip in the dock), a line watch, and the look after leaving a place. Full GPS: the GPS chip (best and 10 m). Cheap: Wi‑Fi and masts (100 m).")
            }
            Section {
                let wakes = PowerReport.wakeList(today.wakes)
                if wakes.isEmpty {
                    Text("None yet today.").font(DS.sub).foregroundStyle(DS.secondary)
                }
                ForEach(Array(wakes.enumerated()), id: \.offset) { _, w in
                    row(w.reason.label.prefix(1).uppercased() + w.reason.label.dropFirst(), "\(w.count)×")
                }
            } header: { Text("Background wakes today") } footer: {
                Text("Each time iOS woke the app while it slept: a background refresh, leaving or reaching a place, the ride’s backstop, another start behind the screen. Not while a ride or a watch keeps it running, and not the widgets: they refresh on their own, apart from the app.")
            }
            Section {
                if let r = saved.ride {
                    Text("A ride on now, since \(Fmt.hhmm(r.start))").font(DS.sub).foregroundStyle(DS.secondary)
                }
                if saved.rides.isEmpty {
                    Text("No rides yet.").font(DS.sub).foregroundStyle(DS.secondary)
                }
                ForEach(Array(saved.rides.reversed().prefix(12).enumerated()), id: \.offset) { _, r in
                    VStack(alignment: .leading, spacing: DS.s4) {
                        Text(BatteryReport.rideLine(r)).font(DS.footnote).foregroundStyle(DS.text).monospacedDigit()
                        // (0.42.12) the best GPS against the rough tiers of long rides and waits at a change
                        if let split = BatteryReport.gpsSplit(r) {
                            Text(split).font(DS.footnote).foregroundStyle(DS.secondary).monospacedDigit()
                        }
                        // (0.56.0) its lock-screen updates by cause, and the version it ran on
                        Text(PowerReport.updatesPage(r) + " · version \(r.app ?? "?")")
                            .font(DS.footnote).foregroundStyle(DS.secondary).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: { Text("Last rides") } footer: {
                Text("Reduced: the rough GPS of a long ride far from the stop with the vehicle confirmed, and of a wait at a change. The best comes back near the stop, on any doubt, and before the alarm.")
            }
            Section {
                if let d = phoneDay {
                    ForEach(Array(PowerReport.osRows(d.os).enumerated()), id: \.offset) { _, r in
                        row(r.label.prefix(1).uppercased() + r.label.dropFirst(), r.value)
                    }
                } else {
                    Text("Not in yet: iOS sends them about once a day.").font(DS.sub).foregroundStyle(DS.secondary)
                }
            } header: { Text("The phone’s own count") } footer: {
                Text(phoneDay.map { "What iOS itself measured for this app: about a day’s worth, counted to \(PowerReport.agoWords(PowerReport.ago($0.day, today: todayKey)))." }
                     ?? "What iOS itself measures for this app: GPS, CPU, time behind the screen, audio and mobile data.")
            }
            Section {
                Button(copied ? "Copied: paste it in the chat" : "Copy as text") {
                    BatteryLog.shared.flush()
                    UIPasteboard.general.string = BatteryReport.text(BatteryLog.shared.snapshot(), today: Date(), calendar: .current,
                                                                     key: { BatteryLog.shared.dayKey($0) }, longRides: RideGPS.enabled())
                    copied = true
                }
                Button("Clear", role: .destructive) { confirmClear = true }
            } footer: {
                Text("Counted by the app itself, kept on this phone for 14 days, the last 30 rides and the last 30 watches: kinds, counts, sizes and times only, no places or coordinates.")
            }
        }
        .navigationTitle("Battery & data")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .refreshable { reload() }
        .confirmationDialog("Clear the battery and data log?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) {
                BatteryLog.shared.clear(); BatteryLog.shared.flush(); reload()
            }
        }
    }

    /// (0.56.0) Today's kinds with their size each and rate (`PowerReport.asked`), against the days kept of this week.
    private var askedRows: [PowerReport.Asked] {
        let week = saved.days.map { (ago: PowerReport.ago($0.day, today: todayKey), net: $0.net) }
        let hours = now.timeIntervalSince(Calendar.current.startOfDay(for: now)) / 3600
        return PowerReport.asked(today: today.net, week: week, hoursToday: hours)
    }

    /// (0.56.0, power P1 M5) The battery outside rides, and the charges left out (it went up with nobody seeing it), as
    /// Android says it; nil before 10 minutes outside rides were seen.
    private var outsideLine: String? {
        guard let off = PowerReport.offPerHour(today) else { return nil }
        let n = today.skipped
        let skipped: String = n == 0 ? "" : (n == 1 ? " · a charge the app didn’t see is left out" : " · \(n) charges the app didn’t see are left out")
        return "Outside rides " + off + skipped
    }

    /// (0.56.0) The latest of the last 7 days the phone's own figures came on.
    private var phoneDay: BatteryDay? {
        saved.days.last { !$0.os.isEmpty && (0...6).contains(PowerReport.ago($0.day, today: todayKey)) }
    }

    private var batteryLine: String {
        let d = today
        guard d.unplugged >= 60 else { return "Battery: not enough time unplugged yet today" }
        let drop = Int(d.drop.rounded())
        return "Battery −\(drop)% while unplugged" + (BatteryReport.perHour(d).map { " · \($0)" } ?? "")
    }

    private func reload() {
        BatteryMeter.sampleBattery()
        now = Date()
        saved = BatteryLog.shared.snapshot(at: now)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(DS.body).foregroundStyle(DS.text)
            Spacer()
            Text(value).font(DS.bodyStrong).foregroundStyle(DS.text).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

/// One of today's bars: what, how much, a bar against the day's biggest, and the detail under it.
private struct BarRow: View {
    let bar: BatteryReport.Bar

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(bar.title).font(DS.bodyStrong).foregroundStyle(DS.text)
                Spacer()
                Text(bar.value).font(DS.bodyStrong).foregroundStyle(DS.text).monospacedDigit()
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(DS.surface3)
                    Capsule().fill(DS.accent).frame(width: max(bar.fraction > 0 ? 6 : 0, g.size.width * bar.fraction))
                }
            }
            .frame(height: 8)
            .accessibilityHidden(true)
            Text(bar.detail).font(DS.footnote).foregroundStyle(DS.secondary)
        }
        .padding(.vertical, DS.s4)
        .accessibilityElement(children: .combine)
    }
}
