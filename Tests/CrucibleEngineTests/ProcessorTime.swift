import Foundation

/// What the measured work gave, and how long it took, filled in by the thread that ran it.
private final class Measured<Value: Sendable>: @unchecked Sendable {
    var result: Result<(Value, Double), Error>?
}

/// What `work` gives and the processor time it takes, s, run on a thread of the highest quality of service: the scheduler keeps such a
/// thread on a performance core, so the time is what the work costs, whatever else the machine runs alongside the tests. On an
/// efficiency core, where a test thread under load can land, the same work takes about half as long again.
func processorTime<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) throws -> (value: Value, seconds: Double) {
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
