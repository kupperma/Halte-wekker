import CoreLocation
import SwiftUI

/// A stop found by the search, on the home map: tap it to see the ways there.
struct SearchHitMark: View {
    let hit: Transit.StopHit
    let tap: () -> Void
    var body: some View {
        Button(action: tap) {
            VStack(spacing: 0) {
                Image(systemName: "mappin.circle.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(DS.onAccent, DS.accent)
                Text(Fmt.place(hit.name)).font(DS.caption).foregroundStyle(DS.text).lineLimit(1)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(DS.surface.opacity(0.9), in: Capsule())
            }
            .frame(minWidth: DS.hit, minHeight: DS.hit)
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPressStyle())
        .accessibilityLabel("\(hit.name), found")
        .accessibilityHint("Shows the ways there")
    }
}
