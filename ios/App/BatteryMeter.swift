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
    /// (0.56.0) The app came to the front in this run: it wasn't a start behind the screen.
    private static var cameToFront = false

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
        // (power P2, 1.7) not urgent: the battery log is written when its own `LogWrite` rule says so
        FieldLog.shared.alsoFlush = { BatteryMeter.writeDayLinesSoon(); BatteryLog.shared.flush(urgent: false) }
        UIDevice.current.isBatteryMonitoringEnabled = true
        let behind = UIApplication.shared.applicationState == .background
        log.scene(foreground: !behind)
        FieldLog.shared.scene(front: !behind)
        // (0.56.0) iOS started the app behind the screen? Asked again a moment later (`launchLook`): as an app with scenes
        // starts, iOS says "behind" also when you opened it, until its window is up
        if behind { Task { @MainActor in try? await Task.sleep(nanoseconds: 3_000_000_000); BatteryMeter.launchLook() } }
        sampleBattery()
        PhoneMeters.shared.start()
        writeDayLinesSoon()
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                BatteryMeter.cameToFront = true
                FieldLog.shared.scene(front: true)        // (power P2, `LogWrite`)
                BatteryLog.shared.scene(foreground: true); BatteryMeter.sampleBattery(); BatteryMeter.writeDayLinesSoon()
            }
        }
        nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                FieldLog.shared.scene(front: false)       // (power P2, `LogWrite`)
                BatteryLog.shared.scene(foreground: false); BatteryMeter.sampleBattery(); BatteryLog.shared.flush()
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
            if let ended {
                FieldLog.shared.add(.ride, PowerReport.watchLine(ended))
                // (power P2 review, `LogWrite`: a watch's end is urgent) written now, the battery log with it (its
                // `alsoFlush`): GPS off, iOS may suspend the app in seconds, before a later flush could run
                FieldLog.shared.flush()
            }
        }
        BatteryLog.shared.gps("trip", mode: plan.on ? mode(plan.accuracy) : nil, reason: plan.on ? reason : nil)
    }

    /// (0.56.0, power P1 M4) A wake for `reason`: counted only while the app is behind the screen.
    static func wake(_ reason: WakeReason) {
        BatteryLog.shared.wake(reason, front: UIApplication.shared.applicationState != .background)
    }

    /// (0.56.0, power P1 M4) A start behind the screen, counted once it's sure: still behind a moment after the start, and
    /// never in front meanwhile. (`BatteryLog.wake` leaves it out when another reason came in this run: it was its start.)
    static func launchLook() {
        guard !cameToFront, UIApplication.shared.applicationState == .background else { return }
        BatteryLog.shared.wake(.launch, front: false)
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

    /// (0.56.0) `writeDayLines` off the main thread (it writes the field log, and the battery log with it): never in the
    /// way of the trip engine's start, a region event or a ride. Nearly always there's none due, and it's done at once.
    nonisolated static func writeDayLinesSoon() {
        DispatchQueue.global(qos: .utility).async { BatteryMeter.writeDayLines() }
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
/// a payload about once a day, each already what's new in its stretch: its figures are added to the day it covers while
/// that day's line hasn't gone, else to the day it came, with the app version it was for (`BatteryLog.os`); never to a
/// ride (a day's figures can't be split by ride). Which figures: `PowerReport.phoneFigures`.
final class PhoneMeters: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = PhoneMeters()
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        MXMetricManager.shared.add(self)
    }

    func didReceive(_ payloads: [MXMetricPayload]) {
        for p in payloads {
            BatteryLog.shared.os(added: Self.figures(p), from: p.timeStampBegin, to: p.timeStampEnd, version: Self.version(p))
        }
    }

    static func figures(_ p: MXMetricPayload) -> [String: Double] {
        func s(_ m: Measurement<UnitDuration>) -> Double { m.converted(to: .seconds).value }
        func b(_ m: Measurement<UnitInformationStorage>) -> Double { m.converted(to: .bytes).value }
        let l = p.locationActivityMetrics
        let gps: Double? = l.map {
            PowerReport.phoneGPS(navigation: s($0.cumulativeBestAccuracyForNavigationTime), best: s($0.cumulativeBestAccuracyTime),
                                 tenMetres: s($0.cumulativeNearestTenMetersAccuracyTime), hundredMetres: s($0.cumulativeHundredMetersAccuracyTime),
                                 kilometre: s($0.cumulativeKilometerAccuracyTime), threeKilometres: s($0.cumulativeThreeKilometersAccuracyTime))
        }
        let t = p.applicationTimeMetrics
        let n = p.networkTransferMetrics
        return PowerReport.phoneFigures(gps: gps, cpu: p.cpuMetrics.map { s($0.cumulativeCPUTime) },
                                        background: t.map { s($0.cumulativeBackgroundTime) }, audio: t.map { s($0.cumulativeBackgroundAudioTime) },
                                        cellular: n.map { b($0.cumulativeCellularUpload) + b($0.cumulativeCellularDownload) })
    }

    /// The app version the payload is for, as the log names versions ("0.56.0 (238)"): the latest it covers (nil: none).
    static func version(_ p: MXMetricPayload) -> String? {
        let v: String = p.latestApplicationVersion
        guard !v.isEmpty else { return nil }
        guard let b = p.metaData?.applicationBuildVersion, !b.isEmpty else { return v }
        return "\(v) (\(b))"
    }
}
