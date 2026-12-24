import Foundation
import Testing

@testable import NoteCraftCore

private func scratch() -> URL {
  FileManager.default.temporaryDirectory.appendingPathComponent("library-text-" + UUID().uuidString, isDirectory: true)
}
private let stamp = LibraryStamp(modified: Date(timeIntervalSinceReferenceDate: 1000), size: 10)

@Test func aWordIsFoundOnItsPageWithTheWordsAroundIt() async throws {
  let root = scratch()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = LibraryTextStore(root: root)
  let ids = [UUID(), UUID(), UUID()]
  let text = LibraryText(
    title: "Physik",
    pages: [
      .init(id: ids[0], text: "Nichts von Belang"),
      .init(id: ids[1], text: ""),
      .init(id: ids[2], text: "Die Grösse der\nStrasse   misst man in Metern, die der Zeit in Sekunden"),
    ])
  try await store.save(text, stamp: stamp, storage: "a", path: "Schule/Physik.notecraft")

  for query in ["strasse", "STRASSE", "Straße", "grosse der strasse"] {
    let hits = await store.search(try #require(LibraryQuery(query)), storage: "a")
    #expect(hits.map(\.path) == ["Schule/Physik.notecraft"], "\(query)")
    let page = try #require(hits.first?.pages.first)
    #expect(hits.first?.pages.count == 1)
    #expect(page.number == 3 && page.pageID == ids[2] && page.source == .text)
  }
  let page = try #require(await store.search(LibraryQuery("strass")!, storage: "a").first?.pages.first)
  #expect(page.before == "Die Grösse der")
  #expect(page.match == "Strasse")
  #expect(page.after == "misst man in Metern, die der Zeit in Sekunden")
  #expect(await store.search(LibraryQuery("strasse")!, storage: "b").isEmpty)
  #expect(LibraryQuery("a") == nil && LibraryQuery("  ") == nil && LibraryQuery("水") != nil)
}

@Test func aPageIsListedOnceAndADocumentIsFoundByItsTitle() async throws {
  let root = scratch()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = LibraryTextStore(root: root)
  try await store.save(
    LibraryText(title: "Budget 2027", pages: [.init(text: "leer"), .init(text: "budget budget budget"), .init(text: "Budget")]),
    stamp: stamp, storage: "a", path: "b.pdf")
  try await store.save(
    LibraryText(title: "Notes", paged: false, pages: [.init(text: "one line about the budget")]), stamp: stamp,
    storage: "a", path: "a.md")
  let hits = await store.search(LibraryQuery("budget")!, storage: "a")
  #expect(hits.count == 2)
  let pdf = try #require(hits.first { $0.path == "b.pdf" })
  #expect(pdf.titleMatches && pdf.pages.map(\.number) == [2, 3])
  let note = try #require(hits.first { $0.path == "a.md" })
  #expect(!note.titleMatches && note.pages.map(\.number) == [nil])
}

@Test func theStoreRemembersWhatItReadAndForgetsWhatIsGone() async throws {
  let root = scratch()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = LibraryTextStore(root: root)
  let text = LibraryText(title: "A", pages: [.init(text: "wort")])
  try await store.save(text, stamp: stamp, storage: "a", path: "a.md")
  try await store.save(text, stamp: stamp, storage: "a", path: "../../b.md")
  await store.finish(storage: "a")
  // Nothing outside the folder, whatever a path says.
  let files = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("a").path)
  #expect(files.count == 3)

  let again = LibraryTextStore(root: root)
  #expect(await again.stamps(storage: "a") == ["a.md": stamp, "../../b.md": stamp])
  await again.remove(storage: "a", paths: ["a.md"])
  #expect(await again.search(LibraryQuery("wort")!, storage: "a").map(\.path) == ["../../b.md"])
  // A damaged file finds nothing and does no harm.
  for file in try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("a"), includingPropertiesForKeys: nil)
  where file.pathExtension == "text" { try Data("{}\nx".utf8).write(to: file) }
  await again.searchEnded()
  #expect(await again.search(LibraryQuery("wort")!, storage: "a").isEmpty)
  await again.removeAll()
  #expect(!FileManager.default.fileExists(atPath: root.path))
}

@Test func textAndHandwritingAreOneListWithTheSureOnesFirst() throws {
  let page = UUID(), other = UUID()
  let old = Date(timeIntervalSinceReferenceDate: 0), new = Date(timeIntervalSinceReferenceDate: 100)
  let query = try #require(LibraryQuery("budget"))
  let text = [
    LibraryHit(path: "old.pdf", title: "Old", modified: old, pages: [.init(pageID: page, number: 2, source: .text)])
  ]
  let written = [
    HandwritingHit(path: "old.pdf", pageID: page, pageNumber: 2, snippet: "das Budget", sure: true),
    HandwritingHit(path: "old.pdf", pageID: other, pageNumber: 1, snippet: "ein Budget für alle", sure: true),
    HandwritingHit(path: "maybe.notecraft", pageID: other, pageNumber: 4, snippet: "Budgel", sure: false),
    HandwritingHit(path: "new.notecraft", pageID: other, pageNumber: 1, snippet: "Budget", sure: true),
  ]
  let hits = LibraryHit.merged(
    text, written: written, query: query, titles: ["new.notecraft": "New one"],
    modified: ["new.notecraft": new, "maybe.notecraft": new])
  #expect(hits.map(\.path) == ["new.notecraft", "old.pdf", "maybe.notecraft"])
  #expect(hits[0].title == "New one" && hits[2].title == "maybe")
  #expect(hits[1].pages.map(\.number) == [1, 2] && hits[1].pages.map(\.source) == [.handwriting, .text])
  #expect(hits[1].pages[0].before == "ein" && hits[1].pages[0].match == "Budget")
  #expect(hits[2].pages[0].before == "Budgel" && hits[2].pages[0].match.isEmpty)
}

@Test func theFolderIsListedWithItsSubfoldersAndWithoutHiddenFiles() async throws {
  let root = scratch()
  defer { try? FileManager.default.removeItem(at: root) }
  let sub = root.appendingPathComponent("Schule/2027", isDirectory: true)
  try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
  try FileManager.default.createDirectory(
    at: root.appendingPathComponent(".notecraft-trash"), withIntermediateDirectories: true)
  var notebook = Notebook(title: "Bio")
  notebook.pages[0].texts = [TextBox(origin: Point(50, 90), text: "Zelle"), TextBox(origin: Point(50, 50), text: "Titel")]
  try await PackageStore().save(NotebookPackage(notebook: notebook), to: sub.appendingPathComponent("Bio.notecraft"))
  try Data("hallo".utf8).write(to: root.appendingPathComponent("a.md"))
  try Data("weg".utf8).write(to: root.appendingPathComponent(".notecraft-trash/weg.md"))
  try Data("bild".utf8).write(to: root.appendingPathComponent("a.png"))

  let documents = try #require(LibraryListing.documents(in: root))
  #expect(Set(documents.map(\.path)) == ["a.md", "Schule/2027/Bio.notecraft"])
  #expect(documents.map(\.isHere) == [true, true])
  #expect(LibraryListing.documents(in: root.appendingPathComponent("missing")) == nil)

  let text = try NotebookText(manifest: Data(contentsOf: sub.appendingPathComponent("Bio.notecraft/manifest.json")))
  #expect(text.title == "Bio" && text.pages.map(\.typed) == ["Titel\nZelle"] && text.pages[0].covered == nil)
}

@Test func whatTapeHidesIsNotInTheTextOfANotebook() async throws {
  let root = scratch()
  defer { try? FileManager.default.removeItem(at: root) }
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  var notebook = Notebook(title: "Quiz")
  let secret = TextBox(origin: Point(50, 50), text: "Mitochondrium")
  notebook.pages[0].texts = [secret, TextBox(origin: Point(50, 400), text: "Kraftwerk der Zelle")]
  let box = secret.layoutBounds
  let strip = try #require(
    Stroke.tape(
      along: [Point(box.x - 10, box.y + box.height / 2), Point(box.x + box.width + 10, box.y + box.height / 2)],
      color: .ink, width: box.height + 20, pattern: .plain, straight: true))
  notebook.pages[0].strokes = [strip]
  let url = root.appendingPathComponent("Quiz.notecraft")
  try await PackageStore().save(NotebookPackage(notebook: notebook), to: url)
  let hidden = try NotebookText(manifest: Data(contentsOf: url.appendingPathComponent("manifest.json")))
  #expect(hidden.pages[0].typed == "Kraftwerk der Zelle" && hidden.pages[0].covered != nil)

  notebook.pages[0].strokes[0].tape?.revealed = true
  notebook.revision += 1
  let peeled = root.appendingPathComponent("Peeled.notecraft")
  try await PackageStore().save(NotebookPackage(notebook: notebook), to: peeled)
  let shown = try NotebookText(manifest: Data(contentsOf: peeled.appendingPathComponent("manifest.json")))
  #expect(shown.pages[0].typed.contains("Mitochondrium"))
}

// With ten pages for each document (20 MB of text) the first search took 0.34 s and the next ones 0.04 s in a
// debug build; the test makes three, which takes less time to write.
@Test func twoThousandDocumentsAreSearchedBetweenTwoLetters() async throws {
  let root = scratch()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = LibraryTextStore(root: root)
  let words = (0..<400).map { "wort\($0 * 7919 % 1000)" }
  for number in 0..<2000 {
    let pages = (0..<3).map { page in
      LibraryText.Page(text: (0..<150).map { words[(number * 31 + page * 17 + $0) % 400] }.joined(separator: " "))
    }
    try await store.save(
      LibraryText(title: "Document \(number)", pages: pages + (number == 1234 ? [.init(text: "die Nadel im Heu")] : [])),
      stamp: LibraryStamp(modified: Date(timeIntervalSinceReferenceDate: Double(number)), size: number), storage: "a",
      path: "\(number).pdf")
  }
  let query = try #require(LibraryQuery("nadel"))
  let clock = ContinuousClock()
  var hits: [LibraryHit] = []
  let first = await clock.measure { hits = await store.search(query, storage: "a") }
  #expect(hits.map(\.path) == ["1234.pdf"] && hits.first?.pages.first?.number == 4)
  // The next letters: everything is in memory.
  var best = Duration.seconds(100)
  for _ in 0..<3 { best = min(best, await clock.measure { hits = await store.search(query, storage: "a") }) }
  print("TIMING library text, 2000 documents: first \(first), next \(best)")
  #expect(best < .seconds(1))
}

@Test func aPageIsFoundByItsTitleInTheOutlineAndADamagedEntryIsLeftOut() throws {
  var notebook = Notebook(title: "Bio", pages: [Page(), Page()])
  notebook.pages[1].texts = [TextBox(origin: Point(0, 0), text: "Kapitel 2\nLicht und Farbe")]
  notebook.outline = [
    OutlineEntry(title: "Zellatmung", page: notebook.pages[0].id),
    OutlineEntry(title: "Kapitel 2", page: notebook.pages[1].id),
  ]
  let data = try NotebookPackage(notebook: notebook).manifestData()
  let text = try NotebookText(manifest: data)
  #expect(text.pages[0].typed.contains("Zellatmung"))
  #expect(text.pages[1].typed == "Kapitel 2\nLicht und Farbe", "a title that is on the page is not doubled")

  var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
  var inner = try #require(json["notebook"] as? [String: Any])
  var entries = try #require(inner["outline"] as? [Any])
  entries.append(["title": 7, "page": "nothing"])
  entries.append("text")
  inner["outline"] = entries
  json["notebook"] = inner
  let damaged = try NotebookText(manifest: JSONSerialization.data(withJSONObject: json))
  #expect(damaged.pages.count == 2 && damaged.pages[0].typed.contains("Zellatmung"))
}
