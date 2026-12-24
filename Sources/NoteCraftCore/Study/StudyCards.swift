import Foundation

// A card is a strip of tape. Its question is what the strip covers, so every strip is a card, whether it is
// peeled back or not: peeling by hand is reading, not an answer, and never changes the schedule. The card
// keeps the id of its stroke, so a strip that is moved, recoloured or resized stays the same card.
public struct StudyCard: Identifiable, Equatable, Sendable {
  public var id: UUID { strokeID }
  public let notebookID: UUID
  public let pageID: UUID
  // Zero-based, in the order of the notebook: the order of the study queue for cards due at the same time.
  public let pageIndex: Int
  public let strokeID: UUID

  public init(notebookID: UUID, pageID: UUID, pageIndex: Int, strokeID: UUID) {
    self.notebookID = notebookID
    self.pageID = pageID
    self.pageIndex = pageIndex
    self.strokeID = strokeID
  }
}

// The cards of one notebook as they are kept on this device: the strips it had, and the state of every card
// that was answered. A card without a state has never been answered and is due. Nothing here is written into
// the notebook, so an older build, autosave and iCloud never see it.
public struct StudyRecord: Codable, Equatable, Sendable {
  // Names the file of the record. Two documents can have the same notebook id (a copy made in the Files app
  // keeps it), so a record is found by its path first and the id only for a document that was moved.
  public var key: UUID
  // The id of the storage folder the document was in when it was last seen (nil for older records).
  public var storage: String?
  public var notebookID: UUID
  // Where the notebook is in the storage folder, for opening it from the study queue.
  public var path: String
  public var title: String
  // The strips in the notebook's order when it was last seen.
  public var strips: [UUID]
  // State of answered cards. Kept for strips that are gone too, so an undone deletion keeps its schedule.
  public var states: [UUID: CardState]

  public init(
    notebookID: UUID, path: String, title: String, strips: [UUID] = [], states: [UUID: CardState] = [:],
    key: UUID = UUID(), storage: String? = nil
  ) {
    self.key = key
    self.storage = storage
    self.notebookID = notebookID
    self.path = path
    self.title = title
    self.strips = strips
    self.states = states
  }

  public func state(of strokeID: UUID) -> CardState? { states[strokeID] }

  // Takes the strips of the notebook as they are now. Returns true when the record changed.
  @discardableResult
  public mutating func update(path: String, title: String, cards: [StudyCard]) -> Bool {
    let ids = cards.map(\.strokeID)
    let before = self
    self.path = path
    self.title = title
    strips = ids
    return self != before
  }

  // Cards of the notebook that are due at `now`, in the notebook's order for the same moment.
  public func due(at now: Date) -> [UUID] {
    strips
      .filter { states[$0]?.isDue(at: now) ?? true }
      .sorted { (states[$0]?.due ?? .distantPast) < (states[$1]?.due ?? .distantPast) }
  }

  public func dueCount(at now: Date) -> Int { due(at: now).count }

  // Records the answer to a card at `now`. The card must be one of the strips of this record.
  public mutating func answer(
    _ answer: StudyAnswer, card strokeID: UUID, at now: Date, calendar: Calendar = .current
  ) {
    states[strokeID] = (states[strokeID] ?? CardState(due: now)).answered(
      answer, at: now, calendar: calendar)
  }
}

public enum StudyDeck {
  // Every strip of the notebook, page by page, as cards.
  public static func cards(in notebook: Notebook) -> [StudyCard] {
    notebook.pages.enumerated().flatMap { index, page in
      page.strokes.filter(\.isTape).map {
        StudyCard(notebookID: notebook.id, pageID: page.id, pageIndex: index, strokeID: $0.id)
      }
    }
  }

  // Cards of a notebook that are due, in the order they are asked in.
  public static func queue(
    _ record: StudyRecord, cards: [StudyCard], at now: Date
  ) -> [StudyCard] {
    let byID = Dictionary(cards.map { ($0.strokeID, $0) }, uniquingKeysWith: { first, _ in first })
    return record.due(at: now).compactMap { byID[$0] }
  }
}
