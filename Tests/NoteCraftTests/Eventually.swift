import Foundation

// Waits until something that runs on the main actor has happened. All tests share that actor, and a
// heavy one keeps it for longer than any sensible time limit: a limit on the clock alone then runs out
// before the awaited work has had a single turn. So the wait gives up only after the time *and* after
// enough turns on the actor, each of which is one for the other work as well. The time is long because
// only a failure ever takes it.
@MainActor func eventually(_ condition: () async -> Bool) async throws {
  let deadline = ContinuousClock.now.advanced(by: .seconds(60))
  var turns = 0
  while !(await condition()), ContinuousClock.now < deadline || turns < 60 {
    try await Task.sleep(for: .milliseconds(30))
    turns += 1
  }
}
