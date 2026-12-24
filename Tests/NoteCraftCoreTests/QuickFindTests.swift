import Foundation
import Testing

@testable import NoteCraftCore

private func item(_ title: String, path: String? = nil, days: Double = 0) -> QuickItem {
  let url = URL(fileURLWithPath: "/vault/\(path ?? title).notecraft")
  let entry = VaultEntry(
    url: url, kind: .notebook, title: title, modified: Date(timeIntervalSince1970: 1_000_000 - days * 86_400))
  return QuickItem(entry: entry, path: path ?? title)
}

@Test func lettersMustOccurInOrderIgnoringCaseAndAccents() {
  #expect(QuickFind.score("mtg", in: "Meeting notes") != nil)
  #expect(QuickFind.score("MTG", in: "meeting notes") != nil)
  #expect(QuickFind.score("zzz", in: "Meeting notes") == nil)
  #expect(QuickFind.score("gtm", in: "Meeting notes") == nil)
  #expect(QuickFind.score("café", in: "Cafe menu") != nil)
  #expect(QuickFind.score("  ", in: "anything") == 0)
}

@Test func aWordStartAndAPrefixRankHigherThanScatteredLetters() throws {
  let prefix = try #require(QuickFind.score("ta", in: "Taxes 2026"))
  let scattered = try #require(QuickFind.score("ta", in: "Notes about the actual trip"))
  let wordStart = try #require(QuickFind.score("tr", in: "Plan trip"))
  let inside = try #require(QuickFind.score("tr", in: "Strategy"))
  #expect(prefix > scattered)
  #expect(wordStart > inside)
}

@Test func theBestMatchComesFirstAndTiesGoToTheRecentOne() {
  let items = [
    item("Reading list", days: 1),
    item("Work plan", days: 30),
    item("Weekly plan", days: 2),
    item("Plan", days: 60),
  ]
  let ranked = QuickFind.rank(items, query: "plan").map(\.entry.title)
  #expect(ranked.first == "Plan")
  #expect(ranked.contains("Reading list") == false)
  #expect(ranked.firstIndex(of: "Weekly plan")! < ranked.firstIndex(of: "Work plan")!)
}

@Test func anEmptyQueryListsTheMostRecentDocuments() {
  let items = [item("Old", days: 10), item("New", days: 1), item("Middle", days: 5)]
  #expect(QuickFind.rank(items, query: "", limit: 2).map(\.entry.title) == ["New", "Middle"])
}

@Test func theIndexFindsDocumentsInFoldersButNotHiddenOnesOrPackageContents() throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(
    "quickfind-\(UUID().uuidString)", isDirectory: true)
  let fm = FileManager.default
  defer { try? fm.removeItem(at: root) }
  try fm.createDirectory(at: root.appendingPathComponent("Work/Deep"), withIntermediateDirectories: true)
  try fm.createDirectory(at: root.appendingPathComponent(".hidden"), withIntermediateDirectories: true)
  try fm.createDirectory(at: root.appendingPathComponent("Book.notecraft/assets"), withIntermediateDirectories: true)
  try Data().write(to: root.appendingPathComponent("Work/Deep/Plan.notecraft.placeholder"))
  try Data().write(to: root.appendingPathComponent("Work/Plan.pdf"))
  try Data().write(to: root.appendingPathComponent(".hidden/Secret.md"))
  try Data().write(to: root.appendingPathComponent("Book.notecraft/manifest.json"))
  try Data().write(to: root.appendingPathComponent("Book.notecraft/assets/photo.png"))
  try Data().write(to: root.appendingPathComponent("Photo.png"))
  try Data().write(to: root.appendingPathComponent("Ideas.md"))

  let items = QuickFind.index(root: root)
  let paths = Set(items.map(\.path))
  #expect(paths == ["Work/Plan", "Book", "Ideas"])
  #expect(items.first { $0.path == "Work/Plan" }?.entry.kind == .pdf)
  #expect(items.first { $0.path == "Ideas" }?.entry.kind == .markdown)
}
