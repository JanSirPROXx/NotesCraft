import Foundation
import Testing

@testable import NoteCraft

// The buttons of a card name the time that was meant, also when a moment has passed since it was worked out.
@Test func tenMinutesAreNotShownAsNine() {
  let now = Date(timeIntervalSince1970: 1_790_000_000)
  func label(_ seconds: Double) -> String { StudyTiming.label(until: now.addingTimeInterval(seconds), now: now) }
  #expect(label(599.2) == label(600))
  #expect(label(600).contains("10"))
  #expect(label(3599) == label(3600), "an hour, not 60 minutes")
  #expect(label(5).contains("1") && label(-30).contains("1"), "never zero or less")
  #expect(StudyTiming.phrase(for: now.addingTimeInterval(599.2), now: now).contains("10"))
}
