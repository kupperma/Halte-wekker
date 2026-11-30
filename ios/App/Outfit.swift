import CoreLocation
import SwiftUI

/// One hour of the forecast.
struct WeatherHour: Codable, Hashable {
    let time: Date
    let temp: Double           // °C
    let feels: Double          // °C, with the wind
    let rainChance: Int        // %
    let rain: Double           // mm in the hour
    let code: Int              // WMO weather code
    let wind: Double           // km/h
    /// (0.43.2) The UV index, when the forecast said (older kept answers have none).
    var uv: Double? = nil

    /// Wet enough to want a raincoat: rain or snow likely, or some expected (drizzle can come with a low chance).
    var wet: Bool {
        if rain >= 0.2 || rainChance >= 45 { return true }
        let rainy = (51...67).contains(code) || (71...86).contains(code) || code >= 95
        return rainy && rainChance >= 20
    }

    var symbol: String {
        let night = { let h = Calendar.current.component(.hour, from: time); return h < 7 || h >= 19 }()
        switch code {
        case 0: return night ? "moon.stars.fill" : "sun.max.fill"
        case 1, 2: return night ? "cloud.moon.fill" : "cloud.sun.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...57: return "cloud.drizzle.fill"
        case 65, 67, 82: return "cloud.heavyrain.fill"
        case 61...67, 80...82: return "cloud.rain.fill"
        case 71...77, 85, 86: return "cloud.snow.fill"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }
}

/// The forecast, from Open-Meteo (free, no account). Your position goes to it rounded to about a kilometre.
enum Weather {
    static func hourly(_ c: CLLocationCoordinate2D) async -> [WeatherHour] {
        let la = (c.latitude * 100).rounded() / 100, lo = (c.longitude * 100).rounded() / 100
        let key = "\(la),\(lo)"
        if let hit = WeatherMemo.shared.get(key) { return hit }
        var u = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        u.queryItems = [.init(name: "latitude", value: "\(la)"), .init(name: "longitude", value: "\(lo)"),
                        .init(name: "hourly", value: "temperature_2m,apparent_temperature,precipitation_probability,precipitation,weather_code,wind_speed_10m,uv_index"),
                        .init(name: "forecast_days", value: "2"), .init(name: "timeformat", value: "unixtime"), .init(name: "timezone", value: "auto")]
        var req = URLRequest(url: u.url!, timeoutInterval: 12)
        req.setValue("Haltewekker-iOS", forHTTPHeaderField: "User-Agent")
        for attempt in 0..<2 {
            if attempt > 0 { try? await Task.sleep(nanoseconds: 1_000_000_000) }
            let got = try? await URLSession.shared.data(for: req, delegate: Net.meter)
            BatteryLog.shared.request(.weather, body: got?.0.count ?? 0)
            guard let (data, _) = got,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let h = json["hourly"] as? [String: Any], let times = h["time"] as? [Double] else { continue }
            func nums(_ k: String) -> [Double] { ((h[k] as? [Any]) ?? []).map { ($0 as? Double) ?? Double(($0 as? Int) ?? 0) } }
            let t = nums("temperature_2m"), f = nums("apparent_temperature"), p = nums("precipitation_probability"),
                r = nums("precipitation"), w = nums("weather_code"), v = nums("wind_speed_10m")
            let uv: [Double] = nums("uv_index")
            let n = [times.count, t.count, f.count, p.count, r.count, w.count, v.count].min() ?? 0
            let out = (0..<n).map { i in
                WeatherHour(time: Date(timeIntervalSince1970: times[i]), temp: t[i], feels: f[i], rainChance: Int(p[i]), rain: r[i], code: Int(w[i]), wind: v[i],
                            uv: i < uv.count ? uv[i] : nil)
            }
            if !out.isEmpty { WeatherMemo.shared.set(key, out) }
            return out
        }
        return []
    }
}

/// Forecasts, remembered for half an hour per spot.
final class WeatherMemo: @unchecked Sendable {
    static let shared = WeatherMemo()
    private let lock = NSLock()
    private var items: [String: (hours: [WeatherHour], at: Date)] = [:]
    func get(_ k: String) -> [WeatherHour]? {
        lock.lock(); defer { lock.unlock() }
        guard let v = items[k], Date().timeIntervalSince(v.at) < 1800 else { return nil }
        return v.hours
    }
    func set(_ k: String, _ h: [WeatherHour]) { lock.lock(); items[k] = (h, Date()); lock.unlock() }
}

/// What to wear, in five grades by how cold it feels (with the wind).
enum Layer: Int, CaseIterable, Comparable {
    case winter = 1, cold, mild, warm, summer
    static func < (a: Layer, b: Layer) -> Bool { a.rawValue < b.rawValue }

    static func of(feels: Double) -> Layer { Layer(rawValue: WearDay.grade(feels: feels)) ?? .winter }

    var name: String {
        switch self {
        case .winter: return "Very cold winter"
        case .cold: return "Cold"
        case .mild: return "Mild"
        case .warm: return "Warm"
        case .summer: return "Peak summer"
        }
    }
    var layers: Int {
        switch self { case .winter: return 4; case .cold: return 3; case .mild: return 2; case .warm, .summer: return 1 }
    }
    /// The clothes in a sentence, the same things as `pieces` (0.42.26).
    var wear: String { OutfitWords.wear(grade: rawValue) }
    /// The layers themselves, bottom to top.
    var pieces: [String] { OutfitWords.pieces(grade: rawValue) }
    var range: String {
        switch self {
        case .winter: return "feels under 2°"
        case .cold: return "feels 2° to 10°"
        case .mild: return "feels 10° to 17°"
        case .warm: return "feels 17° to 24°"
        case .summer: return "feels 24° and up"
        }
    }
    var icon: String {
        switch self {
        case .winter: return "snowflake"
        case .cold: return "thermometer.low"
        case .mild: return "thermometer.medium"
        case .warm: return "sun.min.fill"
        case .summer: return "sun.max.fill"
        }
    }
    var color: Color {
        switch self {
        case .winter: return Color(hex: 0x224F86)
        case .cold: return Color(hex: 0x528DBA)
        case .mild: return Color(hex: 0x4C9F70)
        case .warm: return Color(hex: 0xE0B020)
        case .summer: return Color(hex: 0xE0662A)
        }
    }
}

/// One ride's outfit (0.42.26: a ride on one day, its words and hours together, `WearDay`): where you are until you
/// get there, then where you're going.
struct OutfitPlan {
    struct Hour: Hashable {
        let w: WeatherHour
        let there: Bool        // at the place you're going (else where you set off)
        let layer: Layer
    }
    struct Change: Hashable {
        let at: Date
        let place: String
        let from: Layer
        let to: Layer
        let feels: Double
        let was: Double
        let wasAt: Date
    }
    let here: String
    let there: String
    let leave: Date
    let arrive: Date
    let tomorrow: Bool
    let tab: String            // "Tonight", "Tomorrow"
    let title: String          // "Tonight", "Tomorrow morning"
    let lead: String           // "Leaving Veghel at 07:12"
    let hours: [Hour]

    /// What to put on when you set off.
    var start: Hour? { hours.first { $0.w.time.addingTimeInterval(3600) > leave } ?? hours.first }
    /// Rain: the wet stretches, with where.
    var rain: [(from: Date, to: Date, place: String, chance: Int)] {
        var out: [(Date, Date, String, Int)] = []
        for h in hours where h.w.wet {
            let p = h.there ? there : here
            if let last = out.last, last.1 == h.w.time, last.2 == p {
                out[out.count - 1] = (last.0, h.w.time.addingTimeInterval(3600), p, max(last.3, h.w.rainChance))
            } else {
                out.append((h.w.time, h.w.time.addingTimeInterval(3600), p, h.w.rainChance))
            }
        }
        return out.map { (from: $0.0, to: $0.1, place: $0.2, chance: $0.3) }
    }
    var raincoat: Bool { !rain.isEmpty }

    /// When to drop or add a layer: the grade changes and the feels moves 3° or more, for two hours or more (or for
    /// the rest of the ride's hours): `WearDay.changes`.
    var changes: [Change] {
        guard let s = start, let from = hours.firstIndex(of: s) else { return [] }
        let feels: [Double] = hours.map { $0.w.feels }
        return WearDay.changes(feels: feels, start: from).map { c in
            let h: Hour = hours[c.index]
            return Change(at: h.w.time, place: h.there ? there : here, from: Layer(rawValue: c.from) ?? .winter,
                          to: Layer(rawValue: c.to) ?? .winter, feels: c.feels, was: c.was, wasAt: hours[c.wasIndex].w.time)
        }
    }

    var coldest: Hour? { hours.min { $0.w.feels < $1.w.feels } }
    var warmest: Hour? { hours.max { $0.w.feels < $1.w.feels } }
}

/// Looks up the outfit now and then (every 20 minutes, or when where you are, where you're going or the rides
/// change): one plan per ride the sheet offers (`WearDay.choices`), the next ride first.
@MainActor
final class OutfitStore: ObservableObject {
    static let shared = OutfitStore()
    /// The next ride's (the home screen's weather chip and the sheet's first tab).
    var plan: OutfitPlan? { plans.first }
    /// (0.42.26) Every ride the sheet offers: tonight's and tomorrow's, say.
    @Published private(set) var plans: [OutfitPlan] = []
    @Published private(set) var loading = false
    @Published private(set) var tried = false               // it has asked for a forecast at least once
    private var last: (key: String, at: Date)?
    private var context: (here: CLLocation?, dest: Place, leave: Date?, arrive: Date?)?

    /// Where you are and where you're going, and when (from your trip, if there is one).
    func set(here: CLLocation?, dest: Place, leave: Date?, arrive: Date?) {
        context = (here, dest, leave, arrive)
    }

    /// A ride as `WearDay` counts it: its day (0 today, 1 tomorrow, else nil) and minutes after that day's midnight.
    private static func ride(leave: Date, arrive: Date?, now: Date, cal: Calendar) -> WearDay.Ride? {
        let day: Int
        if cal.isDate(leave, inSameDayAs: now) { day = 0 }
        else if cal.isDateInTomorrow(leave) || cal.isDate(leave, inSameDayAs: now.addingTimeInterval(86400)) { day = 1 }
        else { return nil }
        let l: Int = cal.component(.hour, from: leave) * 60 + cal.component(.minute, from: leave)
        let span: Int = max(0, Int((arrive ?? leave.addingTimeInterval(75 * 60)).timeIntervalSince(leave) / 60))
        return WearDay.Ride(day: day, leave: l, arrive: l + span)
    }

    private static func hourly(if on: Bool, _ c: CLLocationCoordinate2D) async -> [WeatherHour] {
        guard on else { return [] }
        return await Weather.hourly(c)
    }

    func refresh(force: Bool = false) async {
        // Opened before the home screen said where you're going: the phone's last position, and home or school
        // (whichever you're not at). The home screen fills in your trip's times as soon as it has them.
        if context == nil {
            let l = CLLocationManager().location.flatMap { Date().timeIntervalSince($0.timestamp) < 3 * 3600 ? $0 : nil }
            let atHome = l.map { $0.distance(from: CLLocation(latitude: Place.home.coordinate.latitude, longitude: Place.home.coordinate.longitude)) < 5000 } ?? true
            context = (l, atHome ? Place.school : Place.home, nil, nil)
        }
        guard let c = context else { return }
        let now = Date()
        let cal = Calendar.current
        let hereC = c.here?.coordinate ?? (c.dest == .home ? Place.school.coordinate : Place.home.coordinate)
        // The rides: the trip the home screen gave (today's or tomorrow's), and tomorrow's school ride if it's planned.
        let given: WearDay.Ride? = c.leave.flatMap { Self.ride(leave: $0, arrive: c.arrive, now: now, cal: cal) }
        let school: SchoolAlarm.Planned? = SchoolAlarm.shared.week
            .filter { p in p.leave.map { cal.isDateInTomorrow($0) } ?? false }
            .min { ($0.leave ?? .distantFuture) < ($1.leave ?? .distantFuture) }
        var tomorrowRide: WearDay.Ride? = given?.day == 1 ? given : nil
        var tomorrowFromSchool = false
        if tomorrowRide == nil, let s = school, let l = s.leave {
            tomorrowRide = Self.ride(leave: l, arrive: s.arrive ?? s.beThere, now: now, cal: cal)
            tomorrowFromSchool = tomorrowRide != nil
        }
        let nowMin: Int = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
        let choices: [WearDay.Choice] = WearDay.choices(now: nowMin, today: given?.day == 0 ? given : nil, tomorrow: tomorrowRide)
        let key = "\(Int(hereC.latitude * 100)),\(Int(hereC.longitude * 100))>\(c.dest.key)|"
            + choices.map { "\($0.day):\($0.known ? $0.leave : -1)" }.joined(separator: ",")
        if !force, let l = last, l.key == key, now.timeIntervalSince(l.at) < 20 * 60 { return }
        guard !loading else { return }
        loading = true
        defer { loading = false }
        async let a = Weather.hourly(hereC)
        async let b = Weather.hourly(c.dest.coordinate)
        async let h = Self.hourly(if: tomorrowFromSchool, Place.home.coordinate)
        async let s2 = Self.hourly(if: tomorrowFromSchool, Place.school.coordinate)
        let (atHere, atThere, atHome, atSchool) = await (a, b, h, s2)
        tried = true
        guard !atHere.isEmpty || !atThere.isEmpty else { return }
        let today0: Date = cal.startOfDay(for: now)
        var out: [OutfitPlan] = []
        for ch in choices {
            let fromWeek: Bool = tomorrowFromSchool && ch.day == 1 && ch.known
            let from: [WeatherHour] = fromWeek && !atHome.isEmpty ? atHome : atHere
            let to: [WeatherHour] = fromWeek && !atSchool.isEmpty ? atSchool : atThere
            let hereName: String = fromWeek ? Place.home.short : Self.name(hereC)
            let thereName: String = fromWeek ? Place.school.short : c.dest.short
            let midnight: Date = cal.date(byAdding: .day, value: ch.day, to: today0) ?? today0
            func at(_ m: Int) -> Date { cal.date(byAdding: .minute, value: m, to: midnight) ?? midnight }
            let leave: Date = ch.day == 0 && !ch.known ? now : at(ch.leave)
            // no ride today: as before, there about 75 minutes from now
            let arrive: Date = ch.day == 0 && !ch.known ? now.addingTimeInterval(75 * 60) : max(at(ch.arrive), leave)
            let first: Date = at(ch.firstHour * 60), lastH: Date = at(ch.lastHour * 60)
            var hours: [OutfitPlan.Hour] = []
            for w in (from.isEmpty ? to : from) where w.time >= first && w.time <= lastH {
                let there = w.time.addingTimeInterval(1800) >= arrive
                let use = there ? (to.first { abs($0.time.timeIntervalSince(w.time)) < 60 } ?? w) : w
                hours.append(.init(w: use, there: there, layer: Layer.of(feels: use.feels)))
            }
            guard !hours.isEmpty else { continue }
            out.append(OutfitPlan(here: hereName, there: thereName, leave: leave, arrive: arrive, tomorrow: ch.day == 1,
                                  tab: ch.tab, title: ch.title,
                                  lead: WearDay.lead(ch, place: hereName == "where you are" ? "" : hereName), hours: hours))
        }
        plans = out
        last = (key, now)
    }

    /// The place's name, if it's one of yours (else "where you are").
    static func name(_ c: CLLocationCoordinate2D) -> String {
        let here = CLLocation(latitude: c.latitude, longitude: c.longitude)
        let near = NearMe.places.values.min { here.distance(from: CLLocation(latitude: $0.0.latitude, longitude: $0.0.longitude)) < here.distance(from: CLLocation(latitude: $1.0.latitude, longitude: $1.0.longitude)) }
        if let n = near, here.distance(from: CLLocation(latitude: n.0.latitude, longitude: n.0.longitude)) < 3000 {
            return n.1.replacingOccurrences(of: " station", with: "")
        }
        return "where you are"
    }
}
