import Foundation
import os

// Whether somebody is writing right now, readable from any thread. Saving a notebook (the whole
// manifest is encoded again) and above all re-exporting a lecture PDF around the ink on it take
// seconds of CPU. Run while the pen is on the paper they compete with the main thread for the very
// frames that show the ink, which is felt as a short freeze and a stroke that starts late. The
// background work asks here and waits for a pause in the writing; it never waits for ever, so a
// notebook that is written on without a break is still saved.
final class InkActivity: Sendable {
  static let shared = InkActivity()

  private struct State {
    var down = false
    var downSince: ContinuousClock.Instant?
    var lastEnd: ContinuousClock.Instant?
  }
  private let state = OSAllocatedUnfairLock(initialState: State())
  // A pen that was lifted always reports it. This only keeps one that never did (its view left
  // the screen mid-stroke) from holding the saves back.
  private static let longestStroke = Duration.seconds(30)

  func began() {
    state.withLock {
      $0.down = true
      $0.downSince = .now
    }
  }
  func ended() {
    state.withLock {
      $0.down = false
      $0.lastEnd = .now
    }
  }
  // A stroke is being written, or one ended less than `grace` ago (the next one of a word follows
  // within that).
  func isBusy(grace: Duration) -> Bool {
    state.withLock {
      let now = ContinuousClock.now
      if $0.down, let since = $0.downSince, now - since < Self.longestStroke { return true }
      if let end = $0.lastEnd, now - end < grace { return true }
      return false
    }
  }
  // Returns once the pen has been up for `grace`, or after `maxWait` whatever it does.
  func idle(grace: Duration = .seconds(1), maxWait: Duration = .seconds(10)) async {
    let deadline = ContinuousClock.now.advanced(by: maxWait)
    while isBusy(grace: grace), ContinuousClock.now < deadline, !Task.isCancelled {
      try? await Task.sleep(for: .milliseconds(100))
    }
  }
  // The same for a thread that is already doing background work (the PDF export between pages).
  func waitUntilIdle(grace: Duration, maxWait: Duration) {
    let deadline = ContinuousClock.now.advanced(by: maxWait)
    while isBusy(grace: grace), ContinuousClock.now < deadline {
      Thread.sleep(forTimeInterval: 0.03)
    }
  }
}
