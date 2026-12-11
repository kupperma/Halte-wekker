package nl.haltewekker.ride

import nl.haltewekker.data.VehicleKind
import nl.haltewekker.travelcore.Frame
import nl.haltewekker.travelcore.Project
import nl.haltewekker.travelcore.RideFrame
import nl.haltewekker.travelcore.Source

/**
 * (travel S1c, SPEC 4.5) What the ride screen, the ride tabs and stops and friends' Wait for me and trip card read for
 * the leg you're on: the frame and its projections (`Project.tab`, `friends`), never the legacy times, words or kind
 * (`LegacyReaderTest.s1c`). Only a frame of this leg counts (`legNo == index + 1`); with none (yet) the surfaces show
 * no time, never another leg's. Pure; the iOS twin is `TravelScreens.swift`.
 */
object TravelScreens {
    /** The frame's ride when it is the leg you're on (`index`, 0-based); else null. */
    fun ride(f: Frame, index: Int): RideFrame? = f.ride?.takeIf { it.legNo == index + 1 }

    /** The vehicle you're on doesn't call at this leg's stop (its own calls, the planned ride too) and no other stop was picked. */
    fun notCalling(r: RideFrame?): Boolean = r?.notCalling == true

    /** The leg's arrival is a live time now (the minutes may be green; "on time" only then). */
    fun live(r: RideFrame?): Boolean = r?.arrival?.source == Source.LIVE

    /** (ride-8) The current tab's delay and label: the same as the lock screen's and the notification's. */
    fun shown(r: RideFrame, now: Double): RideTabs.Shown =
        RideTabs.Shown(Project.late(r.arrival), Project.tab(r, now).label.orEmpty(), r.arrival?.stale == true, !r.notCalling)

    /**
     * (match-12, match-14) How the ride screen says the vehicle is known: by the frame's own kind, line and `how` (its
     * own GPS, by hand, else its times: live ones when the leg's arrival is live), never by the legacy source or the
     * leg's kind. Null before one is known (the screen then says it is looking).
     */
    fun howWords(r: RideFrame?): String? {
        if (r == null || !r.known) return null
        val v = r.vehicle
        val what = if (v.kind == "train") v.line.ifEmpty { "the train" } else if (v.line.isEmpty()) "the bus" else "bus ${v.line}"
        return when (v.how) {
            "hand" -> "On $what (you said so)."
            "gps" -> "Found you on $what."
            else -> if (live(r)) "On $what, by its live times." else "On $what, by its times."
        }
    }

    /** "train" or "bus": the word for the one you're on, or are looking for (every kind but a train is a bus here). */
    fun kindWord(r: RideFrame?, legIsTrain: Boolean): String = if ((r?.vehicle?.kind ?: if (legIsTrain) "train" else "bus") == "train") "train" else "bus"

    /** The line pill's kind by the frame's own kind (a replacement bus is a bus); null kind: the leg's. */
    fun pillKind(kind: String?, line: String, legKind: VehicleKind): VehicleKind = when (kind) {
        null -> legKind
        "train" -> VehicleKind.of("", line, true)
        "tram" -> VehicleKind.TRAM
        "metro" -> VehicleKind.METRO
        else -> VehicleKind.BUS
    }

    /**
     * (rule 2) The vehicle's own stops up to the one NS says it ends at today (`cutAt`, by its station name; the first
     * such stop); all of them with no cut, or a cut stop not among them (as iOS `TravelSnap.ownCalls`).
     */
    fun ownCalls(stops: List<nl.haltewekker.data.TripStop>, cutAt: String?): List<nl.haltewekker.data.TripStop> {
        val c = cutAt ?: return stops
        val k = nl.haltewekker.match.TrainRules.stationKey(c)
        if (k.isEmpty()) return stops
        val i = stops.indexOfFirst { nl.haltewekker.match.TrainRules.stationKey(it.name) == k }
        return if (i < 0) stops else stops.subList(0, i + 1)
    }

    /**
     * Where the vehicle you're on ends while it doesn't call at your stop: the stop NS says it ends at today, else where it
     * goes (`headsign`), else its last stop; with its time there (from its own stops). Null while it calls there.
     */
    fun ownEnd(r: RideFrame?, headsign: String?, stops: List<nl.haltewekker.data.TripStop>): Pair<String, Double?>? {
        if (!notCalling(r)) return null
        val cut = r?.to?.cutAt
        val own = ownCalls(stops, cut)
        val last = own.lastOrNull()
        val at = last?.let { it.arrival ?: it.departure }
        if (cut != null) return cut to at
        val name = headsign?.takeIf { it.isNotBlank() } ?: last?.name ?: return null
        return name to at
    }

    /** (K12, INV-01) The current leg's arrival for friends (`Project.friends`); none when it doesn't call there, or no frame of this leg. */
    fun friendsAt(f: Frame, index: Int): Double? = ride(f, index)?.let { Project.friends(it).eta?.toDouble() }

    /** The title and the line under it ("Intercity to Zwolle" / "Get off at Tilburg"), by the frame's vehicle. */
    fun headline(r: RideFrame, legTo: String, stayOnTo: String?): Pair<String, String?> =
        nl.haltewekker.match.TrainRules.headline(r.vehicle.title, r.vehicle.headsign, legTo, stayOnTo)
}
