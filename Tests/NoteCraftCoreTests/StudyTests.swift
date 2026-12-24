import Foundation
import Testing

@testable import NoteCraftCore

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let day: TimeInterval = 86_400
private let utc: Calendar = {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = TimeZone(identifier: "UTC")!
  return calendar
}()

extension Calendar {
  fileprivate func with(timeZone: String) -> Calendar {
    var calendar = self
    calendar.timeZone = TimeZone(identifier: timeZone)!
    return calendar
  }
}

private func strip(at x: Double) -> Stroke {
  Stroke.tape(
    along: [Point(x, 100), Point(x + 60, 100)], color: .yellow, width: 24, pattern: .stripes,
    straight: true)!
}

// One page per entry; each entry lists the strips of that page.
private func notebook(strips: [[Int]]) -> Notebook {
  var pages = [Page]()
  for xs in strips {
    var page = Page()
    page.strokes = xs.map { strip(at: Double($0)) }
    pages.append(page)
  }
  // Ink is never a card.
  pages[0].strokes.append(Stroke(samples: [Sample(point: Point(1, 1)), Sample(point: Point(9, 9))]))
  return Notebook(title: "Test", pages: pages)
}

@Suite("Spaced repetition (SM-2)")
struct SpacedRepetitionTests {
  @Test("The first good answer is due in two days, from the morning of it, the second in six")
  func firstIntervals() {
    let first = CardState(due: now).answered(.good, at: now, calendar: utc)
    #expect(first.repetitions == 1)
    #expect(first.interval == 2)
    // 2027-01-15 08:00 UTC is answered; two days later the day starts at 04:00 UTC.
    #expect(first.due == utc.date(from: DateComponents(year: 2027, month: 1, day: 17, hour: 4))!)
    let second = first.answered(.good, at: now, calendar: utc)
    #expect(second.interval == 6)
    #expect(second.repetitions == 2)
  }

  @Test("Later intervals grow by the easiness factor, as SM-2 publishes them")
  func growth() {
    var state = CardState(due: now)
    for _ in 0..<2 { state = state.answered(.good, at: now) }
    let third = state.answered(.good, at: now)
    // 6 days * 2.5 = 15 days.
    #expect(third.interval == 15)
    #expect(abs(third.easiness - 2.5) < 1e-9)
  }

  @Test("Easiness follows the published formula for each grade")
  func easiness() {
    let start = CardState(due: now)
    #expect(abs(start.answered(.easy, at: now).easiness - 2.6) < 1e-9)
    #expect(abs(start.answered(.good, at: now).easiness - 2.5) < 1e-9)
    #expect(abs(start.answered(.hard, at: now).easiness - 2.36) < 1e-9)
    // A wrong answer leaves the easiness alone, as SM-2 has it.
    #expect(abs(start.answered(.again, at: now).easiness - 2.5) < 1e-9)
  }

  @Test("Easiness never falls below 1.3")
  func floor() {
    var state = CardState(due: now)
    for _ in 0..<50 { state = state.answered(.hard, at: now) }
    #expect(state.easiness == CardState.minimumEasiness)
    for _ in 0..<50 { state = state.answered(.again, at: now) }
    #expect(state.easiness == CardState.minimumEasiness)
  }

  @Test("A wrong answer comes back in ten minutes and starts the count again")
  func again() {
    var state = CardState(due: now)
    for _ in 0..<3 { state = state.answered(.good, at: now) }
    let lapsed = state.answered(.again, at: now)
    #expect(lapsed.repetitions == 0)
    #expect(lapsed.due == now.addingTimeInterval(CardState.relearning))
    #expect(!lapsed.isDue(at: now))
    #expect(lapsed.isDue(at: now.addingTimeInterval(CardState.relearning)))
    #expect(CardState.wait(for: .again, from: state, at: now) == CardState.relearning)
  }

  @Test("The buttons of a first answer are 1, 2 and 4 days, spread by us")
  func firstSpread() {
    let good = CardState(due: now).answered(.good, at: now, calendar: utc)
    let easy = CardState(due: now).answered(.easy, at: now, calendar: utc)
    let hard = CardState(due: now).answered(.hard, at: now, calendar: utc)
    #expect(hard.interval == 1)
    #expect(good.interval == 2)
    #expect(easy.interval == 4)
  }

  @Test("From the second answer on, Hard, Good and Easy are three different days, in order")
  func spreadStaysOrdered() {
    let second = [StudyAnswer.hard, .good, .easy].map {
      CardState.days(for: $0, repetitions: 1, previous: 6, easiness: 2.5)
    }
    #expect(second == [3, 6, 8])
    // Small intervals with a low easiness must still stay ordered.
    for previous in 1...40 {
      for easiness in [1.3, 1.5, 2.5] {
        let h = CardState.days(for: .hard, repetitions: 5, previous: previous, easiness: easiness)
        let g = CardState.days(for: .good, repetitions: 5, previous: previous, easiness: easiness)
        let e = CardState.days(for: .easy, repetitions: 5, previous: previous, easiness: easiness)
        #expect(h < g && g < e, "previous \(previous), easiness \(easiness)")
      }
    }
  }

  @Test("A card answered in the evening is due in the morning of the day it is due")
  func dueByDay() {
    let berlin = Calendar(identifier: .gregorian).with(timeZone: "Europe/Berlin")
    // 20:00 local on 2026-12-24.
    let evening = berlin.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 20))!
    let state = CardState(due: evening).answered(.good, at: evening, calendar: berlin)
    // Good on a new card is two days: the morning of the 26th.
    let morning = berlin.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 4))!
    #expect(state.due == morning)
    // Relearning stays a time of the clock.
    let again = CardState(due: evening).answered(.again, at: evening, calendar: berlin)
    #expect(again.due == evening.addingTimeInterval(CardState.relearning))
  }

  @Test("The buttons show the time until the card is due")
  func wait() {
    #expect(CardState.wait(for: .again, from: nil, at: now) == CardState.relearning)
  }

  @Test("Each answer is recorded on the card of its strip only")
  func record() {
    let nb = notebook(strips: [[0, 1], [0]])
    let cards = StudyDeck.cards(in: nb)
    var record = StudyRecord(notebookID: nb.id, path: "a/b.notecraft", title: "B")
    let changed = record.update(path: "a/b.notecraft", title: "B", cards: cards)
    let again = record.update(path: "a/b.notecraft", title: "B", cards: cards)
    #expect(changed)
    #expect(!again)
    #expect(record.dueCount(at: now) == 3)
    record.answer(.good, card: cards[0].strokeID, at: now)
    #expect(record.dueCount(at: now) == 2)
    #expect(record.state(of: cards[0].strokeID)?.interval == 2)
    #expect(record.state(of: cards[1].strokeID) == nil)
  }

  @Test("Cards come back in order of their due date, and not before")
  func queue() {
    let nb = notebook(strips: [[0, 1, 2]])
    let cards = StudyDeck.cards(in: nb)
    var record = StudyRecord(notebookID: nb.id, path: "x", title: "x")
    record.update(path: "x", title: "x", cards: cards)
    record.answer(.good, card: cards[0].strokeID, at: now)
    record.answer(.again, card: cards[1].strokeID, at: now)
    let queue = StudyDeck.queue(record, cards: cards, at: now)
    // Never answered is due at once; the card answered "good" is due tomorrow and is not asked yet.
    #expect(queue.map(\.strokeID) == [cards[2].strokeID])
    let later = StudyDeck.queue(record, cards: cards, at: now.addingTimeInterval(CardState.relearning))
    #expect(later.map(\.strokeID) == [cards[2].strokeID, cards[1].strokeID])
  }

  @Test("Cards are the strips of every page, in order; ink is not a card")
  func cards() {
    let nb = notebook(strips: [[0, 1], [], [0]])
    let cards = StudyDeck.cards(in: nb)
    #expect(cards.count == 3)
    #expect(cards.map(\.pageIndex) == [0, 0, 2])
    #expect(cards.allSatisfy { $0.notebookID == nb.id })
  }

  @Test("A record keeps the state of its cards through a save and a load")
  func codable() throws {
    let nb = notebook(strips: [[0]])
    let cards = StudyDeck.cards(in: nb)
    var record = StudyRecord(notebookID: nb.id, path: "p", title: "t")
    record.update(path: "p", title: "t", cards: cards)
    record.answer(.hard, card: cards[0].strokeID, at: now)
    let data = try JSONEncoder().encode(record)
    let back = try JSONDecoder().decode(StudyRecord.self, from: data)
    #expect(back == record)
  }
}

@Suite("Study sitting")
struct StudySittingTests {
  private func cards(_ count: Int) -> [StudyCard] {
    (0..<count).map { StudyCard(notebookID: UUID(), pageID: UUID(), pageIndex: $0, strokeID: UUID()) }
  }

  @Test("Cards are asked in turn and the sitting ends with the last one")
  func inTurn() {
    let deck = cards(3)
    var sitting = StudySitting(queue: deck)
    var asked: [UUID] = []
    while let card = sitting.current {
      asked.append(card.strokeID)
      sitting.next(again: false)
    }
    #expect(asked == deck.map(\.strokeID))
    #expect(sitting.finished)
    #expect(sitting.remaining == 0)
    #expect(sitting.reviewed == 3)
  }

  @Test("A card answered Again comes back in the same sitting, after a few cards")
  func relearning() {
    let deck = cards(2)
    var sitting = StudySitting(queue: deck)
    sitting.next(again: true)
    #expect(sitting.current?.strokeID == deck[1].strokeID)
    sitting.next(again: false)
    // Nothing else is left, so the card comes back at the end.
    #expect(sitting.current?.strokeID == deck[0].strokeID)
    #expect(sitting.remaining == 1)
    sitting.next(again: false)
    #expect(sitting.finished)
    #expect(sitting.reviewed == 3)
  }

  @Test("A card that is missed again keeps coming back until it is answered")
  func repeatedly() {
    let deck = cards(10)
    var sitting = StudySitting(queue: deck)
    for _ in 0..<5 { sitting.next(again: true) }
    // Five cards came back once each; all ten are still there, and the sitting is not over.
    #expect(sitting.queue.count == 15)
    #expect(Set(sitting.queue.map(\.strokeID)).count == 10)
    #expect(sitting.reviewed == 5)
    #expect(!sitting.finished)
  }
}

// Numbers no answer leads to (a damaged file) are brought into range: the card can be answered.
@Test func aCardWithAbsurdNumbersCanBeAnswered() {
  let now = Date(timeIntervalSince1970: 1_790_000_000)
  for card in [
    CardState(easiness: 1e300, repetitions: .max, interval: .max, due: now),
    CardState(easiness: -5, repetitions: .min, interval: .min, due: now),
  ] {
    for answer in StudyAnswer.allCases {
      let next = card.answered(answer, at: now)
      #expect(next.due > now && next.interval >= 0 && next.interval <= 36_500)
      #expect(next.answered(.easy, at: next.due).due > next.due)
    }
  }
}
