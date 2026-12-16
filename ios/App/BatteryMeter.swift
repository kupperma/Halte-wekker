import Darwin
import Foundation
import MetricKit
import UIKit

/// What feeds the battery and data log (`BatteryLog`, 0.20.7) from the app: the requests (`Net.onRequest`) and their
/// real bytes (`Net.onMetrics`: their `URLSessionTaskMetrics`, and whether they went over a mobile network), the CPU
/// time, the battery level, and the time in front and behind. Started once, as the trip engine starts. (0.56.0, power
/// P1) Also: each watch from the trip's GPS reason (`WatchKind.of`), background wakes by reason, the phone's own meters
/// (MetricKit), each finished day's line. It only counts: it changes nothing about GPS, requests, timers or alarms.
@MainActor
enum BatteryMeter {
    private static var started = false
    /// The watch on now, as the trip's GPS says (nil: none).
    private static var watching: WatchKind?

    static func start() {
        guard !started else { return }
        started = true
        let log = BatteryLog.shared
        log.cpuReader = { BatteryMeter.cpuSeconds() }
        // (0.56.0) by its address (the host and the whole path), and one without a label too
        Net.onRequest = { label, url, bytes in
            let kind = url.map { CostKind.of(path: $0.path, host: $0.host) } ?? CostKind.of(path: label ?? "")
            BatteryLog.shared.request(kind, body: bytes)
        }
        Net.onMetrics = { url, bytes, mobile in
            BatteryLog.shared.wire(CostKind.of(path: url?.path ?? "", host: url?.host), bytes: bytes, mobile: mobile)
        }
        // (0.56.0) Siri's stop search asks Transitous by itself (`StopBoardFetch`, shared with the widget): counted too
        StopBoardFetch.onAsk = { url, bytes in BatteryLog.shared.request(CostKind.of(path: url.path, host: url.host), body: bytes) }
        FieldLog.shared.alsoFlush = { BatteryMeter.writeDayLines(); BatteryLog.shared.flush() }
        UIDevice.current.isBatteryMonitoringEnabled = true
        let behind = UIApplication.shared.applicationState == .background
        log.scene(foreground: !behind)
        if behind { log.wake(.launch, front: false) }                 // (iOS started the app behind the screen)
        sampleBattery()
        PhoneMeters.shared.start()
        writeDayLines()
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in BatteryLog.shared.scene(foreground: true); BatteryMeter.sampleBattery(); BatteryMeter.writeDayLines() }
        }
        nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                BatteryLog.shared.scene(foreground: false); BatteryMeter.sampleBattery(); BatteryMeter.writeDayLines(); BatteryLog.shared.flush()
            }
        }
        nc.addObserver(forName: UIDevice.batteryLevelDidChangeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in BatteryMeter.sampleBattery() }
        }
        nc.addObserver(forName: UIDevice.batteryStateDidChangeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in BatteryMeter.sampleBattery() }
        }
    }

    /// The battery now (0…1, nil: not known) and whether it's unplugged.
    static var battery: (level: Double?, unplugged: Bool) {
        let d = UIDevice.current
        let level = Double(d.batteryLevel)
        return (level >= 0 ? level : nil, d.batteryState == .unplugged)
    }

    static func sampleBattery() {
        let b = battery
        if let l = b.level { BatteryLog.shared.battery(level: l, unplugged: b.unplugged) }
    }

    /// GPS for trips (`TripManager.applyGPS`) is now as `plan` has it, for `reason`. (0.56.0) A watch begins or ends
    /// with it: Fastest trip or a trip in the dock, a line watch, the look after leaving a place (`WatchKind.of`); the
    /// one that ends writes its `watch cost ·` line.
    static func tripGPS(_ plan: GPSPolicy.Plan, reason: GPSReason?) {
        let kind = plan.on ? WatchKind.of(reason) : nil
        if kind != watching {
            let b = battery
            let ended: WatchCost?
            if let kind { ended = BatteryLog.shared.watchStart(kind, battery: b.level, unplugged: b.unplugged) }
            else { ended = BatteryLog.shared.watchEnd(battery: b.level, unplugged: b.unplugged) }
            watching = kind
            if let ended { FieldLog.shared.add(.ride, PowerReport.watchLine(ended)) }
        }
        BatteryLog.shared.gps("trip", mode: plan.on ? mode(plan.accuracy) : nil, reason: plan.on ? reason : nil)
    }

    /// (0.56.0, power P1 M4) A wake for `reason`: counted only while the app is behind the screen.
    static func wake(_ reason: WakeReason) {
        BatteryLog.shared.wake(reason, front: UIApplication.shared.applicationState != .background)
    }

    /// (0.56.0, power P1 M5) Each finished day's `day ·` line, once (the first flush of a new day), into the field log
    /// as a ride line, so the opt-in share carries it: counts, sizes and durations only. The field log is written first;
    /// only then do they count as written (a stop in between: they're due again at the next start).
    nonisolated static func writeDayLines() {
        let due = BatteryLog.shared.dayLinesPending(longRides: RideGPS.enabled())
        guard let through = due.through else { return }
        for line in due.lines { FieldLog.shared.add(.ride, line) }
        FieldLog.shared.flush()                                         // (its flush comes back here: none handed out then)
        BatteryLog.shared.dayLinesKept(through)
    }

    static func mode(_ a: GPSPolicy.Accuracy) -> GPSMode {
        switch a {
        case .best: return .best
        case .tenMetres: return .tenMetres
        case .hundredMetres: return .hundredMetres
        }
    }

    /// A ride started. (0.56.0) The battery read first, so the span before it counts outside rides; the watch on ends
    /// here (its line in the field log).
    static func rideStart() {
        sampleBattery()
        let b = battery
        let ended = BatteryLog.shared.rideStart(battery: b.level, unplugged: b.unplugged)
        watching = nil
        if let ended { FieldLog.shared.add(.ride, PowerReport.watchLine(ended)) }
    }

    /// The ride ended: its line in the field log. (0.56.0) The battery read after it, so the next span starts outside it.
    static func rideEnd(legs: Int) {
        let b = battery
        let r = BatteryLog.shared.rideEnd(battery: b.level, unplugged: b.unplugged, legs: legs)
        sampleBattery()
        guard let r else { return }
        FieldLog.shared.add(.ride, BatteryReport.fieldLine(r))
    }

    /// User and system CPU time of the app so far, in seconds.
    nonisolated static func cpuSeconds() -> Double? {
        var u = rusage()
        guard getrusage(RUSAGE_SELF, &u) == 0 else { return nil }
        func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
        return s(u.ru_utime) + s(u.ru_stime)
    }
}

/// (0.56.0, power P1 M7) The phone's own meters for this app (MetricKit: no entitlement, no permission). iOS hands over
/// a payload about once a day, each already what's new in its stretch: its figures are added to the day it came
/// (`BatteryLog.os`), never to a ride (a day's figures can't be split by ride). GPS is the best and 10 m accuracy;
/// behind the screen and audio are the app's own background time; mobile data both ways.
final class PhoneMeters: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = PhoneMeters()
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        MXMetricManager.shared.add(self)
    }

    func didReceive(_ payloads: [MXMetricPayload]) {
        for p in payloads { BatteryLog.shared.os(added: Self.figures(p)) }
    }

    static func figures(_ p: MXMetricPayload) -> [String: Double] {
        var out: [String: Double] = [:]
        if let l = p.locationActivityMetrics {
            out["gps"] = [l.cumulativeBestAccuracyForNavigationTime, l.cumulativeBestAccuracyTime, l.cumulativeNearestTenMetersAccuracyTime]
                .map { $0.converted(to: .seconds).value }.reduce(0, +)
        }
        if let c = p.cpuMetrics { out["cpu"] = c.cumulativeCPUTime.converted(to: .seconds).value }
        if let t = p.applicationTimeMetrics {
            out["background"] = t.cumulativeBackgroundTime.converted(to: .seconds).value
            out["audio"] = t.cumulativeBackgroundAudioTime.converted(to: .seconds).value
        }
        if let n = p.networkTransferMetrics {
            out["cellular"] = n.cumulativeCellularUpload.converted(to: .bytes).value + n.cumulativeCellularDownload.converted(to: .bytes).value
        }
        return out
    }
}
