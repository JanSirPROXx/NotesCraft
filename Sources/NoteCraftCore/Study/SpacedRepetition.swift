import Foundation

// Spaced repetition for the strips of tape: SM-2, the algorithm published by Piotr Wozniak in 1987
// ("SuperMemo 2", SuperMemo World, and "Optimization of learning", 1990). It is small, well known and
// needs no trained model, so it runs on the device and is easy to check by hand:
//   EF' = max(1.3, EF + (0.1 - (5 - q) * (0.08 + (5 - q) * 0.02)))
//   interval after the first good answer is 1 day, after the second 6 days, then previous * EF.
// The four buttons map onto the quality scale of the paper: Again = 2 (wrong, but recognised once the
// answer is shown), Hard = 3, Good = 4, Easy = 5. A wrong answer starts again with a short relearning
// step, because the card is in the same sitting and should come back before the end of it.
public enum StudyAnswer: Int, CaseIterable, Codable, Sendable {
  case again, hard, good, easy

  // The SM-2 quality grade of the answer.
  public var quality: Int {
    switch self {
    case .again: 2
    case .hard: 3
    case .good: 4
    case .easy: 5
    }
  }
}

// What is known about one card. A card that was never answered has no state and is due at once.
public struct CardState: Codable, Equatable, Sendable {
  // Easiness factor, never below 1.3 (SM-2's floor).
  public var easiness: Double
  // Consecutive correct answers; a wrong one sets it back to 0.
  public var repetitions: Int
  // Days until the card comes back after the last correct answer.
  public var interval: Int
  // When the card is next due.
  public var due: Date

  public init(easiness: Double = 2.5, repetitions: Int = 0, interval: Int = 0, due: Date) {
    self.easiness = easiness
    self.repetitions = repetitions
    self.interval = interval
    self.due = due
  }

  public static let minimumEasiness = 1.3
  // The relearning step after a wrong answer, in seconds.
  public static let relearning: TimeInterval = 10 * 60
  static let day: TimeInterval = 24 * 60 * 60

  // The state after `answer`, given at `now`. The card is due again at the returned date.
  public func answered(_ answer: StudyAnswer, at now: Date) -> CardState {
    let q = Double(answer.quality)
    let factor = easiness + (0.1 - (5 - q) * (0.08 + (5 - q) * 0.02))
    var next = self
    next.easiness = max(Self.minimumEasiness, factor)
    if answer == .again {
      next.repetitions = 0
      next.interval = 1
      next.due = now.addingTimeInterval(Self.relearning)
      return next
    }
    next.repetitions = repetitions + 1
    switch next.repetitions {
    case 1: next.interval = 1
    case 2: next.interval = 6
    default: next.interval = max(1, Int((Double(interval) * next.easiness).rounded()))
    }
    next.due = now.addingTimeInterval(Double(next.interval) * Self.day)
    return next
  }

  // How long until the card comes back after `answer`, for the buttons ("10 min", "6 days").
  public static func wait(for answer: StudyAnswer, from state: CardState?, at now: Date) -> TimeInterval {
    let base = state ?? CardState(due: now)
    return base.answered(answer, at: now).due.timeIntervalSince(now)
  }

  public func isDue(at now: Date) -> Bool { due <= now }
}
