import SwiftUI

/// (0.43.5) The trip dock: the trip you picked, in one bar at the bottom of the home and of Friends, like a music app's
/// mini player. Fastest trip made small: its watching runs on behind it (`GoStore`), the ride screen takes over by
/// itself once you're on board, "I'm on it" starts it by hand, a tap (or a swipe up) opens the whole trip, × lets it go.
/// What it says is `TripDock`'s.
struct TripDockBar: View {
    @EnvironmentObject var go: GoStore
    @EnvironmentObject var trip: TripManager

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { tl in
            bar(now: tl.date)
        }
        .padding(.horizontal, DS.edge)
        .padding(.top, 6).padding(.bottom, 4)
        .gesture(DragGesture(minimumDistance: 24).onEnded { v in
            if v.translation.height < -40 { open() }
        })
    }

    private func open() {
        withAnimation(.easeInOut(duration: 0.35)) { go.expand() }
    }

    private func state(_ t: DoorTrip?, now: Date) -> TripDock.State {
        var i = TripDock.Input(docked: go.docked, leave: t?.start.timeIntervalSince1970,
                               departure: (go.dockedDeparture ?? t?.first.departure)?.timeIntervalSince1970, now: now.timeIntervalSince1970)
        i.seen = go.seen != nil || go.onBoard != nil
        i.riding = trip.phase != .idle
        i.ended = go.arrived || !go.watching
        return TripDock.state(i)
    }

    @ViewBuilder private func bar(now: Date) -> some View {
        let t: DoorTrip? = go.best
        let s: TripDock.State = state(t, now: now)
        HStack(spacing: 10) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 3) {
                    if let t {
                        Text("\(Fmt.hhmm(t.first.departure)) → \(Fmt.hhmm(t.end))").font(DS.bodyStrong).monospacedDigit()
                            .foregroundStyle(DS.text).lineLimit(1)
                        PickLines(trip: t)
                        Text(statusText(s, t, now: now)).font(DS.footnoteStrong).monospacedDigit()
                            .foregroundStyle(s == .gone || s == .boarding ? DS.warning : DS.accentText)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        if s == .picked || s == .watching, t.first.walkBefore > 0 {
                            Text("\(t.first.walkBefore) min walk to \(Fmt.place(t.first.fromStop))").font(DS.footnote).monospacedDigit()
                                .foregroundStyle(DS.secondary).lineLimit(1)
                        }
                    } else {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(go.error ?? "Finding your trip to \(go.dest.short)…").font(DS.sub).foregroundStyle(DS.text).lineLimit(2)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(minHeight: DS.hit)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the whole trip")
            control(s, t)
            Button { withAnimation(.easeInOut(duration: 0.35)) { go.close() } } label: {
                Image(systemName: "xmark").font(.body.weight(.bold)).foregroundStyle(DS.secondary)
                    .frame(width: DS.hit, height: DS.hit).contentShape(Rectangle())
            }
            .buttonStyle(DSPressStyle())
            .accessibilityLabel("Clear this trip. This stops the watching.")
        }
        .padding(.leading, 14).padding(.trailing, 4).padding(.vertical, 8)
        .background(DS.surface, in: RoundedRectangle(cornerRadius: DS.cardRadiusSmall, style: .continuous))
        .overlay(alignment: .top) {
            Capsule().fill(DS.secondary.opacity(0.4)).frame(width: 36, height: 4).padding(.top, 4).accessibilityHidden(true)
        }
        .dsFloat()
    }

    private func statusText(_ s: TripDock.State, _ t: DoorTrip, now: Date) -> String {
        let leave: String = TripDock.leaveWords(leave: t.start.timeIntervalSince1970, now: now.timeIntervalSince1970, time: Fmt.hhmm(t.start))
        let f: Ride = t.first
        let line: String = f.isTrain ? Transit.trainLabel(f.line) : f.line
        let departed: String = go.dockedDeparture.map { Fmt.hhmm($0) } ?? Fmt.hhmm(f.departure)
        let next: String? = t.first.departure > (go.dockedDeparture ?? .distantPast) ? Fmt.hhmm(t.first.departure) : nil
        return TripDock.status(s, leave: leave, line: line, departed: departed, next: next)
    }

    @ViewBuilder private func control(_ s: TripDock.State, _ t: DoorTrip?) -> some View {
        switch s {
        case .gone:
            if let t, t.first.departure > (go.dockedDeparture ?? .distantPast) {
                pill("Take \(Fmt.hhmm(t.first.departure))", hint: "Docks the next one of this way") { go.takeNext() }
            }
        case .ended:
            pill("Watch again", hint: "Looks for your trip again") { go.again() }
        case .picked, .watching, .boarding:
            if let t {
                pill("I’m on it", hint: "Starts the ride now, with the alarm") { go.startByHand(t) }
            }
        case .empty, .riding:
            EmptyView()
        }
    }

    private func pill(_ title: String, hint: String, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            Text(title).font(DS.subStrong).monospacedDigit().foregroundStyle(DS.onAccent).lineLimit(1).fixedSize()
                .padding(.horizontal, 14).frame(minHeight: 40)
                .background(DS.accent, in: Capsule())
                .frame(minHeight: DS.hit).contentShape(Rectangle())
        }
        .buttonStyle(DSPressStyle())
        .accessibilityHint(hint)
    }
}
