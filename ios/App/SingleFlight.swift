import Foundation

/// (improve C3) One request per key while one is on its way: a caller that asks the same while it is out joins it and
/// gets the same answer. Built exactly like `Net.Polite`'s "the same question once" (power D14 took an earlier shared
/// `Task` out because a cancelled caller kept waiting for it): each caller waits on its own continuation, so a caller that
/// is cancelled (its own `Net.within` bound ran out, its view went) throws `CancellationError` at once and no bound gets
/// longer; the work stops when nobody waits for it any more; a join after the work ended starts new work. A lock, not an
/// actor: the cancel handler runs synchronously outside any actor and must resume the waiter right there.
final class SingleFlight<Value: Sendable>: @unchecked Sendable {
    private final class Flying: @unchecked Sendable {
        var task: Task<Void, Never>?
        var callers: Set<UInt64> = []
        var waits: [UInt64: CheckedContinuation<Value, Error>] = [:]
        var result: Value?
    }

    private let lock = NSLock()
    private var flying: [String: Flying] = [:]
    private var ids: UInt64 = 0
    private var startedCount = 0

    init() {}

    /// How many times work was started (for tests).
    var started: Int { lock.lock(); defer { lock.unlock() }; return startedCount }

    /// Requests on their way now (for tests).
    var inFlight: Int { lock.lock(); defer { lock.unlock() }; return flying.count }

    /// The answer of the work for `key`: the one on its way, else `work` started now. Throws `CancellationError` at once
    /// when this caller is cancelled (the work goes on for the others, or stops when none is left).
    func run(_ key: String, work: @escaping @Sendable () async -> Value) async throws -> Value {
        let (id, f) = join(key, work: work)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Value, Error>) in
                lock.lock()
                if let r = f.result {
                    lock.unlock()
                    c.resume(returning: r)
                } else if Task.isCancelled || !f.callers.contains(id) {
                    lock.unlock()
                    c.resume(throwing: CancellationError())
                } else {
                    f.waits[id] = c
                    lock.unlock()
                }
            }
        } onCancel: {
            leave(key, id, f)
        }
    }

    private func join(_ key: String, work: @escaping @Sendable () async -> Value) -> (UInt64, Flying) {
        lock.lock()
        defer { lock.unlock() }
        ids += 1
        let id = ids
        if let f = flying[key] {
            f.callers.insert(id)
            return (id, f)
        }
        let f = Flying()
        f.callers.insert(id)
        flying[key] = f
        startedCount += 1
        f.task = Task { [weak self] in
            let r: Value = await work()
            self?.finish(key, f, r)
        }
        return (id, f)
    }

    private func finish(_ key: String, _ f: Flying, _ r: Value) {
        lock.lock()
        f.result = r
        if flying[key] === f { flying[key] = nil }
        let waiting = Array(f.waits.values)
        f.waits = [:]
        lock.unlock()
        for c in waiting { c.resume(returning: r) }
    }

    /// A caller stops waiting; once nobody waits for it, the work stops (and a new ask starts it again).
    private func leave(_ key: String, _ id: UInt64, _ f: Flying) {
        lock.lock()
        let c = f.waits.removeValue(forKey: id)
        f.callers.remove(id)
        var stop: Task<Void, Never>?
        if f.callers.isEmpty, f.result == nil {
            if flying[key] === f { flying[key] = nil }
            stop = f.task
        }
        lock.unlock()
        c?.resume(throwing: CancellationError())
        stop?.cancel()
    }
}

/// (improve C3) An NS board that didn't come (`NSStore.board`): how long NS is left alone, and whether it counts as down.
/// -1 (no answer in time, or a caller cut off at its bound or cancelled): 2 minutes, not down; anything else: 10 minutes,
/// down. As before the shared request.
enum NSBoardPause {
    static func after(status: Int) -> (pause: TimeInterval, down: Bool) {
        status == -1 ? (120, false) : (600, true)
    }
}
