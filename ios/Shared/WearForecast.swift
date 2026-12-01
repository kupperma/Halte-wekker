import Foundation

/// (0.43.3) The widgets' own forecast for What to wear (they have no App Group, so like Next leave they ask for
/// themselves): Open-Meteo's hours at a stop, about a kilometre (two decimals), one small request, kept half an hour in
/// the widget's own defaults and kept longer for when there's no internet. And the outfit line the widgets draw.
enum WearForecast {
    struct Hour: Codable, Equatable, Sendable {
        let time: Double
        let temp: Double
        let feels: Double
        let chance: Int
        let rain: Double
        let code: Int
        let wind: Double
        let uv: Double
    }

    /// What a widget shows of the outfit: the items (the sentence is built from them), the temperature when you leave.
    struct Line: Codable, Equatable, Sendable {
        let items: [WearTrip.Item]
        let temp: Double
        let feels: Double
        let code: Int
        let wet: Bool
        let wetLater: Bool
        let day: Bool
        let uv: Double
        var wx: WearTrip.Wx {
            var w = WearTrip.Wx(temp: temp, feels: feels)
            w.wet = wet; w.code = code; w.day = day; w.uv = uv
            return w
        }
        var sentence: String { WearTrip.sentence(items) }
        var tone: WearTrip.Tone { WearTrip.tone(wx) == .rain ? .mild : WearTrip.tone(wx) }
        /// "1°, feels −3° · cloudy, dry"
        var words: String { WearTrip.entryLine(wx, wetLater: wetLater) }
    }

    /// Opens What to wear in the app.
    static let link = URL(string: "haltewekker://wear")!
    static func isLink(_ u: URL) -> Bool { u.scheme == "haltewekker" && u.host == "wear" }

    static func url(lat: Double, lon: Double) -> URL? {
        var u = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        u?.queryItems = [.init(name: "latitude", value: String(format: "%.2f", lat)), .init(name: "longitude", value: String(format: "%.2f", lon)),
                         .init(name: "hourly", value: "temperature_2m,apparent_temperature,precipitation_probability,precipitation,weather_code,wind_speed_10m,uv_index"),
                         .init(name: "forecast_days", value: "2"), .init(name: "timeformat", value: "unixtime"), .init(name: "timezone", value: "auto")]
        return u?.url
    }

    static func parse(_ data: Data) -> [Hour] {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let h = json["hourly"] as? [String: Any], let times = h["time"] as? [Double] else { return [] }
        func nums(_ k: String) -> [Double] { ((h[k] as? [Any]) ?? []).map { ($0 as? NSNumber)?.doubleValue ?? 0 } }
        let t = nums("temperature_2m"), f = nums("apparent_temperature"), p = nums("precipitation_probability")
        let r = nums("precipitation"), w = nums("weather_code"), v = nums("wind_speed_10m"), uv = nums("uv_index")
        let n: Int = [times.count, t.count, f.count, p.count, r.count, w.count, v.count].min() ?? 0
        return (0..<n).map { i in
            Hour(time: times[i], temp: t[i], feels: f[i], chance: Int(p[i]), rain: r[i], code: Int(w[i]), wind: v[i], uv: i < uv.count ? uv[i] : 0)
        }
    }

    /// The hour `d` falls in.
    static func at(_ hours: [Hour], _ d: Date) -> Hour? {
        let s: Double = d.timeIntervalSince1970
        return hours.last { $0.time <= s } ?? hours.first
    }

    /// As the app's `WeatherHour.wet`: rain likely or some expected.
    static func wet(_ h: Hour) -> Bool {
        if h.rain >= 0.2 || h.chance >= 45 { return true }
        let rainy: Bool = (51...67).contains(h.code) || (71...86).contains(h.code) || h.code >= 95
        return rainy && h.chance >= 20
    }

    static func wx(_ h: Hour) -> WearTrip.Wx {
        let hr: Int = Calendar.current.component(.hour, from: Date(timeIntervalSince1970: h.time))
        var w = WearTrip.Wx(temp: h.temp, feels: h.feels)
        w.wet = wet(h); w.rain = h.rain; w.wind = h.wind; w.code = h.code; w.uv = h.uv; w.day = hr >= 7 && hr < 19
        return w
    }

    /// The outfit for a ride: where you set off when you leave, where you're going when you get there.
    static func line(from: [Hour], to: [Hour], leave: Date, arrive: Date) -> Line? {
        guard let a = at(from, leave) else { return nil }
        let start: WearTrip.Wx = wx(a)
        var outdoor: [WearTrip.Wx] = [start]
        if let b = at(to.isEmpty ? from : to, arrive) { outdoor.append(wx(b)) }
        let o = WearTrip.outfit(outdoor: outdoor, start: start, hours: [], backWet: false)
        let later: Bool = !start.wet && outdoor.contains { $0.wet }
        return Line(items: o.items, temp: start.temp, feels: start.feels, code: start.code, wet: start.wet, wetLater: later,
                    day: start.day, uv: start.uv)
    }

    /// The hours at a place: kept half an hour, else asked (with `userAgent`), else the last answer up to 12 hours old.
    static func hours(lat: Double, lon: Double, userAgent: String, defaults: UserDefaults = .standard) async -> [Hour] {
        let key: String = "wear.fc." + String(format: "%.2f,%.2f", lat, lon)
        let now: Double = Date().timeIntervalSince1970
        let kept: [Hour]? = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([Hour].self, from: $0) }
        let at: Double = defaults.double(forKey: key + ".at")
        if let k = kept, now - at < 1800 { return k }
        if let u = url(lat: lat, lon: lon) {
            var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
            r.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            if let (data, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 {
                let h = parse(data)
                if !h.isEmpty {
                    if let d = try? JSONEncoder().encode(h) { defaults.set(d, forKey: key); defaults.set(now, forKey: key + ".at") }
                    return h
                }
            }
        }
        if let k = kept, now - at < 12 * 3600 { return k }
        return []
    }
}
