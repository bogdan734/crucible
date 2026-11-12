import Foundation

/// What the measured work gave, and how long it took, filled in by the thread that ran it.
private final class Measured<Value: Sendable>: @unchecked Sendable {
    var result: Result<(Value, Double), Error>?
}

/// What `work` gives and the least processor time it takes in `tries` runs, s, each on a thread of the highest quality of service: the
/// scheduler keeps such a thread on a performance core, so the time is what the work costs, whatever else the machine runs alongside the
/// tests. Load can only lengthen a run (an efficiency core, a shared cache, a lower clock take up to half as long again), so the least of
/// a few is the work's own cost.
func processorTime<Value: Sendable>(tries: Int = 1, _ work: @escaping @Sendable () throws -> Value) throws -> (value: Value, seconds: Double) {
    var best: (value: Value, seconds: Double)?
    for _ in 0..<tries {
        let run = try once(work)
        if best == nil || run.seconds < best!.seconds { best = run }
    }
    guard let best else { preconditionFailure("no run measured") }
    return best
}

private func once<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) throws -> (value: Value, seconds: Double) {
    let measured = Measured<Value>(), done = DispatchSemaphore(value: 0)
    let thread = Thread {
        let started = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        measured.result = Result { (try work(), Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - started) / 1e9) }
        done.signal()
    }
    thread.qualityOfService = QualityOfService.userInteractive
    thread.start()
    done.wait()
    guard let result = measured.result else { preconditionFailure("the measured thread ended without a result") }
    let (value, seconds) = try result.get()
    return (value, seconds)
}
