import Foundation
import Testing

@testable import NoteCraftCore

private func scratchFolder() throws -> URL {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  return root
}

// A notebook with handwriting, a picture, a text box and an answer that was read from the ink.
private func filledNotebook(title: String) -> NotebookPackage {
  var page = Page()
  page.strokes = [
    Stroke(samples: [Sample(point: Point(10, 10)), Sample(point: Point(40, 40))], width: 2)
  ]
  var answer = TextBox(origin: Point(60, 60), text: "42")
  answer.calculation = CalculationLink(
    strokeIDs: page.strokes.map(\.id), expression: "6 × 7", state: .done, recognizerVersion: 1)
  page.texts = [TextBox(origin: Point(20, 80), text: "Site name"), answer]
  page.images = [
    PageAsset(filename: "logo.png", frame: Rect(x: 300, y: 20, width: 80, height: 80))
  ]
  var package = NotebookPackage(
    notebook: Notebook(title: title, pages: [page, Page()]), assets: ["logo.png": Data([9, 8, 7])])
  package.notebook.pages[1].backgroundPDF = nil
  return package
}

@Test func emptyFormKeepsEverythingButTheHandwriting() throws {
  let form = TemplateStore.emptyForm(filledNotebook(title: "Inspection"))
  let page = form.notebook.pages[0]
  #expect(page.strokes.isEmpty)
  #expect(page.texts.map(\.text) == ["Site name", "42"])
  #expect(page.texts.allSatisfy { $0.calculation == nil })
  #expect(page.images.map(\.filename) == ["logo.png"])
  #expect(form.assets["logo.png"] == Data([9, 8, 7]))
}

@Test func saveRefusesAnExistingNameUntilTheCallerChoses() async throws {
  let folder = try scratchFolder()
  defer { try? FileManager.default.removeItem(at: folder) }
  let store = TemplateStore()
  let first = try await store.save(
    filledNotebook(title: "Visit"), title: "Visit", in: folder, keepHandwriting: true)
  #expect(first.lastPathComponent == "Visit.notecraft")

  let original = try Data(contentsOf: first.appendingPathComponent("manifest.json"))
  await #expect(throws: TemplateError.nameTaken(first)) {
    try await store.save(
      TemplateStore.emptyForm(filledNotebook(title: "Other")), title: "Visit", in: folder,
      keepHandwriting: false)
  }
  #expect(try Data(contentsOf: first.appendingPathComponent("manifest.json")) == original)

  let kept = try await store.save(
    filledNotebook(title: "Other"), title: "Visit", in: folder, keepHandwriting: true,
    conflict: .keepBoth)
  #expect(kept.lastPathComponent == "Visit 2.notecraft")

  try await store.save(
    filledNotebook(title: "Replaced"), title: "Visit", in: folder, keepHandwriting: true,
    conflict: .replace)
  let names = await store.list(in: folder).map { $0.url.lastPathComponent }
  #expect(names.sorted() == ["Visit 2.notecraft", "Visit.notecraft"])
}

@Test func savedEmptyFormHasNoInkOnDisk() async throws {
  let folder = try scratchFolder()
  defer { try? FileManager.default.removeItem(at: folder) }
  let store = TemplateStore()
  let url = try await store.save(
    filledNotebook(title: "Handover"), title: "Handover", in: folder, keepHandwriting: false)
  let read = try await PackageStore().read(from: url)
  #expect(read.notebook.pages[0].strokes.isEmpty)
  #expect(read.notebook.pages[0].images.count == 1)
}

@Test func listingToleratesMissingAndDamagedPackages() async throws {
  let root = try scratchFolder()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = TemplateStore()
  let folder = TemplateStore.folder(in: root)
  #expect(await store.list(in: folder).isEmpty)

  try await store.save(
    filledNotebook(title: "Good"), title: "Good", in: folder, keepHandwriting: true)
  let broken = folder.appendingPathComponent("Broken.notecraft")
  try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
  try Data("not json".utf8).write(to: broken.appendingPathComponent("manifest.json"))
  try Data([1]).write(to: folder.appendingPathComponent("Notes.txt"))

  let listed = await store.list(in: folder)
  #expect(listed.map(\.title) == ["Good"])
  #expect(listed.first?.ready == true)
  #expect(listed.first?.kind == .notebook)
}

@Test func usingATemplateLeavesItAloneAndGivesFreshIdentities() async throws {
  let folder = try scratchFolder()
  defer { try? FileManager.default.removeItem(at: folder) }
  let store = TemplateStore()
  let url = try await store.save(
    filledNotebook(title: "Form"), title: "Form", in: folder, keepHandwriting: false)
  let before = try Data(contentsOf: url.appendingPathComponent("manifest.json"))
  let entry = try #require(await store.list(in: folder).first)

  let now = Date(timeIntervalSince1970: 1_800_000_000)
  let fresh = try await store.newNotebook(from: entry, now: now)
  let source = try await PackageStore().read(from: url)

  #expect(try Data(contentsOf: url.appendingPathComponent("manifest.json")) == before)
  #expect(fresh.notebook.title == TemplateStore.datedTitle("Form", now: now))
  #expect(fresh.notebook.pages.count == source.notebook.pages.count)
  let templatePageIDs = Set(source.notebook.pages.map(\.id))
  #expect(fresh.notebook.pages.allSatisfy { !templatePageIDs.contains($0.id) })
  let templateObjectIDs = Set(source.notebook.pages.flatMap { $0.texts.map(\.id) })
  #expect(fresh.notebook.pages[0].texts.allSatisfy { !templateObjectIDs.contains($0.id) })
  #expect(fresh.notebook.pages[0].images.first?.filename != "logo.png")
  #expect(fresh.assets.values.contains(Data([9, 8, 7])))
}

@Test func datedTitleFallsBackWhenTheNameIsBlank() {
  let now = Date(timeIntervalSince1970: 1_800_000_000)
  #expect(TemplateStore.datedTitle("  ", now: now) == now.formatted(date: .abbreviated, time: .omitted))
  #expect(TemplateStore.datedTitle("Visit", now: now).hasPrefix("Visit "))
}

@Test func fileStemReplacesCharactersAFileNameCannotHold() {
  #expect(TemplateStore.fileStem(for: "Site/visit: 3") == "Site visit  3")
}
