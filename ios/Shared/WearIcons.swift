import SwiftUI
import UIKit

/// (0.43.2) The What to wear icons, one weight everywhere (screen, Home, widgets): SF Symbols where they have the thing
/// (coat, jacket, T-shirt, umbrella, water bottle, sunglasses), and three drawn in the same stroke where they don't
/// (scarf, gloves, sweater). Outlined, never filled, so they read the same in tinted and clear widgets.
struct WearItemIcon: View {
    let item: WearTrip.Item
    var size: CGFloat = 22

    var body: some View {
        Group {
            switch item {
            case .scarf: WearGlyph.Scarf().stroke(style: stroke)
            case .gloves: WearGlyph.Gloves().stroke(style: stroke)
            case .sweater: WearGlyph.Sweater().stroke(style: stroke)
            default: Image(systemName: Self.symbol(item)).font(.system(size: size * 0.82, weight: .medium))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var stroke: StrokeStyle { StrokeStyle(lineWidth: max(1.4, size * 1.8 / 24), lineCap: .round, lineJoin: .round) }

    /// The SF Symbol for an item, the first this phone has.
    static func symbol(_ item: WearTrip.Item) -> String {
        let want: [String]
        switch item {
        case .winterCoat: want = ["coat", "jacket"]
        case .coat: want = ["jacket", "coat"]
        case .tshirt: want = ["tshirt"]
        case .umbrella: want = ["umbrella"]
        case .water: want = ["waterbottle", "drop"]
        case .sunglasses: want = ["sunglasses", "sun.max"]
        default: want = ["tshirt"]
        }
        return want.first { UIImage(systemName: $0) != nil } ?? "tshirt"
    }
}

/// The three drawn ones, on a 24-point grid like an SF Symbol.
enum WearGlyph {
    private static func grid(_ r: CGRect) -> (CGFloat, CGFloat) -> CGPoint {
        let s = min(r.width, r.height) / 24, ox = r.minX + (r.width - 24 * s) / 2, oy = r.minY + (r.height - 24 * s) / 2
        return { x, y in CGPoint(x: ox + x * s, y: oy + y * s) }
    }

    struct Scarf: Shape {
        func path(in r: CGRect) -> Path {
            let p = grid(r)
            var path = Path()
            path.move(to: p(5, 6.5))
            path.addCurve(to: p(19, 6.5), control1: p(9.5, 8.7), control2: p(14.5, 8.7))
            path.addLine(to: p(19, 10))
            path.addCurve(to: p(5, 10), control1: p(14.5, 12.2), control2: p(9.5, 12.2))
            path.closeSubpath()
            path.move(to: p(13, 11.5))
            path.addLine(to: p(13, 20))
            path.addLine(to: p(16.5, 18.8))
            path.addLine(to: p(16.5, 11))
            return path
        }
    }

    struct Gloves: Shape {
        func path(in r: CGRect) -> Path {
            let p = grid(r)
            var path = Path()
            path.move(to: p(8, 20.5))
            path.addLine(to: p(16, 20.5))
            path.addLine(to: p(16, 11))
            path.addCurve(to: p(8, 11), control1: p(16, 5.7), control2: p(8, 5.7))
            path.addLine(to: p(8, 13.2))
            path.addLine(to: p(6, 11.4))
            path.addQuadCurve(to: p(3.7, 13.6), control: p(4.1, 10.6))
            path.addLine(to: p(8, 18.2))
            path.move(to: p(8, 17.5))
            path.addLine(to: p(16, 17.5))
            return path
        }
    }

    struct Sweater: Shape {
        func path(in r: CGRect) -> Path {
            let p = grid(r)
            var path = Path()
            path.move(to: p(8.5, 4))
            path.addLine(to: p(12, 5.5))
            path.addLine(to: p(15.5, 4))
            path.addLine(to: p(20, 7))
            path.addLine(to: p(19, 15.5))
            path.addLine(to: p(17, 15.5))
            path.addLine(to: p(17, 20))
            path.addLine(to: p(7, 20))
            path.addLine(to: p(7, 15.5))
            path.addLine(to: p(5, 15.5))
            path.addLine(to: p(4, 7))
            path.closeSubpath()
            path.move(to: p(7, 18))
            path.addLine(to: p(17, 18))
            path.move(to: p(10, 4.6))
            path.addQuadCurve(to: p(14, 4.6), control: p(12, 7.2))
            return path
        }
    }
}
