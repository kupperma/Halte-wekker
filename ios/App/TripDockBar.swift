import SwiftUI

/// (0.43.5) A bar the root hands the home to draw at its bottom, above its own tab bar (Friends, Your week,
/// Settings) in the Next trip first look: the trip dock, or the ride made smaller. Nil: the root insets it itself.
struct HomeDock {
    let view: AnyView
}

private struct HomeDockKey: EnvironmentKey {
    static let defaultValue: HomeDock? = nil
}

extension EnvironmentValues {
    var homeDock: HomeDock? {
        get { self[HomeDockKey.self] }
        set { self[HomeDockKey.self] = newValue }
    }
}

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
        // (0.43.5, big text) the bar takes its whole height (the safe-area inset reserves it, the home moves up), and its
        // words stop growing where three short lines still fit
        .fixedSize(horizontal: false, vertical: true)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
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
        VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 10) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 3) {
                    if let t {
                        Text("\(Fmt.hhmm(t.first.departure)) → \(Fmt.hhmm(t.end))").font(DS.bodyStrong).monospacedDigit()
                            .foregroundStyle(DS.text).lineLimit(1).minimumScaleFactor(0.8)
                        PickLines(trip: t)
                        Text(statusText(s, t, now: now)).font(DS.footnoteStrong).monospacedDigit()
                            .foregroundStyle(s == .gone || s == .boarding ? DS.warning : DS.accentText)
                            .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                        if s == .picked || s == .watching, t.first.walkBefore > 0 {
                            Text("\(t.first.walkBefore) min walk to \(Fmt.place(t.first.fromStop))").font(DS.footnote).monospacedDigit()
                                .foregroundStyle(DS.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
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
        extra(s)
        }
        .padding(.leading, 14).padding(.trailing, 4).padding(.vertical, 8)
        .background(DS.surface, in: RoundedRectangle(cornerRadius: DS.cardRadiusSmall, style: .continuous))
        .overlay(alignment: .top) {
            Capsule().fill(DS.secondary.opacity(0.4)).frame(width: 36, height: 4).padding(.top, 4).accessibilityHidden(true)
        }
        .dsFloat()
    }

    /// (0.43.5) Under the bar: "Looks like you're on the 305 (leaves 07:34) · Yes / No" (`StandingWith`), else the
    /// background look ("Keep looking with the screen off", or "Looking in the background · Stop").
    @ViewBuilder private func extra(_ s: TripDock.State) -> some View {
        if let st = go.standing {
            let f: Ride = st.first
            HStack(spacing: 8) {
                Text(StandingWith.question(line: f.isTrain ? Transit.trainLabel(f.line) : f.line, leaves: Fmt.hhmm(f.departure)))
                    .font(DS.subStrong).monospacedDigit().foregroundStyle(DS.text).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                pill("Yes", hint: "Starts the ride on it now") { go.standingYes() }
                Button("No") { go.standingNo() }
                    .font(DS.subStrong).foregroundStyle(DS.accentText).frame(minWidth: DS.hit, minHeight: DS.hit)
            }
            .padding(.trailing, 10)
        } else if go.lookingOff != nil {
            HStack(spacing: 8) {
                Image(systemName: "lock.iphone").foregroundStyle(DS.accentText)
                Text(BackgroundLook.lookingTitle).font(DS.footnoteStrong).foregroundStyle(DS.text)
                Spacer(minLength: 4)
                Button("Stop") { go.stopLookingOff() }
                    .font(DS.subStrong).foregroundStyle(DS.accentText).frame(minWidth: DS.hit, minHeight: DS.hit)
                    .accessibilityHint("Stops looking with the screen off")
            }
            .padding(.trailing, 10)
        } else if s == .watching || s == .boarding,
                  BackgroundLook.offers(watching: go.watching, riding: trip.phase != .idle, looking: false) {
            Button { go.keepLookingOff() } label: {
                Label(BackgroundLook.buttonTitle, systemImage: "lock.iphone").font(DS.subStrong).foregroundStyle(DS.accentText)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: DS.hit, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Lock your phone: it keeps looking and starts the ride by itself")
        }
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

/// (0.43.5) "Was the 305 full?" on screen: its notification's body was tapped (during a ride too). Over whatever is open.
struct BusyAskCard: View {
    let prompt: BusyStore.Prompt
    @ObservedObject private var busy = BusyStore.shared

    var body: some View {
        let w = BusyBus.ask(line: prompt.line)
        VStack(alignment: .leading, spacing: DS.s12) {
            Text(w.title).font(DS.headline).foregroundStyle(DS.text).accessibilityAddTraits(.isHeader)
            Text(w.body).font(DS.sub).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: DS.s8) {
                ForEach([BusyBus.Level.full, .busy, .fine], id: \.self) { l in
                    Button { withAnimation(DS.quick) { busy.answer(l) } } label: {
                        Text(l.word).font(DS.bodyStrong).foregroundStyle(l == .full ? DS.onAccent : DS.text)
                            .frame(maxWidth: .infinity, minHeight: DS.hit)
                            .background(l == .full ? DS.accent : DS.surface3, in: Capsule())
                    }
                    .buttonStyle(DSPressStyle())
                }
            }
            Button("Not now") { withAnimation(DS.quick) { busy.answer(nil) } }
                .font(DS.subStrong).foregroundStyle(DS.accentText).frame(maxWidth: .infinity, minHeight: DS.hit)
        }
        .padding(DS.s16)
        .background(DS.surface, in: RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous))
        .dsFloat()
        .padding(.horizontal, DS.edge)
    }
}
