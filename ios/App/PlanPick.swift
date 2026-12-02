import Foundation

/// (0.43.5) Plan: "on other times I can click the actual time I want and it goes to the bottom of the screen". A trip
/// is picked by a tap (a card, or one of its Other times), not by swiping the cards; the pick sits at the bottom above
/// Go, and Go starts that one. Plain values, Foundation only (tested; the same rules on Android,
/// docs/plan-pick-vectors.json).
enum PlanPick {
    /// One way there, as the pick sees it: its id, its first ride's trip id, its lines in order, when it leaves
    /// (seconds since 1970) and that time as shown ("07:34").
    struct Way: Equatable, Sendable {
        let id: String
        let firstTrip: String
        let lines: [String]
        let depart: Double
        let time: String
    }

    /// The pick after an answer: the way's id (nil: none to pick) and a note when your pick had to go.
    struct Kept: Equatable, Sendable {
        let id: String?
        let note: String?
    }

    /// The way Go starts: the pick while it's among the ways, else the fastest, else the first.
    static func goId(pick: String?, ways: [Way], fastest: String?) -> String? {
        if let p = pick, ways.contains(where: { $0.id == p }) { return p }
        if let f = fastest, ways.contains(where: { $0.id == f }) { return f }
        return ways.first?.id
    }

    /// The same departure: the same first trip, or the same lines leaving within a minute of each other.
    static func sameDeparture(_ a: Way, _ b: Way) -> Bool {
        if !a.firstTrip.isEmpty && a.firstTrip == b.firstTrip { return true }
        return a.lines == b.lines && abs(a.depart - b.depart) <= 60
    }

    /// The same way at another time: the same lines in the same order.
    static func sameWay(_ a: Way, _ b: Way) -> Bool { !a.lines.isEmpty && a.lines == b.lines }

    /// A new answer came in (planned again): the pick stays on the same departure while it's still there (under its
    /// new id), else it goes back to the fastest and says so. No pick before: the fastest, no note.
    static func afterReplan(previous: Way?, ways: [Way], fastest: String?) -> Kept {
        let fallback: String? = goId(pick: nil, ways: ways, fastest: fastest)
        guard let p = previous else { return Kept(id: fallback, note: nil) }
        if let same = ways.first(where: { sameDeparture($0, p) }) { return Kept(id: same.id, note: nil) }
        if fallback == nil { return Kept(id: nil, note: "Your \(p.time) isn’t in the new answer.") }
        return Kept(id: fallback, note: "Your \(p.time) isn’t in the new answer: Go takes the fastest now.")
    }

    /// Other times of the picked way: the same lines, leaving later, one per minute, soonest first, at most `max`;
    /// none that is already one of `shown`.
    static func otherTimes(picked: Way, candidates: [Way], shown: [Way] = [], max: Int = 3) -> [Way] {
        var out: [Way] = []
        let sorted: [Way] = candidates.sorted { $0.depart < $1.depart }
        for c in sorted where sameWay(c, picked) && c.depart > picked.depart + 30 {
            if out.contains(where: { abs($0.depart - c.depart) < 60 }) { continue }
            if shown.contains(where: { sameDeparture($0, c) }) { continue }
            out.append(c)
            if out.count >= max { break }
        }
        return out
    }

    /// Go's words. (0.45.0) It picks the trip (it docks it), it doesn't start the alarm: "Take the 07:34", "Take this
    /// trip"; where it wakes you is in its hint (`goHint`). It said "Go · 07:34 · wake me before Nassausingel".
    static func goTitle(time: String?, stop: String) -> String {
        guard let t = time, !t.isEmpty else { return "Take this trip" }
        return "Take the \(t)"
    }

    /// (0.45.0) Go's hint: what taking it does.
    static func goHint(stop: String) -> String {
        "Docks it at the bottom. Once you’re on, it wakes you before \(stop)."
    }
}

/// (0.43.5) Plan's map on the way you picked: its rides' stops in the part of the map the panel at the top and the
/// cards at the bottom leave free, with a little room. 0.43.4 framed them on the whole screen with half as much again
/// around them, so with the panels over most of it you saw the country around a trip.
enum PlanMapFit {
    /// (0.52.3) The least share of the map's height the way is fitted into.
    static let minWindow: Double = 0.25
    /// `size`: the map's width and height (points); `top`, `bottom`: what covers it there; `side`: room left and right.
    static func fit(_ points: [GeoPoint], width: Double, height: Double, top: Double, bottom: Double, side: Double = 24,
                    pad: Double = 1.25, minMetres: Double = 900) -> MapFrame.Region? {
        let pts: [GeoPoint] = points.filter(MapFrame.valid)
        guard let first = pts.first, width > 1, height > 1 else { return nil }
        var minLat: Double = first.lat, maxLat: Double = first.lat, minLon: Double = first.lon, maxLon: Double = first.lon
        for p in pts.dropFirst() {
            minLat = min(minLat, p.lat); maxLat = max(maxLat, p.lat)
            minLon = min(minLon, p.lon); maxLon = max(maxLon, p.lon)
        }
        let midLat: Double = (minLat + maxLat) / 2
        let midLon: Double = (minLon + maxLon) / 2
        let k: Double = max(0.05, cos(midLat * .pi / 180))
        let minDeg: Double = minMetres / 111_320
        let spanLat: Double = max(minDeg, (maxLat - minLat) * pad)
        let spanLon: Double = max(minDeg / k, (maxLon - minLon) * pad)
        // the free window, as shares of the map. (0.52.3) Never less than a quarter, from the top panel down: under two
        // cards, Your pick and Take the window was 66 of 852 points, and a trip across Brabant fitted into that sliver
        // showed the whole of the Netherlands and Belgium (a sixth was the floor). The points may then sit a little
        // under the bottom panel's top edge.
        let t: Double = max(0, top)
        let b: Double = min(max(0, bottom), max(0, height - t - height * minWindow))
        let freeH: Double = max(minWindow, (height - t - b) / height)
        let freeW: Double = max(0.5, (width - 2 * max(0, side)) / width)
        let aspect: Double = height / width
        let byHeight: Double = spanLat / freeH
        let byWidth: Double = spanLon * k * aspect / freeW
        let latDelta: Double = min(170, max(byHeight, byWidth))
        let lonDelta: Double = min(350, latDelta / (k * aspect))
        // the window's middle, below (+) or above (−) the map's middle, as a share of its height
        let windowMid: Double = (t + (height - t - b) / 2) / height
        let clampedMid: Double = min(0.9, max(0.1, windowMid))
        let lat: Double = midLat + latDelta * (clampedMid - 0.5)
        return MapFrame.Region(lat: lat, lon: midLon, latDelta: latDelta, lonDelta: lonDelta)
    }
}
