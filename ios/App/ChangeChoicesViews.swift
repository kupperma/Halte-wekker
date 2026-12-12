import SwiftUI

/// (0.46.1) At a change onto a bus: every bus from the station's stop letters that gets you to the next leg's stop,
/// earliest there first, with the walk to its letter (`ChangeChoices`). Yours is marked; nothing here switches by itself.
struct DSChangeChoiceList: View {
    let choices: [ChangeChoices.Option]
    let dest: String
    let mine: String?
    var updated: Date? = nil
    /// (travel S3b, INV-18) Yours leaves before your walk: "Yours · run".
    var run: Bool = false
    @State private var more = false

    var body: some View {
        let shown: [ChangeChoices.Option] = Array(choices.prefix(more ? 12 : 6))
        VStack(alignment: .leading, spacing: 0) {
            DSHeader(title: "Next buses to \(dest)", sub: updated.map { "updated \(Fmt.hhmm($0))" })
                .padding(.bottom, 6)
            ForEach(shown) { o in
                DSChangeChoiceRow(o: o, mine: o.tripId == mine, run: run)
            }
            if choices.count > 6 {
                Button { withAnimation(DS.quick) { more.toggle() } } label: {
                    Text(more ? "Show fewer" : "Show more").font(DS.subStrong).foregroundStyle(DS.accentText)
                        .frame(minWidth: DS.hit, minHeight: DS.hit).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct DSChangeChoiceRow: View {
    let o: ChangeChoices.Option
    let mine: Bool
    var run: Bool = false

    var body: some View {
        let dep = Date(timeIntervalSince1970: o.departure)
        let arr = Date(timeIntervalSince1970: o.arrival)
        let from: String = ChangeChoices.fromWords(letter: o.letter, stop: Fmt.place(o.stop))
        let walk: Int = Int((o.walk / 60).rounded())
        let ride: Int = max(1, Int(((o.arrival - o.departure) / 60).rounded()))
        let d: Int = o.delayMinutes
        let late0: String = d >= 1 ? "\(d) min late" : d <= -1 ? "\(-d) min early" : o.live ? "on time" : "timetable"
        // (a delay where its trip starts is only predicted: field, 1 December, the 306 "+21" left at 18:59)
        let late: String = o.origin && d >= 3 ? "\(late0), may be sooner (it starts here)" : late0
        HStack(alignment: .top, spacing: 10) {
            DSLinePill(line: o.line, train: o.isTrain).frame(width: 46, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text("From \(from) · \(walk) min walk").font(DS.bodyStrong).foregroundStyle(DS.text).lineLimit(2)
                if mine {
                    Label(run ? "Yours · run" : "Yours", systemImage: "checkmark").font(DS.caption).foregroundStyle(DS.accentSoftText)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(DS.accentSoft, in: Capsule())
                }
                Text("Leaves \(Fmt.hhmm(dep)) · \(late)").font(DS.footnoteStrong).monospacedDigit()
                    .foregroundStyle(d >= 3 ? DS.warning : DS.secondary)
                Text("\(ride) min ride").font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                Text(Fmt.hhmm(arr)).font(DS.bigNumber).monospacedDigit().foregroundStyle(DS.text)
                Text("there").font(DS.footnote).foregroundStyle(DS.secondary)
            }
        }
        .padding(.vertical, 10)
        .overlay(alignment: .top) { Rectangle().fill(DS.divider).frame(height: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Bus \(o.line) from \(from), \(walk) minutes walk, leaves \(Fmt.hhmm(dep)), \(late), there at \(Fmt.hhmm(arr))\(mine ? ", yours" : "")")
    }
}

/// "Faster: 158 at 19:00 from stop D, home 19:24", quietly, with one tap to take it (no sound, no switch by itself).
struct DSFasterNote: View {
    @EnvironmentObject var trip: TripManager
    let offer: TripManager.FasterOffer

    var body: some View {
        VStack(alignment: .leading, spacing: DS.s8) {
            HStack(alignment: .firstTextBaseline, spacing: DS.s8) {
                Image(systemName: "bolt.fill").foregroundStyle(DS.accentText).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(offer.text).font(DS.subStrong).monospacedDigit().foregroundStyle(DS.text).fixedSize(horizontal: false, vertical: true)
                    Text(offer.detail).font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            DSQuietButton(title: "Take the \(offer.option.line)", icon: "arrow.triangle.branch", full: true) { trip.takeFaster() }
                .accessibilityHint("Your next leg expects this bus instead")
        }
    }
}
