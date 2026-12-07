import Foundation

/// (0.54.16) "When UI elements cover the bottom, the 'you' centre moves up": the home and ride maps fill the screen, but
/// the search bar and place chips cover the top and the dock or trip sheet, "Finding your trip…", the stop card and the
/// tab bar the bottom. Follow-me, recenter and framing centre in the part left free between them: these are the insets
/// (MapKit's safe area on iOS, the map's padding on Android), from where the overlays are measured. Plain values,
/// tested in `MapCenterTests` against docs/map-center-vectors.json (Android: `core/MapCenter.kt`). Foundation only.
enum MapCenter {
    /// pt: a little room between an overlay and what's centred.
    static let gap: Double = 8
    /// The free part never gets smaller than this share of the map (a sheet up large still leaves a band to centre in):
    /// the insets give way, each by its share.
    static let minFree: Double = 0.2

    struct Insets: Equatable, Sendable {
        var top: Double
        var bottom: Double
        static let zero = Insets(top: 0, bottom: 0)
    }

    /// All in the same coordinates (points, y down). `mapTop`/`mapBottom`: the map's own edges. `topCover`: the lowest
    /// edge of what covers the top (the status bar, the search and chips); `bottomCover`: the highest edge of what covers
    /// the bottom (the tab bar, the dock or sheet, the cards). Nil: nothing there.
    static func insets(mapTop: Double, mapBottom: Double, topCover: Double?, bottomCover: Double?) -> Insets {
        let h: Double = mapBottom - mapTop
        guard h > 0, h.isFinite else { return .zero }
        var top: Double = 0
        if let t = topCover, t.isFinite, t > mapTop { top = min(h, t - mapTop + gap) }
        var bottom: Double = 0
        if let b = bottomCover, b.isFinite, b < mapBottom { bottom = min(h, mapBottom - b + gap) }
        let most: Double = h * (1 - minFree)
        let sum: Double = top + bottom
        if sum > most, sum > 0 {
            let k: Double = most / sum
            top *= k
            bottom *= k
        }
        return Insets(top: round(top), bottom: round(bottom))
    }

    /// Where a point centred in the free part sits, as a share of the map's height from its top (0.5: the middle).
    static func centreShare(_ i: Insets, height: Double) -> Double {
        guard height > 0 else { return 0.5 }
        return (i.top + (height - i.bottom)) / 2 / height
    }
}
