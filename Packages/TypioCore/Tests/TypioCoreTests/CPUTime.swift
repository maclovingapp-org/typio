import Darwin

/// Measures the CPU time the current thread spends running `body`.
///
/// Speed tests use this rather than a wall clock: when every suite runs in
/// parallel on a busy Mac, wall time mostly measures waiting for a core,
/// while thread CPU time measures what the code actually costs.
func threadCPUTime(_ body: () -> Void) -> Duration {
    func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) }
    let start = now()
    body()
    return .nanoseconds(Int64(now() - start))
}
