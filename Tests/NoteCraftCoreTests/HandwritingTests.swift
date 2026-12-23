import Foundation
import Testing

@testable import NoteCraftCore

private func word(_ text: String, _ x: Double = 0, sure: Bool = true) -> HandwrittenWord {
  HandwrittenWord(text: text, bounds: Rect(x: x, y: 10, width: 40, height: 12), sure: sure)
}
private func page(_ lines: [HandwrittenWord]...) -> SearchablePage {
  SearchablePage(PageReading(ink: "ink", reader: "test", lines: lines))
}
private func find(_ query: String, in page: SearchablePage) throws -> [HandwritingMatch] {
  page.matches(try #require(HandwritingQuery(query)))
}
private func line(_ x: Double, _ y: Double, count: Int = 5, width: Double = 2) -> Stroke {
  Stroke(samples: (0..<count).map { Sample(point: Point(x + Double($0) * 3, y)) }, width: width)
}

@Test func aWordIsFoundWithoutCaseAccentsAndPunctuation() throws {
  let notes = page([word("Die", 0), word("Prüfung,", 50), word("dauert", 100)], [word("Strasse", 0)])
  for query in ["prüfung", "PRUFUNG", "Prüf", " prüfung ", "(Prüfung)"] {
    let match = try #require(try find(query, in: notes).first, "\(query)")
    #expect(match.words == [Rect(x: 50, y: 10, width: 40, height: 12)])
    #expect(match.sure)
    #expect(match.snippet == "Die Prüfung, dauert")
  }
  #expect(try find("Straße", in: notes).count == 1, "ß is written ss in Switzerland")
  #expect(try find("Garantie", in: notes).isEmpty)
}

@Test func severalWordsAreFoundTogetherAndMarkedOneByOne() throws {
  let notes = page([word("neue", 0), word("Maschinen", 50), word("im", 100), word("neue", 150)])
  #expect(try find("neue masch", in: notes).map(\.words.count) == [2])
  #expect(try find("neue", in: notes).map(\.words.first?.x) == [0, 150])
  #expect(HandwritingQuery("a") == nil, "one letter is on every page")
  #expect(HandwritingQuery(" . ") == nil)
}

@Test func whatWasNotReadWithCertaintyIsOnlyAPossibleMatch() throws {
  let notes = page([
    word("Termin", 0), word("Kellor", 50, sure: false), word("xq", 100, sure: false), word("neun", 150),
  ])
  let unsure = try #require(try find("kellor", in: notes).first)
  #expect(!unsure.sure)
  #expect(unsure.snippet == "Termin Kellor … neun", "the other unsure word is not shown")
  #expect(try find("termin", in: notes).first?.snippet == "Termin … neun")
  // A sure word next to an unsure one does not make the pair sure.
  #expect(try find("termin kellor", in: notes).map(\.sure) == [false])
}

@Test func nearlyTheWordIsPossibleAndNeverSure() throws {
  let notes = page([word("Vorsfand"), word("Geh", 50), word("äuse", 100), word("das", 150), word("Hans", 200)])
  #expect(try find("Vorstand", in: notes).map(\.sure) == [false])
  let split = try #require(try find("Gehäuse", in: notes).first)
  #expect(!split.sure && split.words.count == 2, "a gap in the writing cut the word in two")
  #expect(try find("dass", in: notes).isEmpty, "short words are other words, not misread ones")
  #expect(try find("Haus", in: notes).isEmpty)
}

@Test func oneLetterApart() {
  func apart(_ a: String, _ b: String) -> Bool { SearchablePage.oneLetterApart(Array(a.utf8), Array(b.utf8)) }
  #expect(apart("vorstand", "vorsfand") && apart("vorstand", "vorstan") && apart("orstand", "vorstand"))
  #expect(apart("aab", "ab") && apart("ab", "aab"))
  #expect(!apart("vorstand", "vorstand") && !apart("vorstand", "vursfand") && !apart("ab", "abcd"))
  #expect(!apart("abc", "acb"))
}

@Test func theFingerprintFollowsTheInkAndNothingElse() {
  let ink = [line(10, 10), line(10, 40)]
  let print = Handwriting.fingerprint(ink)
  var painted = ink
  painted[0].color = .red
  painted[1].width = 5
  #expect(Handwriting.fingerprint(painted) == print, "a color does not change what it says")
  var moved = ink
  moved[1].samples[0].point.x += 0.5
  #expect(Handwriting.fingerprint(moved) != print)
  #expect(Handwriting.fingerprint([ink[0]]) != print)
  #expect(Handwriting.fingerprint(ink + [line(0, 0)]) != print)

  var marker = line(0, 0)
  marker.tool = .highlighter
  var tape = line(0, 0)
  tape.tape = Tape(pattern: .plain, revealed: false)
  var filled = line(0, 0)
  filled.fillColor = .red
  #expect(Handwriting.fingerprint(ink + [marker, tape, filled]) == print, "none of these is writing")
  #expect(Handwriting.fingerprint([marker, tape]).isEmpty)
  #expect(Handwriting.fingerprint([]).isEmpty)
}

private func folder() throws -> URL {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  return url
}
private func record(_ text: String, sure: Bool = true) -> HandwritingRecord {
  HandwritingRecord(pages: [
    .init(id: UUID(), reading: nil),
    .init(id: UUID(), reading: PageReading(ink: "1", reader: "test", lines: [[word(text, sure: sure)]])),
  ])
}

@Test func recordsAreKeptMovedCopiedAndRemovedLikeTheirDocuments() async throws {
  let root = try folder()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = HandwritingStore(root: root)
  let notes = record("Sitzung")
  try await store.save(notes, storage: "s", path: "Work/Notes.notecraft")
  #expect(await store.record(storage: "s", path: "Work/Notes.notecraft") == notes)
  #expect(await store.record(storage: "other", path: "Work/Notes.notecraft") == nil)

  await store.relocate(storage: "s", from: "Work/Notes.notecraft", to: "Work/Copy.notecraft", copy: true)
  await store.relocate(storage: "s", from: "Work", to: "Archive/Work")
  #expect(await store.record(storage: "s", path: "Work/Notes.notecraft") == nil)
  #expect(await store.record(storage: "s", path: "Archive/Work/Notes.notecraft") == notes)
  #expect(await store.record(storage: "s", path: "Archive/Work/Copy.notecraft") == notes)

  await store.remove(storage: "s", path: "Archive/Work/Copy.notecraft")
  #expect(await store.record(storage: "s", path: "Archive/Work/Copy.notecraft") == nil)
  await store.remove(storage: "s", path: "Archive")
  #expect(await store.record(storage: "s", path: "Archive/Work/Notes.notecraft") == nil)
}

@Test func aDamagedRecordOrAPathOutOfTheFolderIsNothing() async throws {
  let root = try folder()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = HandwritingStore(root: root.appendingPathComponent("index"))
  try await store.save(record("Sitzung"), storage: "s", path: "Notes.notecraft")
  try Data("{".utf8).write(to: root.appendingPathComponent("index/s/Notes.notecraft.json"))
  #expect(await store.record(storage: "s", path: "Notes.notecraft") == nil)
  try await store.save(record("Sitzung"), storage: "s", path: "../../out")
  #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("out.json").path))
}

@Test func theLibraryIsSearchedPageByPageWithSureHitsFirst() async throws {
  let root = try folder(), documents = try folder()
  defer {
    try? FileManager.default.removeItem(at: root)
    try? FileManager.default.removeItem(at: documents)
  }
  let store = HandwritingStore(root: root)
  for (name, record) in [("A.notecraft", record("Budget", sure: false)), ("B.notecraft", record("Budget")), ("Gone.notecraft", record("Budget"))] {
    try await store.save(record, storage: "s", path: name)
    if name != "Gone.notecraft" { try Data().write(to: documents.appendingPathComponent(name)) }
  }
  let query = try #require(HandwritingQuery("budget"))
  let hits = await store.search(query, storage: "s", documents: documents)
  #expect(hits.map(\.title) == ["B", "A"], "the sure one first, and none in a document that is gone")
  #expect(hits.map(\.sure) == [true, false])
  #expect(hits.map(\.pageNumber) == [2, 2])
  // A record saved again is searched as it is now.
  try await store.save(record("Garantie"), storage: "s", path: "B.notecraft")
  #expect(await store.search(query, storage: "s", documents: documents).map(\.title) == ["A"])

  await store.prune(storage: "s", documents: documents)
  #expect(await store.record(storage: "s", path: "Gone.notecraft") == nil, "deleted in Files, forgotten here")
  #expect(await store.record(storage: "s", path: "A.notecraft") != nil)
  // A folder that cannot be reached says nothing about its documents.
  await store.prune(storage: "s", documents: documents.appendingPathComponent("unplugged"))
  #expect(await store.record(storage: "s", path: "A.notecraft") != nil)
}
