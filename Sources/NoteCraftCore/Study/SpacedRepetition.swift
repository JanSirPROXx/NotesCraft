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
  // The relearning step after a wrong answer, in seconds. It is a time of the clock, not a day.
  public static let relearning: TimeInterval = 10 * 60
  static let day: TimeInterval = 24 * 60 * 60
  // A day of study begins at this hour, not at midnight: a card learned in the evening is due in the
  // morning of the day it is due, not at the evening of it.
  static let dayStartHour: TimeInterval = 4 * 60 * 60

  // The state after `answer`, given at `now`. A wrong answer leaves the easiness alone (SM-2 starts the
  // repetitions again without changing the E-Factor); a right one changes it by the published formula.
  public func answered(_ answer: StudyAnswer, at now: Date, calendar: Calendar = .current) -> CardState {
    var next = sane
    if answer == .again {
      next.repetitions = 0
      next.interval = 1
      next.due = now.addingTimeInterval(Self.relearning)
      return next
    }
    let q = Double(answer.quality)
    let known = next
    next.easiness = max(Self.minimumEasiness, known.easiness + (0.1 - (5 - q) * (0.08 + (5 - q) * 0.02)))
    let days = min(
      Self.longest,
      Self.days(for: answer, repetitions: known.repetitions, previous: known.interval, easiness: next.easiness))
    next.repetitions = known.repetitions + 1
    next.interval = days
    next.due = Self.dueDate(afterDays: days, from: now, calendar: calendar)
    return next
  }

  // A hundred years. Numbers beyond what answers can lead to come from a damaged file; they are brought back into
  // range, so that the card can be answered.
  static let longest = 36_500
  private var sane: CardState {
    var state = self
    state.easiness = easiness.isFinite ? min(max(easiness, Self.minimumEasiness), 100) : 2.5
    state.repetitions = min(max(repetitions, 0), 100_000)
    state.interval = min(max(interval, 0), Self.longest)
    return state
  }

  // Days until the card comes back after a right answer. SM-2 gives 1 day, then 6, then previous * EF for
  // every answer, so Hard, Good and Easy would all be the same day for the first answers. The spread below
  // is ours, not the paper's: the first answers are 1, 2 and 4 days, then 3, 6 and 8, and from the third
  // answer on Hard = max(previous + 1, previous * 1.2), Good = previous * EF, Easy = previous * EF * 1.3,
  // each at least one day longer than the one before it.
  static func days(for answer: StudyAnswer, repetitions: Int, previous: Int, easiness: Double) -> Int {
    if repetitions == 0 {
      switch answer {
      case .hard: return 1
      case .good: return 2
      default: return 4
      }
    }
    if repetitions == 1 {
      switch answer {
      case .hard: return 3
      case .good: return 6
      default: return 8
      }
    }
    let hard = max(previous + 1, Int((Double(previous) * 1.2).rounded()))
    if answer == .hard { return hard }
    let good = max(Int((Double(previous) * easiness).rounded()), hard + 1)
    if answer == .good { return good }
    return max(Int((Double(previous) * easiness * 1.3).rounded()), good + 1)
  }

  // The start of the day, at 04:00 local time, that `days` later the card comes back: the card is due from
  // then on, so it is found in the morning and not at the minute it was answered.
  static func dueDate(afterDays days: Int, from now: Date, calendar: Calendar) -> Date {
    let target = now.addingTimeInterval(Double(days) * day)
    let shifted = target.addingTimeInterval(-dayStartHour)
    return calendar.startOfDay(for: shifted).addingTimeInterval(dayStartHour)
  }

  // How long until the card comes back after `answer`, for the buttons ("10 min", "6 days").
  public static func wait(
    for answer: StudyAnswer, from state: CardState?, at now: Date, calendar: Calendar = .current
  ) -> TimeInterval {
    let base = state ?? CardState(due: now)
    return base.answered(answer, at: now, calendar: calendar).due.timeIntervalSince(now)
  }

  public func isDue(at now: Date) -> Bool { due <= now }
}
