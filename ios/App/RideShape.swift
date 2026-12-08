import Foundation

/// (0.54.20) A ride's road on Plan's map: the part of its vehicle's whole trip (`/v5/trip`'s shape) between where you
/// get on and where you get off, instead of a straight line from stop to stop. Field, 8 Dec 2026: bus 305 from Veghel
/// was one straight orange line. Plain values, Foundation only (tested, docs/results-paging-vectors.json; Android keeps
/// the planner's own leg shapes, which its answers carry).
enum RideShape {
    struct P: Equatable {
        let lat: Double
        let lon: Double
    }

    /// A stop further than this from the shape: the shape isn't this ride's, the straight line stays.
    static let farMetres: Double = 300

    /// Rough metres (fine at a stop's scale).
    static func metres(_ a: P, _ b: P) -> Double {
        let k: Double = cos((a.lat + b.lat) / 2 * .pi / 180)
        let dy: Double = (a.lat - b.lat) * 111_195
        let dx: Double = (a.lon - b.lon) * 111_195 * k
        return (dx * dx + dy * dy).squareRoot()
    }

    private static func nearest(_ path: [P], to p: P, from i0: Int) -> (i: Int, d: Double)? {
        guard i0 < path.count else { return nil }
        var best: Int = i0
        var bd: Double = metres(path[i0], p)
        for i in (i0 + 1)..<path.count {
            let d: Double = metres(path[i], p)
            if d < bd { bd = d; best = i }
        }
        return (best, bd)
    }

    /// The road from `from` to `to` along `path`: the stops at both ends, the shape's points between the ones nearest
    /// each (the getting off after the getting on). No shape, or one that doesn't pass both stops: the straight line.
    static func slice(_ path: [P], from: P, to: P) -> [P] {
        let straight: [P] = [from, to]
        guard path.count >= 2, let a = nearest(path, to: from, from: 0), a.d <= farMetres,
              let b = nearest(path, to: to, from: a.i), b.d <= farMetres, b.i > a.i else { return straight }
        return [from] + Array(path[a.i...b.i]) + [to]
    }
}
