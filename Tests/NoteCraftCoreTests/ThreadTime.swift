import Darwin

// The computing time the calling thread spends in `body`. A bound on it means the same on a busy machine as on an
// idle one: waiting for a core, which is what the wall clock counts there, says nothing about the code.
func threadTime(_ body: () throws -> Void) rethrows -> Duration {
  let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
  try body()
  return .nanoseconds(Int64(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start))
}
