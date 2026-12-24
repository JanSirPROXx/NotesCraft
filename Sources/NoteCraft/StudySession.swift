import CoreGraphics
import Foundation
import ImageIO
import NoteCraftCore
import Observation

// The model of the study screen: which cards are asked, what each one shows, and what an answer does. A card is
// a strip of tape (`StudyCard`). The question is the page around the strip with every strip covered, the answer
// is the same picture with that one strip peeled back. Both are drawn off the main actor when the card comes up,
// so a page with many strokes does not hold up the screen.
@MainActor @Observable final class StudySession {
  // Both pictures of one card. A CGImage is immutable once made, so handing it across is safe.
  struct Picture: @unchecked Sendable {
    let covered: CGImage
    let revealed: CGImage
  }

  // The notebook as it was when the study started (its strips are the cards).
  @ObservationIgnored private let pages: [Page]
  @ObservationIgnored private let assets: [String: Data]
  @ObservationIgnored private let store: StudyStore
  @ObservationIgnored private var generation = 0

  let cramming: Bool
  let queue: [StudyCard]
  private(set) var record: StudyRecord
  private(set) var position = 0
  private(set) var revealed = false
  private(set) var picture: Picture?
  private(set) var pictureFailed = false
  // Answered cards by grade. Cards that were gone through while cramming are counted in `reviewed` only.
  private(set) var answers: [StudyAnswer: Int] = [:]
  private(set) var reviewed = 0

  private init(
    pages: [Page], assets: [String: Data], store: StudyStore, record: StudyRecord, queue: [StudyCard],
    cramming: Bool
  ) {
    self.pages = pages
    self.assets = assets
    self.store = store
    self.record = record
    self.queue = queue
    self.cramming = cramming
  }

  // Reads the record of the notebook, takes its strips and makes the queue: what is due now, or every card
  // when cramming. Cramming does not change the schedule.
  static func make(
    _ source: StudySource, cramming: Bool, store: StudyStore, now: Date = Date()
  ) async -> StudySession {
    let notebook = source.notebook
    let cards = StudyDeck.cards(in: notebook)
    var record =
      await store.resolve(notebookID: notebook.id, path: source.path, exists: source.exists)
      ?? StudyRecord(notebookID: notebook.id, path: source.path, title: notebook.title)
    if record.update(path: source.path, title: notebook.title, cards: cards) {
      try? await store.save(record)
    }
    let queue = cramming ? cards : StudyDeck.queue(record, cards: cards, at: now)
    let session = StudySession(
      pages: notebook.pages, assets: source.assets, store: store, record: record, queue: queue,
      cramming: cramming)
    session.loadPicture()
    return session
  }

  var current: StudyCard? { position < queue.count ? queue[position] : nil }
  var finished: Bool { !queue.isEmpty && position >= queue.count }

  // The earliest time a card of this notebook is due again, after `now`; nil when none is waiting.
  func nextDue(after now: Date = Date()) -> Date? {
    record.strips.compactMap { record.state(of: $0)?.due }.filter { $0 > now }.min()
  }

  // How long until the card comes back after `answer` if it is answered now (the text on a button).
  func wait(for answer: StudyAnswer, now: Date = Date()) -> TimeInterval {
    CardState.wait(for: answer, from: current.flatMap { record.state(of: $0.strokeID) }, at: now)
  }

  func reveal() {
    guard current != nil, !revealed else { return }
    revealed = true
  }

  // Records a grade (not while cramming) and goes on to the next card.
  func answer(_ grade: StudyAnswer, at now: Date = Date()) {
    guard revealed, let card = current else { return }
    reviewed += 1
    if !cramming {
      answers[grade, default: 0] += 1
      record.answer(grade, card: card.strokeID, at: now)
      let snapshot = record
      let store = store
      Task {
        try? await store.save(snapshot)
        StudyIndex.shared.refresh()
      }
    }
    advance()
  }

  // Cramming: the card is only looked at, so it goes on without a grade.
  func skipGrading() {
    guard revealed, current != nil else { return }
    reviewed += 1
    advance()
  }

  // Moves on to the next card and starts drawing it. The picture is drawn off the main actor; a card that is
  // left before it is ready is not shown.
  func advance() {
    position += 1
    revealed = false
    loadPicture()
  }

  func loadPicture() {
    picture = nil
    pictureFailed = false
    generation += 1
    guard let card = current, let page = pages.indices.contains(card.pageIndex) ? pages[card.pageIndex] : nil
    else { return }
    let assets = assets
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

  // The question and the answer of a card, drawn from the page around its strip. Every strip is covered
  // except the one asked about when it is revealed. The band is the full width of the page, so the line above
  // and below stay readable.
  nonisolated static func render(page: Page, strip: UUID, assets: [String: Data]) -> Picture? {
    guard let stroke = page.strokes.first(where: { $0.id == strip }), stroke.isTape else { return nil }
    var covered = page
    covered.setTapes(revealed: false)
    var answered = covered
    if let index = answered.strokes.firstIndex(where: { $0.id == strip }) {
      answered.strokes[index].tape?.revealed = true
    }
    let size = page.dimensions
    let middle = stroke.bounds.y + stroke.bounds.height / 2
    let top = max(0, middle - band)
    let bottom = min(size.y, middle + band)
    guard bottom > top, size.x > 0 else { return nil }
    let bounds = Rect(x: 0, y: top, width: size.x, height: bottom - top)
    guard let questionData = try? PageRenderer.screenshot(covered, assets: assets, bounds: bounds),
      let answerData = try? PageRenderer.screenshot(answered, assets: assets, bounds: bounds),
      let question = decode(questionData), let answer = decode(answerData)
    else { return nil }
    return Picture(covered: question, revealed: answer)
  }

  // Half the height of the picture, in points of the page.
  nonisolated static let band = 110.0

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
  // Whether a document is still at a path of the storage folder (see `StudyStore.resolve`).
  let exists: @Sendable (String) -> Bool

  // Checks paths in the storage folder `root`; without a folder nothing is taken over.
  static func inFolder(_ root: URL?) -> @Sendable (String) -> Bool {
    guard let root else { return { _ in true } }
    return { path in FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path) }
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

  init(store: StudyStore) { self.store = store }

  func dueCount(for path: String) -> Int { dueByPath[path] ?? 0 }

  func refresh() {
    let store = store
    Task { dueByPath = await store.dueCounts(at: Date()) }
  }
}
