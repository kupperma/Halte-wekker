import Foundation

/// (0.42.20) "Fastest trip, zoomed out": every stop in the list has its marker on the map, and the map shows you and
/// all of them. 0.42.19 could list two stops with the map zoomed in on you alone (the camera was set once, early, and
/// MapKit kept its own first framing of just you); now the frame is checked each time the map settles and fitted
/// again whenever the listed stops change, unless you moved the map by hand. Plain values, Foundation only (tested;
/// the same rules on Android, docs/nearby-mapfit-vectors.json).
enum NearbyMapFit {
    /// A row of the list: its stop's id, name and where it is (nil or nonsense: not known).
    struct Row: Equatable, Sendable {
        let id: String
        let name: String
        let lat: Double?
        let lon: Double?
    }

    /// A row's marker on the map.
    struct Marker: Equatable, Sendable {
        let id: String
        let lat: Double
        let lon: Double
        var point: GeoPoint { GeoPoint(lat: lat, lon: lon) }
    }

    /// A usable spot: finite, on the globe, and not 0,0 (what a missing coordinate often turns into).
    static func valid(_ lat: Double?, _ lon: Double?) -> GeoPoint? {
        guard let a = lat, let o = lon, a.isFinite, o.isFinite else { return nil }
        guard abs(a) <= 90, abs(o) <= 180 else { return nil }
        if abs(a) < 0.000_001 && abs(o) < 0.000_001 { return nil }
        return GeoPoint(lat: a, lon: o)
    }

    /// One marker per row, in the rows' order: where the row says, else what `lookup` finds by its id or name (the
    /// stops around, the trip's own stop); a row with neither has no place to be drawn and is left out.
    static func markers(_ rows: [Row], lookup: (_ id: String, _ name: String) -> GeoPoint?) -> [Marker] {
        var out: [Marker] = []
        var seen = Set<String>()
        for r in rows where seen.insert(r.id).inserted {
            let p: GeoPoint? = valid(r.lat, r.lon) ?? lookup(r.id, r.name).flatMap { valid($0.lat, $0.lon) }
            guard let p else { continue }
            out.append(Marker(id: r.id, lat: p.lat, lon: p.lon))
        }
        return out
    }

    /// What the frame was fitted to: the markers' ids and places (about 10 m), in any order.
    static func key(_ ms: [Marker]) -> String {
        let parts: [String] = ms.map { m in
            let a: Int = Int((m.lat * 10_000).rounded())
            let o: Int = Int((m.lon * 10_000).rounded())
            return "\(m.id)@\(a),\(o)"
        }
        return parts.sorted().joined(separator: ";")
    }

    /// Fit again: the markers changed since the last fit (`last`), and the map wasn't moved by hand.
    static func shouldFit(last: String?, key: String, byHand: Bool) -> Bool {
        !byHand && key != last
    }

    /// The frame for you and the markers (`Nearby.frame`; with no marker, the stops around, `others`, else
    /// `radius` × 2 across). Nil: nothing to frame.
    static func frame(you: GeoPoint?, markers ms: [Marker], others: [GeoPoint] = [], radius: Double) -> Nearby.Frame? {
        let pts: [GeoPoint] = ms.isEmpty ? others : ms.map(\.point)
        guard let centre = you ?? pts.first else { return nil }
        let least: Double = pts.isEmpty ? radius * 2 : 600
        return Nearby.frame(you: centre, stops: pts, minMetres: least)
    }

    /// The map's view (centre and spans) shows every one of `pts`, `inset` (a share of each span) in from its edges.
    static func covers(_ view: Nearby.Frame, _ pts: [GeoPoint], inset: Double = 0.02) -> Bool {
        let halfLat: Double = view.latDelta / 2 * (1 - 2 * inset)
        let halfLon: Double = view.lonDelta / 2 * (1 - 2 * inset)
        for p in pts {
            let dLat: Double = abs(p.lat - view.lat)
            var dLon: Double = abs(p.lon - view.lon)
            if dLon > 180 { dLon = 360 - dLon }
            if dLat > halfLat || dLon > halfLon { return false }
        }
        return true
    }

    /// The map settled: fit again when it doesn't show you and every marker, it wasn't moved by hand, and it was
    /// fitted fewer than `maxHeals` times for these markers (never a loop).
    static func needsHeal(view: Nearby.Frame, points: [GeoPoint], byHand: Bool, heals: Int) -> Bool {
        guard !byHand, !points.isEmpty, heals < maxHeals else { return false }
        return !covers(view, points)
    }

    static let maxHeals = 3

    // MARK: (0.42.24) where a stop is on the screen, without asking MapKit while the view is drawn

    /// Where `p` is on a map `width` × `height` points showing `view` (its centre and spans, north up), in points from
    /// its top left: Web Mercator, as MapKit draws it. 0.42.15–0.42.23 asked MapKit's `MapProxy` while the screen was
    /// drawn; that made a loop SwiftUI cut by never drawing the map's contents again, so the first, empty ones stayed:
    /// no dot, card or walk line for any row. Nil: no view yet, or a view or size of nothing.
    static func screen(_ p: GeoPoint, view: Nearby.Frame, width: Double, height: Double) -> NearbyCards.Point? {
        guard width > 0, height > 0, view.lonDelta > 0, view.latDelta > 0, view.lonDelta.isFinite,
              valid(p.lat, p.lon) != nil, abs(view.lat) < 85 else { return nil }
        let perRadian: Double = width / (view.lonDelta * .pi / 180)        // points per radian, the same both ways
        var dLon: Double = p.lon - view.lon
        if dLon > 180 { dLon -= 360 }
        if dLon < -180 { dLon += 360 }
        let x: Double = width / 2 + dLon * .pi / 180 * perRadian
        let y: Double = height / 2 - (mercator(p.lat) - mercator(view.lat)) * perRadian
        guard x.isFinite, y.isFinite else { return nil }
        return NearbyCards.Point(x: x, y: y)
    }

    private static func mercator(_ lat: Double) -> Double {
        let r: Double = max(-85, min(85, lat)) * .pi / 180
        return log(tan(.pi / 4 + r / 2))
    }

    // MARK: (0.42.24) what the map drew, for the field log

    /// Why not every row has a card on the map ("none": they all have one).
    static func hiddenReason(rows: Int, markers: Int, onScreen: Int, cards: Int, mapReady: Bool, sheetOpen: Bool) -> String {
        if rows == 0 { return "no rows" }
        if sheetOpen { return "a stop is open" }
        if !mapReady { return "map not ready" }
        if markers < rows { return "no place for \(rows - markers)" }
        if onScreen < markers { return "\(markers - onScreen) off the map" }
        if cards < onScreen { return "no room for \(onScreen - cards)" }
        return "none"
    }

    /// "nearby map · rows 2 · markers 2 · cards 2 · hidden reason none".
    static func logLine(rows: Int, markers: Int, cards: Int, hidden: String) -> String {
        "nearby map · rows \(rows) · markers \(markers) · cards \(cards) · hidden reason \(hidden)"
    }
    // MARK: (0.42.26) room for the cards

    /// Points kept free at a map's sides when it's fitted.
    struct Insets: Equatable, Sendable {
        var top: Double
        var left: Double
        var bottom: Double
        var right: Double
    }

    /// The cards' room around the dots on the nearby map: under the top bar, above the credits, off the sides.
    static let cardInsets = Insets(top: 56, left: 16, bottom: 40, right: 16)

    /// `f` grown so what it framed fits in a map `width` x `height` less `insets`, its middle in the middle of what's
    /// left (so the cards by the dots at its edges fit too). Unchanged when the insets leave less than a third.
    static func padded(_ f: Nearby.Frame, width: Double, height: Double, insets i: Insets) -> Nearby.Frame {
        let iw: Double = width - i.left - i.right
        let ih: Double = height - i.top - i.bottom
        guard width > 0, height > 0, iw >= width / 3, ih >= height / 3 else { return f }
        let lonD: Double = f.lonDelta * width / iw
        let latD: Double = f.latDelta * height / ih
        let dx: Double = (i.left - i.right) / 2            // the free part's middle is this far right of the view's
        let dy: Double = (i.top - i.bottom) / 2            // …and this far down
        return Nearby.Frame(lat: f.lat + dy * latD / height, lon: f.lon - dx * lonD / width, latDelta: latD, lonDelta: lonD)
    }
}
