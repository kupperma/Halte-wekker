import Foundation

/// (power P2, 1.5) A thread's gate: while it's parked, `wait` blocks the thread without waking it at all, until it is
/// let go (`set(false)`). The freeze watchdog (`Watchdog`) parks its check thread while the app is behind the screen:
/// there it woke every second and poked the main thread, all ride long and for every look with the screen off, and
/// threw the result away (a stall behind the screen isn't a freeze). Foundation only (tested: PowerSaveTests `test_parkGate`).
final class ParkGate: @unchecked Sendable {
    private let cond = NSCondition()
    private var parked: Bool

    init(parked: Bool = false) { self.parked = parked }

    /// Parked (true) or let go (false): a thread waiting goes on at once when let go.
    func set(_ p: Bool) {
        cond.lock()
        parked = p
        if !p { cond.broadcast() }
        cond.unlock()
    }

    var isParked: Bool {
        cond.lock(); defer { cond.unlock() }
        return parked
    }

    /// Blocks while parked. True: it waited (it was parked); false: it went straight on.
    @discardableResult
    func wait() -> Bool {
        cond.lock(); defer { cond.unlock() }
        var waited = false
        while parked {
            waited = true
            cond.wait()
        }
        return waited
    }
}
