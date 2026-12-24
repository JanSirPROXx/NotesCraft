import Foundation
import NoteCraftCore
import Testing
import os

@testable import NoteCraft

// Reads a stroke of n samples as the n-th word, so a test writes a word by drawing a stroke. A word that
// ends in "?" was not read with certainty.
private final class PretendReader: HandwritingRecognizing {
  let words: [String]
  let version: String
  struct State {
    var started = 0
    var read = 0
    var cancelled = 0
    var holds = false
    var fails = false
  }
  let state = OSAllocatedUnfairLock(initialState: State())
  var count: Int { state.withLock { $0.read } }

  init(_ words: [String], version: String = "1") {
    self.words = words
    self.version = version
  }
  func read(_ strokes: [Stroke]) async throws -> [[HandwrittenWord]] {
    #expect(pthread_main_np() == 0, "the main thread is for the pen")
    state.withLock { $0.started += 1 }
    do {
      while state.withLock({ $0.holds }) { try await Task.sleep(for: .milliseconds(5)) }
      try Task.checkCancellation()
    } catch {
      state.withLock { $0.cancelled += 1 }
      throw error
    }
    if state.withLock({ $0.fails }) { throw PackageError.invalidPackage }
    state.withLock { $0.read += 1 }
    return strokes.map {
      let word = words[$0.samples.count]
      return [
        HandwrittenWord(
          text: word.hasSuffix("?") ? String(word.dropLast()) : word, bounds: $0.bounds,
          sure: !word.hasSuffix("?"))
      ]
    }
  }
}

private let vocabulary = ["", "", "Budget", "Garantie", "Termin?", "Protokoll"]
private func ink(_ word: String, at y: Double = 100) -> Stroke {
  Stroke(samples: (0..<vocabulary.firstIndex(of: word)!).map { Sample(point: Point(50 + Double($0) * 10, y)) })
}

@MainActor private final class Desk {
  let folder: URL
  let indexFolder: URL
  let vault: VaultController
  let reader: PretendReader
  let pen = InkActivity()

  init(reader: PretendReader = PretendReader(vocabulary), in folder: URL? = nil) async throws {
    let base = folder ?? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    self.folder = base.appendingPathComponent("notes")
    indexFolder = base.appendingPathComponent("index")
    try FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
    self.reader = reader
    // The same preferences for the same folder: the storage keeps its ID over a restart.
    vault = VaultController(preferences: try #require(UserDefaults(suiteName: "desk-" + base.lastPathComponent)))
    vault.inkActivity = InkActivity()
    vault.handwriting = HandwritingIndex(
      store: HandwritingStore(root: indexFolder), recognizer: reader, pen: pen,
      timing: .init(pause: .zero, pauseWhenSearching: .zero, rest: .zero, rests: false))
    await vault.choose(self.folder)
  }
  var index: HandwritingIndex { vault.handwriting! }
  func notebook(_ title: String, _ pages: [[Stroke]]) async throws -> VaultSession {
    var package = NotebookPackage(notebook: Notebook(title: title, pages: pages.map {
      var page = Page()
      page.strokes = $0
      return page
    }))
    package.notebook.revision = 1
    await vault.create(from: package)
    return try #require(vault.active)
  }
  func draw(_ session: VaultSession, _ change: (inout [Page]) -> Void) {
    change(&session.document.package.notebook.pages)
    session.document.package.notebook.revision += 1
    vault.changed(session)
  }
  func find(_ query: String, in session: VaultSession) -> [DocumentSearchResult] {
    DocumentSearch.find(session.document.package, query: query, handwriting: index.pages(of: session))
  }
  func library(_ query: String) async -> [HandwritingHit] {
    await index.search(library: query, storage: vault.activeStorageID?.uuidString, documents: vault.root)
  }
  // Every page is read and written down.
  func settled(_ session: VaultSession) async throws {
    try await eventually { index.progress[session.id]?.waiting == 0 }
    let read = index.pages(of: session)
    guard let storage = vault.activeStorageID?.uuidString, !read.isEmpty else { return }
    try await eventually {
      let record = await index.store.record(storage: storage, path: session.url.lastPathComponent)
      return record?.pages.compactMap(\.reading).map(\.ink).sorted() == read.values.map(\.page.reading.ink).sorted()
    }
  }
  func close() {
    try? FileManager.default.removeItem(at: folder.deletingLastPathComponent())
    UserDefaults().removePersistentDomain(forName: "desk-" + folder.deletingLastPathComponent().lastPathComponent)
  }
}

@MainActor @Test func aWordIsFoundOnItsPageAndMarkedWhereItIsWritten() async throws {
  let desk = try await Desk()
  defer { desk.close() }
  let session = try await desk.notebook("Notes", [[], [ink("Budget"), ink("Garantie", at: 300)], [ink("Termin?")]])
  try await desk.settled(session)
  let result = try #require(desk.find("garantie", in: session).first)
  #expect(result.pageNumber == 2 && result.source == .handwriting)
  let mark = try #require(result.highlights.first)
  #expect(result.highlights.count == 1 && mark.contains(Point(60, 300)) && !mark.contains(Point(60, 100)))
  #expect(desk.find("termin", in: session).map(\.source) == [.possible], "it was not read with certainty")
  #expect(desk.find("vertrag", in: session).isEmpty)
  #expect(desk.reader.count == 2, "an empty page is not read")
}

@MainActor @Test func typedTextComesFirstAndAPossibleReadingNeverMarksItsPage() async throws {
  let desk = try await Desk()
  defer { desk.close() }
  let session = try await desk.notebook("Notes", [[ink("Termin?")], [ink("Termin?")], [ink("Budget")]])
  desk.draw(session) {
    $0[1].texts = [TextBox(origin: Point(20, 500), text: "Termin am Montag")]
    $0[2].texts = [TextBox(origin: Point(20, 500), text: "Budget 2027")]
  }
  try await desk.settled(session)
  let results = desk.find("termin", in: session)
  #expect(results.map(\.pageNumber) == [2, 1] && results.map(\.source) == [.text, .possible])
  #expect(results.first?.highlights.count == 1, "only the text box: the ink is a guess")
  #expect(desk.find("budget", in: session).first?.highlights.count == 2, "typed and written on one page")
}

@MainActor @Test func onlyAChangedPageIsReadAgainAndWhatIsGoneIsNotFound() async throws {
  let desk = try await Desk()
  defer { desk.close() }
  let session = try await desk.notebook("Notes", [[ink("Budget")], [ink("Garantie")]])
  try await desk.settled(session)
  #expect(desk.reader.count == 2)

  desk.reader.state.withLock { $0.holds = true }
  desk.draw(session) { $0[0].strokes = [ink("Protokoll")] }
  #expect(desk.find("budget", in: session).isEmpty, "erased: not found even before the page is read again")
  #expect(desk.find("garantie", in: session).count == 1)
  desk.reader.state.withLock { $0.holds = false }
  try await eventually { desk.find("protokoll", in: session).count == 1 }
  #expect(desk.reader.count == 3, "the other page was left alone")

  // A color says nothing new, and the page is still found.
  desk.draw(session) { $0[0].strokes[0].color = .red }
  try await eventually { desk.find("protokoll", in: session).count == 1 }
  #expect(desk.reader.count == 3)
  // A page that is moved or added does not make the others new.
  desk.draw(session) { $0.swapAt(0, 1); $0.insert(Page(), at: 0) }
  try await eventually { desk.find("protokoll", in: session).first?.pageNumber == 3 }
  #expect(desk.reader.count == 3)
}

@MainActor @Test func thePenStopsAReadingAndItIsMadeWhenThePenIsUp() async throws {
  let desk = try await Desk()
  defer { desk.close() }
  desk.pen.began()
  desk.reader.state.withLock { $0.holds = true }
  let session = try await desk.notebook("Notes", [[ink("Budget")]])
  for _ in 0..<5 { try await Task.sleep(for: .milliseconds(20)) }
  #expect(desk.index.progress[session.id] == nil, "nothing is even looked at while the pen is down")

  desk.pen.ended()
  try await eventually { desk.index.progress[session.id]?.waiting == 1 }
  // The reading is under way (it holds). Pen down: it is given up.
  try await eventually { desk.reader.state.withLock { $0.started } > 0 }
  desk.pen.began()
  try await eventually { desk.reader.state.withLock { $0.cancelled } > 0 }
  #expect(desk.reader.count == 0)
  desk.reader.state.withLock { $0.holds = false }
  desk.pen.ended()
  try await desk.settled(session)
  #expect(desk.find("budget", in: session).count == 1)
}

@MainActor @Test func aPageThatCannotBeReadIsCountedAndNotTriedForEver() async throws {
  let desk = try await Desk()
  defer { desk.close() }
  desk.reader.state.withLock { $0.fails = true }
  let session = try await desk.notebook("Notes", [[ink("Budget")]])
  try await eventually { desk.index.progress[session.id] == .init(waiting: 0, failed: 1) }
  desk.reader.state.withLock { $0.fails = false }
  desk.draw(session) { $0[0].bookmarked = true }
  try await Task.sleep(for: .milliseconds(100))
  #expect(desk.find("budget", in: session).isEmpty, "the same ink is not tried again")
  desk.draw(session) { $0[0].strokes.append(ink("Garantie", at: 300)) }
  try await eventually { desk.find("budget", in: session).count == 1 }
  #expect(desk.index.progress[session.id] == .init())
}

@MainActor @Test func theIndexIsKeptOverARestartAndMadeAgainWhenItIsGone() async throws {
  let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  let desk = try await Desk(in: base)
  defer { desk.close() }
  let session = try await desk.notebook("Notes", [[ink("Budget")]])
  try await desk.settled(session)
  await desk.vault.closeTab(session.id)
  #expect(desk.vault.sessions.isEmpty)

  func reopened(_ reader: PretendReader) async throws -> (Desk, VaultSession) {
    let desk = try await Desk(reader: reader, in: base)
    let entry = try #require(desk.vault.entries.first)
    await desk.vault.open(entry)
    let session = try #require(desk.vault.active)
    try await desk.settled(session)
    return (desk, session)
  }
  let (second, kept) = try await reopened(PretendReader(vocabulary))
  #expect(second.find("budget", in: kept).count == 1 && second.reader.count == 0, "nothing had to be read")
  await second.vault.closeTab(kept.id)

  let (third, newer) = try await reopened(PretendReader(vocabulary, version: "2"))
  #expect(third.find("budget", in: newer).count == 1 && third.reader.count == 1, "a better reader reads again")
  await third.vault.closeTab(newer.id)

  try FileManager.default.removeItem(at: desk.indexFolder)
  let (fourth, rebuilt) = try await reopened(PretendReader(vocabulary, version: "2"))
  #expect(fourth.find("budget", in: rebuilt).count == 1 && fourth.reader.count == 1)
  // Nothing of it is in the notebook: the package holds what it held before.
  let files = try FileManager.default.subpathsOfDirectory(atPath: desk.folder.path)
  #expect(files.allSatisfy { !$0.contains("andwriting") })
}

@MainActor @Test func aHitInTheLibraryFollowsItsDocumentAndOpensThePage() async throws {
  let desk = try await Desk()
  defer { desk.close() }
  let session = try await desk.notebook("Notes", [[], [], [ink("Budget")]])
  try await desk.settled(session)
  await desk.vault.closeTab(session.id)
  #expect(await desk.library("budget").map(\.pageNumber) == [3])

  let entry = try #require(desk.vault.entries.first)
  await desk.vault.rename(entry, to: "Meetings")
  #expect(await desk.library("budget").map(\.title) == ["Meetings"])
  let renamed = try #require(desk.vault.entries.first)
  await desk.vault.duplicate(renamed)
  #expect(await desk.library("budget").count == 2)

  let hits = await desk.vault.search(library: "budget")
  let hit = try #require(hits.first)
  #expect(hit.pages.map(\.source) == [.handwriting] && hit.pages.first?.match == "Budget")
  await desk.vault.open(hit, at: hit.pages.first, query: "budget")
  let opened = try #require(desk.vault.active)
  #expect(opened.currentPageIndex == 2 && opened.searchRequest == "budget" && !desk.vault.showLibrary)

  // What was read of a deleted document is deleted, also when it is open.
  for entry in desk.vault.entries { await desk.vault.trash(entry) }
  #expect(desk.vault.entries.isEmpty)
  #expect(await desk.library("budget").isEmpty)
  let left = try FileManager.default.subpathsOfDirectory(atPath: desk.indexFolder.path)
  #expect(!left.contains { $0.hasSuffix(".json") })
  await desk.vault.open(hit, at: hit.pages.first, query: "budget")
  #expect(desk.vault.error != nil, "it says that the document is gone")
}

@MainActor @Test func switchedOffNothingIsReadAndWhatWasReadIsDeleted() async throws {
  let desk = try await Desk()
  defer { desk.close() }
  let session = try await desk.notebook("Notes", [[ink("Budget")]])
  try await desk.settled(session)
  await desk.vault.findHandwriting(false)
  #expect(desk.find("budget", in: session).isEmpty)
  #expect(!FileManager.default.fileExists(atPath: desk.indexFolder.path))
  desk.draw(session) { $0[0].strokes.append(ink("Garantie", at: 300)) }
  try await Task.sleep(for: .milliseconds(100))
  #expect(desk.reader.count == 1)
  await desk.vault.findHandwriting(true)
  try await eventually { desk.find("garantie", in: session).count == 1 }
}

// MARK: Vision

@Test func handwritingIsReadWhereItIsWritten() async throws {
  wakePDFKit()
  var writer = HandwritingWriter(font: "BradleyHandITCTT-Bold", size: 22, strength: 0.3, seed: 3)
  writer.write("Die Werkstatt in Bern bekommt neue Maschinen", baseline: 120)
  writer.write("Laura writes the contract before Monday", baseline: 300)
  let reader = VisionHandwriting(preferred: ["fr-CH", "xx-XX"])
  #expect(reader.languages == ["fr-FR", "de-DE", "en-US"])
  // Colored, and under a highlighter: neither may matter.
  var strokes = writer.strokes
  for i in strokes.indices { strokes[i].color = .yellow }
  var marker = Stroke(samples: [Sample(point: Point(40, 112)), Sample(point: Point(560, 112))], width: 24, tool: .highlighter)
  marker.color = .yellow
  let lines = try await reader.read(strokes + [marker])
  let page = SearchablePage(PageReading(ink: "", reader: "", lines: lines))
  for word in ["Werkstatt", "Maschinen", "contract", "Monday"] {
    let place = try #require(writer.words.first { $0.text == word }).bounds
    let query = try #require(HandwritingQuery(word))
    let match = try #require(page.matches(query).first, "\(word): \(lines)")
    let mark = try #require(match.words.first)
    #expect(mark.contains(Point(place.x + place.width / 2, place.y + place.height / 2)), "\(word)")
    #expect(mark.width < place.width * 1.6 && mark.height < place.height * 2.5, "only the word: \(mark) \(place)")
  }
  let absent = try #require(HandwritingQuery("Garantie"))
  #expect(page.matches(absent).isEmpty)
}

@Test func aReadingStopsWhenItIsCancelled() async throws {
  wakePDFKit()
  var writer = HandwritingWriter(font: "BradleyHandITCTT-Bold", size: 19, strength: 0.3)
  writer.write(Array(repeating: "Die Werkstatt in Bern bekommt neue Maschinen", count: 8).joined(separator: " "), baseline: 60)
  let strokes = writer.strokes
  let reading = Task { try await VisionHandwriting().read(strokes) }
  reading.cancel()
  await #expect(throws: CancellationError.self) { try await reading.value }
}

@Test func anEndlessWhiteboardIsReadInPiecesThatOverlap() {
  func dot(_ x: Double, _ y: Double) -> Stroke { Stroke(samples: [Sample(point: Point(x, y))]) }
  #expect(VisionHandwriting.areas(of: []).isEmpty)
  #expect(VisionHandwriting.areas(of: [dot(0, 0), dot(595, 842)]).count == 1, "a page is one picture")
  let areas = VisionHandwriting.areas(of: [dot(-900, -100), dot(2100, 1700)])
  #expect(areas.count == 8)
  for area in areas {
    #expect(area.picture.width <= VisionHandwriting.tile + 2 * VisionHandwriting.overlap)
  }
  // Every place belongs to exactly one piece, so no word is found twice or lost at an edge.
  for x in stride(from: -890.0, to: 2090, by: 97) {
    for y in stride(from: -90.0, to: 1690, by: 89) {
      #expect(areas.filter { $0.owns(Rect(x: x, y: y, width: 0, height: 0)) }.count == 1)
    }
  }
}
