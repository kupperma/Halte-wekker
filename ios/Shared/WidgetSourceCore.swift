import Foundation

// 0.42.19: where the "Next departures" widget looks (one stop, two stops, or the stops near you), the nearest stops
// from Transitous's `/v1/map/stops`, which of them to show (the nearest with something leaving), the merge of two boards
// (the lock screen's rows), and the search that finds places and addresses as well as stops (the widgets' settings and
// the app's search fields). Plain values (Foundation only), shared by the app, the widget and the tests
// (`WidgetSourceCoreTests`, docs/widget-source-vectors.json; Android has the same rules: `widget/WidgetSourceCore.kt`).

enum WidgetSourceCore {
    enum Source: String, Codable, Sendable { case one, two, nearMe }

    // MARK: places as stops

    /// A place or an address kept where a stop goes (the widgets' settings): its id is "geo:a:lat,lon" (an address) or
    /// "geo:p:lat,lon" (a named place), so the widget plans from its spot or looks for the stops around it.
    static func geoId(address: Bool, lat: Double, lon: Double) -> String {
        let c: String = String(format: "%.6f,%.6f", lat, lon)
        return (address ? "geo:a:" : "geo:p:") + c
    }

    static func isPlace(_ id: String) -> Bool { id.hasPrefix("geo:") }
    static func isAddress(_ id: String) -> Bool { id.hasPrefix("geo:a:") }

    /// What the planner is asked: a stop's id, or a place's "lat,lon".
    static func planPlace(_ id: String) -> String {
        guard isPlace(id) else { return id }
        return String(id.dropFirst(6))
    }

    /// The widget's tap when Near me has no location yet: the app opens and asks for it (While Using covers the widget).
    static let askLocationLink = "haltewekker://nearme"

    static func isAskLocation(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "haltewekker" && url.host?.lowercased() == "nearme"
    }

    // MARK: which stops

    enum Slot: Equatable, Sendable {
        case stop(StopBoardCore.Stop)
        /// A place: the nearest stop around it with something leaving.
        case around(StopBoardCore.Stop)
        /// Where you are.
        case here

        var key: String {
            switch self {
            case .stop(let s): return "stop:" + s.id
            case .around(let s): return "around:" + s.id
            case .here: return "here"
            }
        }
    }

    /// The boards to show: one stop (the first picked, else the second), two (each once), or where you are. Empty: nothing
    /// picked yet.
    static func slots(_ source: Source, first: StopBoardCore.Stop?, second: StopBoardCore.Stop?) -> [Slot] {
        func slot(_ s: StopBoardCore.Stop) -> Slot { isPlace(s.id) ? .around(s) : .stop(s) }
        switch source {
        case .nearMe:
            return [.here]
        case .one:
            guard let s = first ?? second else { return [] }
            return [slot(s)]
        case .two:
            var out: [StopBoardCore.Stop] = []
            for s in [first, second].compactMap({ $0 }) where !out.contains(where: { $0.id == s.id }) { out.append(s) }
            return out.map(slot)
        }
    }

    // MARK: the stops around a spot

    struct Near: Equatable, Sendable {
        let stop: StopBoardCore.Stop
        let metres: Double
    }

    static func metres(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let r: Double = 6_371_000
        let p1: Double = lat1 * .pi / 180
        let p2: Double = lat2 * .pi / 180
        let dp: Double = (lat2 - lat1) * .pi / 180
        let dl: Double = (lon2 - lon1) * .pi / 180
        let s1: Double = sin(dp / 2)
        let s2: Double = sin(dl / 2)
        let a: Double = s1 * s1 + cos(p1) * cos(p2) * s2 * s2
        return 2 * r * atan2(sqrt(a), sqrt(max(0, 1 - a)))
    }

    /// The box asked around a spot (about 1.3 km each way).
    static func mapStopsURL(lat: Double, lon: Double) -> URL? {
        let dLat: Double = 0.012
        let dLon: Double = 0.019
        var c = URLComponents(string: StopBoardCore.base + "/v1/map/stops")
        c?.queryItems = [.init(name: "min", value: String(format: "%.6f,%.6f", lat - dLat, lon - dLon)),
                         .init(name: "max", value: String(format: "%.6f,%.6f", lat + dLat, lon + dLon))]
        return c?.url
    }

    /// Transitous's `/v1/map/stops` answer: one stop per stop area (its parent's id, so the board covers every platform)
    /// or per name, nearest first, within `maxMetres`, at most `count`.
    static func nearest(_ data: Data, lat: Double, lon: Double, maxMetres: Double = 1500, count: Int = 6) -> [Near] {
        guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return [] }
        return nearest(json: list, lat: lat, lon: lon, maxMetres: maxMetres, count: count)
    }

    static func nearest(json list: [[String: Any]], lat: Double, lon: Double, maxMetres: Double = 1500, count: Int = 6) -> [Near] {
        var raw: [(id: String, key: String, stop: StopBoardCore.Stop, m: Double)] = []
        for m in list {
            guard let id = m["stopId"] as? String, let name = m["name"] as? String,
                  let la = (m["lat"] as? NSNumber)?.doubleValue, let lo = (m["lon"] as? NSNumber)?.doubleValue else { continue }
            let modes: [String] = (m["modes"] as? [String]) ?? []
            let rail: Bool = modes.contains { $0.contains("RAIL") || $0 == "LONG_DISTANCE" || $0 == "HIGHSPEED" }
            let parent: String? = (m["parentId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let key: String = parent.map { "p:" + $0 } ?? ("n:" + name.lowercased())
            let d: Double = metres(lat, lon, la, lo)
            raw.append((id: parent ?? id, key: key, stop: StopBoardCore.Stop(id: parent ?? id, name: name, lat: la, lon: lo, rail: rail), m: d))
        }
        raw.sort { $0.m < $1.m }
        var seen = Set<String>()
        var out: [Near] = []
        for r in raw where r.m <= maxMetres && out.count < count {
            guard seen.insert(r.key).inserted else { continue }
            out.append(Near(stop: r.stop, metres: r.m))
        }
        return out
    }

    /// Of the stops nearest first, the first `want` with something still to leave (not cancelled); a stop with no answer
    /// is skipped. Nothing leaving anywhere: the nearest that answered, alone.
    static func pick(_ candidates: [StopBoardCore.Stop], boards: [String: [StopBoardCore.Departure]], want: Int, now: Date) -> [StopBoardCore.Stop] {
        var out: [StopBoardCore.Stop] = []
        for s in candidates where out.count < want {
            guard let deps = boards[s.id] else { continue }
            let open: [StopBoardCore.Departure] = StopBoardCore.upcoming(deps.filter { !$0.cancelled }, at: now, count: 1)
            if !open.isEmpty { out.append(s) }
        }
        if out.isEmpty, let first = candidates.first(where: { boards[$0.id] != nil }) { return [first] }
        return out
    }

    // MARK: two boards

    struct Row: Equatable, Sendable {
        let board: Int
        let departure: StopBoardCore.Departure
    }

    /// Two boards as one list (the lock screen): the soonest `count`, each board keeping a row when it has one.
    static func merge(_ a: [StopBoardCore.Departure], _ b: [StopBoardCore.Departure], count: Int, now: Date) -> [Row] {
        let ua: [Row] = StopBoardCore.upcoming(a, at: now, count: count).map { Row(board: 0, departure: $0) }
        let ub: [Row] = StopBoardCore.upcoming(b, at: now, count: count).map { Row(board: 1, departure: $0) }
        let all: [Row] = (ua + ub).sorted { l, r in
            if l.departure.time != r.departure.time { return l.departure.time < r.departure.time }
            return l.board < r.board
        }
        var rows: [Row] = Array(all.prefix(count))
        guard count >= 2 else { return rows }
        for (k, list) in [(0, ua), (1, ub)] where !list.isEmpty && !rows.contains(where: { $0.board == k }) {
            // the other board has every row: its last one makes way
            if let i = rows.lastIndex(where: { $0.board != k }) { rows.remove(at: i) }
            rows.append(list[0])
        }
        return rows.sorted { l, r in
            if l.departure.time != r.departure.time { return l.departure.time < r.departure.time }
            return l.board < r.board
        }
    }

    /// Rows for two sections out of `total`: half each (the first the odd one), a section with fewer giving the rest
    /// to the other.
    static func split(total: Int, a: Int, b: Int) -> (Int, Int) {
        let half: Int = (total + 1) / 2
        let na0: Int = min(max(0, a), half)
        let nb: Int = min(max(0, b), total - na0)
        let na: Int = min(max(0, a), total - nb)
        return (na, nb)
    }

    // MARK: search: stops, places and addresses

    enum Kind: String, Codable, Sendable { case stop, address, place }

    struct Hit: Equatable, Hashable, Sendable {
        let id: String
        let name: String
        var town: String = ""
        let lat: Double
        let lon: Double
        let kind: Kind
    }

    /// Transitous's `/v1/geocode` of any type (stops, addresses, places) in the Netherlands, Belgium and their neighbours.
    static func parseGeocodeAny(_ data: Data) -> [Hit] {
        guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return [] }
        var out: [Hit] = []
        for m in list {
            guard let name = m["name"] as? String, let la = (m["lat"] as? NSNumber)?.doubleValue,
                  let lo = (m["lon"] as? NSNumber)?.doubleValue else { continue }
            if let c = m["country"] as? String, !["NL", "BE", "DE", "LU", "FR"].contains(c) { continue }
            let areas: [[String: Any]] = (m["areas"] as? [[String: Any]]) ?? []
            let a = areas.first { ($0["default"] as? Bool) == true } ?? areas.first { ($0["matched"] as? Bool) == true } ?? areas.first
            let t: String = (m["type"] as? String) ?? ""
            let kind: Kind = t == "STOP" ? .stop : t == "ADDRESS" ? .address : .place
            let id: String = kind == .stop ? ((m["id"] as? String) ?? "") : geoId(address: kind == .address, lat: la, lon: lo)
            if id.isEmpty { continue }
            out.append(Hit(id: id, name: name, town: (a?["name"] as? String) ?? "", lat: la, lon: lo, kind: kind))
        }
        return out
    }

    static func geocodeAnyURL(_ text: String, near: (lat: Double, lon: Double)?) -> URL? {
        var c = URLComponents(string: StopBoardCore.base + "/v1/geocode")
        var q: [URLQueryItem] = [.init(name: "text", value: text), .init(name: "numResults", value: "12")]
        if let n = near { q.append(.init(name: "place", value: "\(n.lat),\(n.lon)")) }
        c?.queryItems = q
        return c?.url
    }

    /// Stops first (at most `maxStops`), then places and addresses (at most `maxPlaces`), each once: a place with a
    /// kept hit's name within 75 m of it, or any within 25 m, is a double. A place's id is its `geoId`.
    static func mergeHits(stops: [Hit], places: [Hit], maxStops: Int = 8, maxPlaces: Int = 5) -> [Hit] {
        var out: [Hit] = []
        for s in stops where out.count < maxStops && !out.contains(where: { $0.id == s.id }) { out.append(s) }
        var placed: Int = 0
        for p in places where placed < maxPlaces && p.kind != .stop {
            let name: String = p.name.lowercased()
            let double: Bool = out.contains { o in
                let d: Double = metres(o.lat, o.lon, p.lat, p.lon)
                return d < 25 || (d < 75 && o.name.lowercased() == name)
            }
            if double { continue }
            let id: String = isPlace(p.id) ? p.id : geoId(address: p.kind == .address, lat: p.lat, lon: p.lon)
            out.append(Hit(id: id, name: p.name, town: p.town, lat: p.lat, lon: p.lon, kind: p.kind))
            placed += 1
        }
        return out
    }
}
