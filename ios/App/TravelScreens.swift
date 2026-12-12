import Foundation

/// (travel S1c, SPEC 4.5) What the ride screen, the ride tabs, friends and the live link read for the leg you're on:
/// the frame's projections (`TC.Project.rideHero`, `tab`; friends and the live link call `TC.Project.friends` and
/// `liveLink` on `legFrame`), never the legacy times (`LegacyReaderTests.test_s1c`). Only a frame of this leg counts
/// (`legNo == index + 1`); with none (yet) the surfaces show no time, never another leg's.
extension TripManager {
    /// The frame, when its ride is the leg you're on.
    var legFrame: TC.Frame? {
        let f: TC.Frame = TravelHost.shared.frame
        guard let r = f.ride, r.legNo == index + 1 else { return nil }
        return f
    }

    /// The ride part of `legFrame`.
    var legRide: TC.RideFrame? { legFrame?.ride }

    /// The vehicle you're on doesn't call at this leg's stop by its own calls (the planned ride too), and no other stop
    /// was picked instead: no time, no countdown, the frame's words.
    var frameNotCalling: Bool {
        guard let r = legRide else { return false }
        return r.to.calls == .no && !r.to.offPlan
    }

    /// The frame's words while it doesn't call there ("This train doesn’t stop at Eindhoven", "This train ends at
    /// Tilburg today"); nil otherwise.
    var frameWords: String? { frameNotCalling ? legRide?.words : nil }

    /// The leg's one arrival, as every surface shows it (INV-01); nil: not known, or it doesn't call there.
    var frameArrival: Date? {
        guard !frameNotCalling, let a = legRide?.arrival else { return nil }
        return Date(timeIntervalSince1970: Double(a.at))
    }

    /// The metres left to your stop, as the frame has them (nil: not known, or it doesn't call there).
    var frameMetres: Double? { legRide?.metres.map { Double($0) } }

    /// (travel S2a carry-over, INV-07, match-12) The leg you're on goes by train, by the frame's own vehicle kind: the
    /// vehicle's (a rail-replacement bus is no train), the planned ride's before a vehicle is known. With no frame of
    /// this leg yet, the leg's planned mode, which is what the frame says then. The ride screen's words and colours read
    /// this, never the leg's mode (`LegacyReaderTests.test_s1c`).
    var frameIsTrain: Bool {
        if let r = legRide { return r.vehicle.kind == .train }
        return leg?.mode == .train
    }

    /// (travel S2a carry-over) This leg is the trip's last by train (its station's OV-fiets line): the legs' planned
    /// modes, since it is about the stations, not the vehicle you're on.
    var lastTrainLeg: Bool {
        guard let l = leg, l.mode == .train else { return false }
        return !legs.dropFirst(index + 1).contains { $0.mode == .train }
    }

    /// The leg's arrival is a live time now (the minutes may be green; "on time" only then).
    var frameLive: Bool { legRide?.arrival?.source == .live }

    /// The ride screen's hero at `now`.
    func rideHero(now: Date = Date()) -> TC.Project.Hero? {
        legFrame.flatMap { TC.Project.rideHero($0, now: now.timeIntervalSince1970) }
    }

    /// The current tab's time, delay and label.
    var rideTab: TC.Project.Tab? { legFrame.flatMap { TC.Project.tab($0) } }

    /// (travel S4, SPEC 4.10) The leg's stop rows from the frame, by where the vehicle is: passed, next, ahead, yours
    /// (nil: no calls of the vehicle you're on yet).
    var frameStops: [TC.RideFrame.Stop]? { legRide?.stops }

    /// (travel S4) The ride screen's stops, bar dots and long run from the frame's rows (`TC.Project.rideRows`), the dots
    /// past the bar's own progress.
    func rideRows(now: Date = Date()) -> TC.Project.RideRows? {
        legFrame.flatMap { TC.Project.rideRows($0, progress: progress(at: now), now: now.timeIntervalSince1970) }
    }

    /// (travel S4) The vehicle's call a row stands for (to make it your stop), when the calls are still the ones the
    /// rows were made from.
    func call(of row: TC.RideFrame.Stop) -> TripStop? {
        guard vehicleAllStops.indices.contains(row.index), vehicleAllStops[row.index].name == row.name else { return nil }
        return vehicleAllStops[row.index]
    }

    /// The vehicle's own stops, up to the one NS says it ends at today (the frame's cut) when it doesn't call at yours.
    var ownCalls: [TripStop] {
        TravelSnap.ownCalls(vehicleAllStops, names: \.name, cutAt: frameNotCalling ? legRide?.to.cutAt : nil)
    }

    /// Where the vehicle you're on ends while it doesn't call at your stop: the stop NS says it ends at today, else
    /// where it goes; with its time there. Nil while it calls there.
    var ownEnd: (name: String, at: Date?)? {
        guard frameNotCalling else { return nil }
        if let c = legRide?.to.cutAt { return (c, ownCalls.last?.arrival) }
        guard !headsign.isEmpty else { return nil }
        return (headsign, vehicleAllStops.last?.arrival)
    }
}
