import AppIntents
import CoreLocation
import Foundation

/// 0.37: a stop or station, for the widget's settings and for Siri and Shortcuts ("Wake me at a stop"). Its id holds
/// everything about it (`StopBoardCore.encode`), so the widget can read it back without the app's data (no App Group).
/// Found by Transitous's stop search as you type.
struct StopEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Stop"
    static var defaultQuery = StopEntityQuery()

    let id: String
    let stop: StopBoardCore.Stop

    init(_ s: StopBoardCore.Stop) {
        stop = s
        id = StopBoardCore.encode(s)
    }

    var displayRepresentation: DisplayRepresentation {
        // (0.42.19) an address or a place: the widget plans from it, or shows the stops around it
        if WidgetSourceCore.isPlace(stop.id) {
            let kind: String = WidgetSourceCore.isAddress(stop.id) ? "Address" : "Place"
            let sub: String = stop.town.isEmpty ? kind : "\(kind), \(stop.town)"
            return DisplayRepresentation(title: "\(stop.name)", subtitle: "\(sub)")
        }
        if stop.town.isEmpty || stop.name.localizedCaseInsensitiveContains(stop.town) {
            let kind: LocalizedStringResource = stop.rail ? "Station" : "Stop"
            return DisplayRepresentation(title: "\(stop.name)", subtitle: kind)
        }
        return DisplayRepresentation(title: "\(stop.name)", subtitle: "\(stop.town)")
    }
}

struct StopEntityQuery: EntityStringQuery {
    init() {}

    func entities(for identifiers: [String]) async throws -> [StopEntity] {
        identifiers.compactMap { StopBoardCore.decode($0).map(StopEntity.init) }
    }

    func entities(matching string: String) async throws -> [StopEntity] {
        let q = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2 else { return [] }
        // (0.42.19) stops, and places and addresses too
        return await StopBoardFetch.findWithPlaces(q).map(StopEntity.init)
    }

    func suggestedEntities() async throws -> [StopEntity] { [] }
}

/// Asking Transitous (the widget and Siri, each on its own: light, with a short time limit).
enum StopBoardFetch {
    /// (0.56.0, power P1) Each ask that was answered, by its address, with the bytes that came back: the app's battery
    /// and data log counts it (set by the app, for Siri's stop search; nil in the widget, which keeps no such log).
    static var onAsk: (@Sendable (URL, Int) -> Void)?

    private static func get(_ url: URL?) async -> Data? {
        guard let url else { return nil }
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        r.setValue(StopBoardCore.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: r) else { return nil }
        onAsk?(url, data.count)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// Stops matching what's typed (in the Netherlands first: Transitous ranks by the text).
    static func find(_ text: String, near: (lat: Double, lon: Double)? = nil) async -> [StopBoardCore.Stop] {
        guard let d = await get(StopBoardCore.geocodeURL(text, near: near)) else { return [] }
        return StopBoardCore.parseGeocode(d)
    }

    /// (0.42.19) Stops, then places and addresses (Transitous's search of any type, and Apple Maps' for named places),
    /// each once. A place or an address is kept as a stop with a "geo:" id (`WidgetSourceCore.geoId`).
    static func findWithPlaces(_ text: String) async -> [StopBoardCore.Stop] {
        let spot: CLLocationCoordinate2D? = await MainActor.run { () -> CLLocationCoordinate2D? in
            let m = CLLocationManager()
            guard m.authorizationStatus == .authorizedWhenInUse || m.authorizationStatus == .authorizedAlways else { return nil }
            return m.location?.coordinate
        }
        let near: (lat: Double, lon: Double)? = spot.map { (lat: $0.latitude, lon: $0.longitude) }
        async let stopsAsk: [StopBoardCore.Stop] = find(text, near: near)
        async let anyAsk: Data? = get(WidgetSourceCore.geocodeAnyURL(text, near: near))
        async let appleAsk: [WidgetSourceCore.Hit] = PlaceLookup.places(text, near: spot)
        let stops: [StopBoardCore.Stop] = await stopsAsk
        let any: [WidgetSourceCore.Hit] = (await anyAsk).map(WidgetSourceCore.parseGeocodeAny) ?? []
        let apple: [WidgetSourceCore.Hit] = await appleAsk
        var byId: [String: StopBoardCore.Stop] = [:]
        for s in stops { byId[s.id] = s }
        let stopHits: [WidgetSourceCore.Hit] = stops.map { s in
            WidgetSourceCore.Hit(id: s.id, name: s.name, town: s.town, lat: s.lat, lon: s.lon, kind: .stop)
        }
        let places: [WidgetSourceCore.Hit] = any.filter { $0.kind != .stop } + apple
        let merged: [WidgetSourceCore.Hit] = WidgetSourceCore.mergeHits(stops: stopHits, places: places)
        return merged.map { (h: WidgetSourceCore.Hit) -> StopBoardCore.Stop in
            if let s = byId[h.id] { return s }
            return StopBoardCore.Stop(id: h.id, name: h.name, town: h.town, lat: h.lat, lon: h.lon)
        }
    }

    /// The stops nearest a spot, one per stop area or name (nil: no answer).
    static func nearby(lat: Double, lon: Double) async -> [WidgetSourceCore.Near]? {
        guard let d = await get(WidgetSourceCore.mapStopsURL(lat: lat, lon: lon)) else { return nil }
        return WidgetSourceCore.nearest(d, lat: lat, lon: lon)
    }

    /// The next departures from a stop (nil: no answer).
    static func departures(_ stopId: String, from: Date, n: Int = 12) async -> [StopBoardCore.Departure]? {
        guard let d = await get(StopBoardCore.stoptimesURL(stopId: stopId, from: from, n: n)) else { return nil }
        return StopBoardCore.parseStoptimes(d)
    }
}
