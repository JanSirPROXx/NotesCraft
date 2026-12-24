import Foundation
import NoteCraftCore
import PDFKit
import Testing

@testable import NoteCraft

@MainActor private final class Shelf {
  let folder: URL
  let base: URL
  let vault: VaultController

  init() async throws {
    wakePDFKit()
    base = FileManager.default.temporaryDirectory.appendingPathComponent("shelf-" + UUID().uuidString)
    folder = base.appendingPathComponent("notes")
    try FileManager.default.createDirectory(at: folder.appendingPathComponent("Schule"), withIntermediateDirectories: true)
    vault = VaultController(preferences: try #require(UserDefaults(suiteName: base.lastPathComponent)))
    vault.inkActivity = InkActivity()
    vault.library = LibraryIndex(
      store: LibraryTextStore(root: base.appendingPathComponent("text")), pen: InkActivity(), pause: .zero)
  }
  var index: LibraryIndex { vault.library! }
  func start() async throws {
    await vault.choose(folder)
    try await settled()
  }
  func settled() async throws {
    vault.lookThroughLibrary()
    try await eventually { !self.index.isRunning }
  }
  func paths(_ query: String) async -> [String] { await vault.search(library: query).map(\.path) }
  func close() {
    try? FileManager.default.removeItem(at: base)
    UserDefaults().removePersistentDomain(forName: base.lastPathComponent)
  }
}

// A PDF with one line of text on each page.
private func pdf(_ lines: [String]) throws -> Data {
  let data = NSMutableData()
  var box = CGRect(x: 0, y: 0, width: 595, height: 842)
  let consumer = try #require(CGDataConsumer(data: data))
  let context = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
  for line in lines {
    context.beginPDFPage(nil)
    context.textPosition = CGPoint(x: 72, y: 700)
    let text = NSAttributedString(
      string: line, attributes: [.init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 24, nil)])
    CTLineDraw(CTLineCreateWithAttributedString(text), context)
    context.endPDFPage()
  }
  context.closePDF()
  return data as Data
}

@MainActor @Test func documentsThatWereNeverOpenedAreFoundByTheirText() async throws {
  let shelf = try await Shelf()
  defer { shelf.close() }
  try pdf(["Erste Seite", "Die Photosynthese der Pflanzen"]).write(to: shelf.folder.appendingPathComponent("Schule/Bio.pdf"))
  try Data("# Einkauf\n\nHafermilch und Brot".utf8).write(to: shelf.folder.appendingPathComponent("Liste.md"))
  var notebook = Notebook(title: "Reise nach Lissabon")
  notebook.pages.append(Page())
  notebook.pages[1].texts = [TextBox(origin: Point(50, 50), text: "Flug um neun Uhr")]
  try await PackageStore().save(
    NotebookPackage(notebook: notebook), to: shelf.folder.appendingPathComponent("Reise.notecraft"))
  try await shelf.start()
  #expect(shelf.index.progress == .init(done: 3, total: 3))

  let bio = try #require(await shelf.vault.search(library: "photosynth").first)
  #expect(bio.path == "Schule/Bio.pdf" && bio.pages.map(\.number) == [2])
  #expect(bio.pages.first?.before == "Die" && bio.pages.first?.match == "Photosynthese")
  #expect(await shelf.paths("hafermilch") == ["Liste.md"])
  #expect(await shelf.paths("flug um") == ["Reise.notecraft"])
  #expect(await shelf.vault.search(library: "lissabon").first?.titleMatches == true)

  // The hit opens its document on its page, with the same search.
  await shelf.vault.open(bio, at: bio.pages.first, query: "photosynth")
  let session = try #require(shelf.vault.active)
  #expect(session.url.lastPathComponent == "Bio.pdf" && session.currentPageIndex == 1)
  #expect(session.searchRequest == "photosynth")
}

@MainActor @Test func theLibraryFollowsWhatHappensInTheFolder() async throws {
  let shelf = try await Shelf()
  defer { shelf.close() }
  let file = shelf.folder.appendingPathComponent("a.md")
  try Data("Kirsche".utf8).write(to: file)
  try await shelf.start()
  #expect(await shelf.paths("kirsche") == ["a.md"])
  let saves = shelf.index.saves
  try await shelf.settled()
  #expect(shelf.index.saves == saves, "a second look reads nothing again")

  // Moved, changed and deleted by another app.
  let moved = shelf.folder.appendingPathComponent("Schule/b.md")
  try FileManager.default.moveItem(at: file, to: moved)
  try await shelf.settled()
  #expect(await shelf.paths("kirsche") == ["Schule/b.md"])
  try Data("Apfel und Birne".utf8).write(to: moved)
  try await shelf.settled()
  #expect(await shelf.paths("kirsche").isEmpty)
  #expect(await shelf.paths("birne") == ["Schule/b.md"])
  try FileManager.default.removeItem(at: moved)
  try await shelf.settled()
  #expect(await shelf.paths("birne").isEmpty)

  try Data("Kirsche".utf8).write(to: file)
  try await shelf.settled()
  await shelf.vault.searchDocuments(false)
  #expect(await shelf.paths("kirsche").isEmpty)
  #expect(!FileManager.default.fileExists(atPath: shelf.base.appendingPathComponent("text").path), "off means deleted")
  await shelf.vault.searchDocuments(true)
  try await shelf.settled()
  #expect(await shelf.paths("kirsche") == ["a.md"])
}

@MainActor @Test func aDamagedDocumentIsReportedAndDoesNotHoldUpTheOthers() async throws {
  let shelf = try await Shelf()
  defer { shelf.close() }
  try Data("no pdf".utf8).write(to: shelf.folder.appendingPathComponent("broken.pdf"))
  let package = shelf.folder.appendingPathComponent("broken.notecraft")
  try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
  try Data("{}".utf8).write(to: package.appendingPathComponent("manifest.json"))
  try Data("Kirsche".utf8).write(to: shelf.folder.appendingPathComponent("a.md"))
  try await shelf.start()
  #expect(shelf.index.progress.unread == 2 && shelf.index.progress.total == 3)
  #expect(await shelf.paths("kirsche") == ["a.md"])
  try await shelf.settled()
  #expect(shelf.index.progress.unread == 2, "they are not tried again until they change")
}

@MainActor @Test func aStripOfTapeOnAPDFHidesItsWordsFromTheLibrary() async throws {
  let shelf = try await Shelf()
  defer { shelf.close() }
  let data = try pdf(["Mitochondrium", "Ribosom"])
  var notebook = Notebook(title: "Zelle", pages: [Page(), Page()])
  for index in 0..<2 {
    notebook.pages[index].backgroundPDF = "zelle.pdf"
    notebook.pages[index].backgroundPage = index
    notebook.pages[index].backgroundSize = Point(595, 842)
  }
  let strip = try #require(
    Stroke.tape(
      along: [Point(40, 134), Point(400, 134)], color: .ink, width: 60, pattern: .plain, straight: true))
  notebook.pages[0].strokes = [strip]
  try await PackageStore().save(
    NotebookPackage(notebook: notebook, assets: ["zelle.pdf": data]),
    to: shelf.folder.appendingPathComponent("Zelle.notecraft"))
  try await shelf.start()
  #expect(await shelf.paths("mitochondrium").isEmpty)
  #expect(await shelf.vault.search(library: "ribosom").first?.pages.map(\.number) == [2])
}

@MainActor @Test func anotherStorageFolderIsReadWhenItIsOpenedInTheMiddleOfAPass() async throws {
  let shelf = try await Shelf()
  defer { shelf.close() }
  for number in 0..<40 { try Data("Kirsche".utf8).write(to: shelf.folder.appendingPathComponent("\(number).md")) }
  let other = shelf.base.appendingPathComponent("other")
  try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
  try Data("Birne".utf8).write(to: other.appendingPathComponent("b.md"))
  await shelf.vault.choose(shelf.folder)
  try await eventually { shelf.index.progress.done > 0 }
  await shelf.vault.choose(other)
  try await eventually { !shelf.index.isRunning }
  #expect(shelf.index.progress == .init(done: 1, total: 1))
  #expect(await shelf.paths("birne") == ["b.md"])
  #expect(await shelf.paths("kirsche").isEmpty, "another storage folder is not searched")
}
