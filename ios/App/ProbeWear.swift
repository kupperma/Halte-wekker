import CoreLocation
import SwiftUI

/// PROBE ONLY (never merged): What to wear with a made-up Veghel → BUas morning (no network), for simulator shots.
enum ProbeWear {
    static let veghel = (51.6200, 5.5380), eindhoven = (51.4433, 5.4814), breda = (51.5955, 4.7797)
    static var arg: String {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-probeWear"), i + 1 < a.count else { return "S1" }
        return a[i + 1]
    }
    static func has(_ s: String) -> Bool { ProcessInfo.processInfo.arguments.contains(s) }

    static func ride(_ id: String, _ line: String, train: Bool, dep: Date, arr: Date, from: String, to: String, walk: Int,
                     at: (Double, Double), toAt: (Double, Double)) -> Ride {
        Ride(tripId: id, line: line, name: train ? "Intercity" : line, isTrain: train, departure: dep, scheduledDeparture: dep,
             arrival: arr, scheduledArrival: arr, fromStop: from, fromId: "probe:" + id, toStop: to, platform: train ? "3" : nil,
             live: true, cancelled: false, walkBefore: walk, fromLat: at.0, fromLon: at.1, toLat: toAt.0, toLon: toAt.1)
    }

    @MainActor static func shown() -> [WearShown] {
        let cal = Calendar.current
        let m0 = cal.startOfDay(for: Date())
        func t(_ h: Int, _ m: Int) -> Date { m0.addingTimeInterval(Double(h * 3600 + m * 60)) }
        let a = ride("305a", "305", train: false, dep: t(7, 18), arr: t(7, 56), from: "Veghel, Busstation", to: "Eindhoven", walk: 6, at: veghel, toAt: eindhoven)
        let b = ride("ica", "IC", train: true, dep: t(8, 5), arr: t(8, 40), from: "Eindhoven", to: "Breda", walk: 0, at: eindhoven, toAt: breda)
        let out = DoorTrip(rides: [a, b], start: t(7, 12), end: t(8, 52))
        let c = ride("icb", "IC", train: true, dep: t(17, 55), arr: t(18, 30), from: "Breda", to: "Eindhoven", walk: 12, at: breda, toAt: eindhoven)
        let d = ride("305b", "305", train: false, dep: t(18, 36), arr: t(19, 14), from: "Eindhoven", to: "Veghel, Busstation", walk: 0, at: eindhoven, toAt: veghel)
        let back = DoorTrip(rides: [c, d], start: t(17, 40), end: t(19, 25))
        let cold: [Int: Double] = [7: -3, 8: -3, 9: -1, 10: 1, 11: 2, 12: 3, 13: 4, 14: 5, 15: 5, 16: 4, 17: 3, 18: 2, 19: 1, 20: 1]
        let swing: [Int: Double] = [7: -2, 8: -1, 9: 2, 10: 5, 11: 8, 12: 10, 13: 11, 14: 12, 15: 12, 16: 11, 17: 11, 18: 10, 19: 10, 20: 10]
        let rain: [Int: Double] = [7: 6, 8: 6, 9: 5, 10: 6, 11: 8, 12: 9, 13: 10, 14: 10, 15: 10, 16: 10, 17: 9, 18: 9, 19: 8, 20: 8]
        let curve: [Int: Double] = arg == "S3" ? swing : (arg == "S2" ? rain : cold)
        let now = t(6, 52)
        var all = WearStore.shared.madeUp(out: out, back: back, dest: "BUas", now: now) { co in
            let isE = abs(co.latitude - eindhoven.0) < 0.01, isB = abs(co.latitude - breda.0) < 0.01
            return (0..<24).map { h -> WeatherHour in
                let f0: Double = curve[h] ?? (h < 7 ? curve[7]! : curve[20]!)
                let f: Double = f0 + (isE ? -1 : 0) + (isB && arg != "S2" ? 1 : 0) + (isB && arg == "S2" && h == 8 ? -1 : 0)
                let wet: Bool = arg == "S2" && isB && (h == 8 || h == 9)
                return WeatherHour(time: t(h, 0), temp: f + (arg == "S2" ? 2 : 4), feels: f, rainChance: wet ? 80 : 5, rain: wet ? 1.4 : 0,
                                   code: wet ? 61 : 3, wind: isE && arg != "S3" ? 24 : 10, uv: 0)
            }
        }
        if has("-probeOffline") {
            for i in all.indices { all[i].banner = .offline(sub: "Forecast from 05:40, 1 h 12 min old"); all[i].asOf = "as of 05:40" }
        }
        if has("-probeLoading") {
            for i in all.indices {
                all[i].waiting = true; all[i].banner = .loading
                all[i].rows = all[i].rows.map { r in WearShown.Row(time: r.time, kind: r.kind, title: r.title, detail: r.detail, line: r.line, train: r.train) }
            }
        }
        return all
    }
}

struct ProbeWearRoot: View {
    @State private var shown: [WearShown] = []
    var body: some View {
        Group {
            if shown.isEmpty { Color.black } else {
                WearScreen(fixed: shown, startAt: ProbeWear.has("-probeBack") ? 1 : 0)
            }
        }
        .preferredColorScheme(ProbeWear.has("-probeLight") ? .light : .dark)
        .dynamicTypeSize(ProbeWear.has("-probeXL") ? .accessibility1 : .large)
        .onAppear { shown = ProbeWear.shown() }
    }
}
