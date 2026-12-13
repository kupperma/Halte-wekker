package nl.haltewekker

import nl.haltewekker.data.DoorTrip
import nl.haltewekker.data.Ride

/** (travel S5) Small trips for the host tests: one bus ride each, ids and stops made up. */
object S5Trips {
    const val T0 = 30_000.0

    fun ride(trip: String, dep: Double, sched: Double = dep, line: String = "5", from: String = "S1"): Ride =
        Ride(tripId = trip, line = line, name = line, isTrain = false, departure = dep, scheduledDeparture = sched, arrival = dep + 900,
            scheduledArrival = sched + 900, fromStop = "Stop A", fromId = from, toStop = "Stop B")

    fun trip(vararg rides: Ride): DoorTrip = DoorTrip(rides.toList(), rides.first().departure - 300, rides.last().arrival + 120)
}
