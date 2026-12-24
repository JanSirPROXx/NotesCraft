import CoreGraphics
import Foundation
import ImageIO
import NoteCraftCore
import Observation

// The model of the study screen: which cards are asked, what each one shows, and what an answer does. A card is
// a strip of tape (`StudyCard`). The question is the page around the strip with every strip covered, the answer
// is the same picture with that one strip peeled back. Both are drawn off the main actor when the card comes up,
// so a page with many strokes does not hold up the screen. One sitting can cover several documents: each card
// carries the key of its record (`StudyCard.notebookID` holds the record key), which is unique per document even
// when two documents share a notebook id.
@MainActor @Observable final class StudySession {
  // Both pictures of one card. A CGImage is immutable once made, so handing it across is safe.
  struct Picture: @unchecked Sendable {
    let covered: CGImage
    let revealed: CGImage
  }

  // One document of the sitting: its record and the notebook as it was when the study started.
  struct Document: Sendable {
    var record: StudyRecord
    let pages: [Page]
    let assets: [String: Data]
  }

  @ObservationIgnored private var documents: [UUID: Document] = [:]
  @ObservationIgnored private let store: StudyStore
  @ObservationIgnored private var generation = 0
  // The saves of the answers, one after the other, so the newest record is the one that stays.
  @ObservationIgnored private var saving: Task<Void, Never>?

  let cramming: Bool
  private(set) var sitting: StudySitting
  private(set) var revealed = false
  private(set) var picture: Picture?
  private(set) var pictureFailed = false
  // Set when a record could not be written: the progress of this sitting is not kept then.
  private(set) var saveFailed = false
  // Answered cards by grade (not while cramming).
  private(set) var answers: [StudyAnswer: Int] = [:]

  var queue: [StudyCard] { sitting.queue }
  var reviewed: Int { sitting.reviewed }
  var remaining: Int { sitting.remaining }
  var finished: Bool { sitting.finished }
  var current: StudyCard? { sitting.current }
  // Whether any document of the sitting has strips at all (for the empty state).
  var hasStrips: Bool { documents.values.contains { !$0.record.strips.isEmpty } }

  private init(
    documents: [UUID: Document], store: StudyStore, sitting: StudySitting, cramming: Bool
  ) {
    self.documents = documents
    self.store = store
    self.sitting = sitting
    self.cramming = cramming
  }

  // A study of one notebook (open, or read from the storage folder): its record is found by path, its strips
  // take the record, and the sitting is what is due now, or every card when cramming. Cramming does not change
  // the schedule.
  static func make(
    _ source: StudySource, cramming: Bool, store: StudyStore, now: Date = Date()
  ) async -> StudySession {
    let notebook = source.notebook
    var record =
      await store.resolve(
        notebookID: notebook.id, path: source.path, storage: source.storage, isGone: source.isGone)
      ?? StudyRecord(notebookID: notebook.id, path: source.path, title: notebook.title, storage: source.storage)
    let cards = cards(notebook, key: record.key)
    var failed = false
    let previous = record
    record.storage = source.storage
    let changed = record.update(path: source.path, title: notebook.title, cards: cards)
    if changed || record != previous {
      do { try await store.save(record) } catch { failed = true }
    }
    let queue = cramming ? cards : StudyDeck.queue(record, cards: cards, at: now)
    let documents = [
      record.key: Document(record: record, pages: notebook.pages, assets: source.assets)
    ]
    let session = StudySession(
      documents: documents, store: store, sitting: StudySitting(queue: queue), cramming: cramming)
    session.saveFailed = failed
    session.loadPicture()
    return session
  }

  // The due cards of every document that has a record on this device, read one after the other from the
  // storage folder `root`. A document that is missing or cannot be read (for example not downloaded from iCloud
  // Drive) is skipped without an error; its record stays as it is.
  static func makeAll(
    root: URL, packages: PackageStore, store: StudyStore, storage: String?, cramming: Bool,
    now: Date = Date()
  ) async -> StudySession {
    var documents: [UUID: Document] = [:]
    var queue: [StudyCard] = []
    for var record in await store.allRecords(storage: storage) {
      // A trashed document is not studied; a document whose record has no cards due is not read.
      guard !StudyPath.isTrashed(record.path) else { continue }
      guard cramming || record.dueCount(at: now) > 0 else { continue }
      guard let package = try? await packages.read(from: root.appendingPathComponent(record.path))
      else { continue }
      let notebook = package.notebook
      let cards = cards(notebook, key: record.key)
      if record.update(path: record.path, title: notebook.title, cards: cards) {
        try? await store.save(record)
      }
      record.storage = storage
      let due = cramming ? cards : StudyDeck.queue(record, cards: cards, at: now)
      guard !due.isEmpty else { continue }
      documents[record.key] = Document(record: record, pages: notebook.pages, assets: package.assets)
      queue += due
    }
    let session = StudySession(
      documents: documents, store: store, sitting: StudySitting(queue: queue), cramming: cramming)
    session.loadPicture()
    return session
  }

  // A sitting with nothing in it (a document that could not be read): it shows the empty state.
  static func empty(store: StudyStore) -> StudySession {
    StudySession(documents: [:], store: store, sitting: StudySitting(queue: []), cramming: false)
  }

  // Every strip of the notebook as a card whose notebook id is the record key.
  static func cards(_ notebook: Notebook, key: UUID) -> [StudyCard] {
    StudyDeck.cards(in: notebook).map {
      StudyCard(notebookID: key, pageID: $0.pageID, pageIndex: $0.pageIndex, strokeID: $0.strokeID)
    }
  }

  // The record that holds the current card.
  private var currentRecord: StudyRecord? {
    current.flatMap { documents[$0.notebookID]?.record }
  }

  // The earliest time a card of the sitting's documents is due again, after `now`; nil when none is waiting.
  func nextDue(after now: Date = Date()) -> Date? {
    documents.values.flatMap { document in
      document.record.strips.compactMap { document.record.state(of: $0)?.due }
    }
    .filter { $0 > now }.min()
  }

  // When the card comes back after `answer`, if it is answered now (the text on a button).
  func due(for answer: StudyAnswer, now: Date = Date()) -> Date {
    let state = current.flatMap { card in currentRecord?.state(of: card.strokeID) }
    return (state ?? CardState(due: now)).answered(answer, at: now).due
  }

  func reveal() {
    guard current != nil, !revealed else { return }
    revealed = true
  }

  // Records a grade (not while cramming) and goes on. "Again" puts the card back into this sitting.
  func answer(_ grade: StudyAnswer, at now: Date = Date()) {
    guard revealed, let card = current else { return }
    if !cramming, var document = documents[card.notebookID] {
      answers[grade, default: 0] += 1
      document.record.answer(grade, card: card.strokeID, at: now)
      documents[card.notebookID] = document
      save(document.record)
    }
    sitting.next(again: grade == .again && !cramming)
    revealed = false
    loadPicture()
  }

  // Cramming: the card is only looked at, so it goes on without a grade.
  func skipGrading() {
    guard revealed, current != nil else { return }
    sitting.next(again: false)
    revealed = false
    loadPicture()
  }

  // Each save waits for the one before it, so the newest snapshot is written last. A failure is shown once it
  // is known, because the progress is lost otherwise.
  private func save(_ record: StudyRecord) {
    let store = store
    let previous = saving
    saving = Task { [weak self] in
      await previous?.value
      do {
        try await store.save(record)
        StudyIndex.shared.refresh()
      } catch {
        self?.saveFailed = true
      }
    }
  }

  func loadPicture() {
    picture = nil
    pictureFailed = false
    generation += 1
    guard let card = current, let document = documents[card.notebookID],
      document.pages.indices.contains(card.pageIndex)
    else { return }
    let page = document.pages[card.pageIndex]
    let assets = document.assets
    let ticket = generation
    Task {
      let made = await Task.detached(priority: .userInitiated) {
        StudySession.render(page: page, strip: card.strokeID, assets: assets)
      }.value
      guard ticket == generation else { return }
      picture = made
      pictureFailed = made == nil
    }
  }

  // The question and the answer of a card, drawn from the page around its strip, at the size it is shown: three
  // pixels to the point, so a picture of up to about 760 points stays sharp. Every strip is covered except the
  // one asked about when it is revealed. Across, the whole page is shown when it is not very wide, otherwise a
  // window around the strip. Up and down, the strip plus `margin` on each side, but at least `minimumHeight`.
  nonisolated static func render(page: Page, strip: UUID, assets: [String: Data]) -> Picture? {
    guard let stroke = page.strokes.first(where: { $0.id == strip }), stroke.isTape else { return nil }
    var covered = page
    covered.setTapes(revealed: false)
    var answered = covered
    if let index = answered.strokes.firstIndex(where: { $0.id == strip }) {
      answered.strokes[index].tape?.revealed = true
    }
    let size = page.dimensions
    guard size.x > 0, size.y > 0 else { return nil }
    let box = stroke.bounds
    let middleX = box.x + box.width / 2
    let width = min(size.x, maxWidth)
    let left = min(max(0, middleX - width / 2), size.x - width)
    let height = max(minimumHeight, box.height + 2 * margin)
    let middleY = box.y + box.height / 2
    let top = min(max(0, middleY - height / 2), max(0, size.y - height))
    let bounds = Rect(x: left, y: top, width: width, height: min(height, size.y))
    guard let questionData = try? PageRenderer.screenshot(covered, assets: assets, bounds: bounds, scale: scale),
      let answerData = try? PageRenderer.screenshot(answered, assets: assets, bounds: bounds, scale: scale),
      let question = decode(questionData), let answer = decode(answerData)
    else { return nil }
    return Picture(covered: question, revealed: answer)
  }

  // Points of page around the strip above and below it.
  nonisolated static let margin = 60.0
  // The least height of a picture, in points of the page, and the widest one.
  nonisolated static let minimumHeight = 220.0
  nonisolated static let maxWidth = 900.0
  // Pixels per point of the page.
  nonisolated static let scale = 3.0

  nonisolated private static func decode(_ data: Data) -> CGImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(source, 0, nil)
  }
}

// What a study starts from: a notebook as it is (open, or read from the storage folder), its pictures and its
// place in the storage folder, which is where its record is found by the library.
struct StudySource: Sendable {
  let notebook: Notebook
  let assets: [String: Data]
  let path: String
  // The id of the storage folder of the document.
  let storage: String?
  // Whether a record is of a document that is gone (see `StudyStore.resolve`).
  let isGone: @Sendable (StudyRecord) -> Bool

  // Whether a record is gone: in this storage, when no file is at its path; in another storage, when that storage
  // is not among `storages` any more (removed; added again it has a new id). Trashed records are never gone.
  static func gone(root: URL?, storage: String?, storages: Set<String>) -> @Sendable (StudyRecord) -> Bool {
    { record in
      if StudyPath.isTrashed(record.path) { return false }
      if record.storage == storage {
        guard let root else { return false }
        return !FileManager.default.fileExists(atPath: root.appendingPathComponent(record.path).path)
      }
      return !(record.storage.map { storages.contains($0) } ?? false)
    }
  }
}

// The study records of this device, and the number of due cards per document for the library's badges. The
// counts are read from the store off the main actor; nothing opens a notebook to count it.
@MainActor @Observable final class StudyIndex {
  static let shared = StudyIndex(store: StudyStore(root: defaultRoot))

  private static var defaultRoot: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("NotesCraft/Study", isDirectory: true)
  }

  @ObservationIgnored let store: StudyStore
  private(set) var dueByPath: [String: Int] = [:]
  // The storage folder the library shows; its records are the ones counted and studied.
  @ObservationIgnored private(set) var storage: String?
  // The number of due cards in all documents, for the library's "Study" entry.
  var dueTotal: Int { dueByPath.values.reduce(0, +) }

  init(store: StudyStore) { self.store = store }

  func dueCount(for path: String) -> Int { dueByPath[path] ?? 0 }

  func refresh() {
    let store = store
    let storage = storage
    Task { dueByPath = await store.dueCounts(at: Date(), storage: storage) }
  }

  // Shows the counts of one storage folder (the one the library is in now).
  func select(storage: String?) {
    self.storage = storage
    refresh()
  }
}
