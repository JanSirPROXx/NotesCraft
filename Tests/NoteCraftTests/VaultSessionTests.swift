import Foundation
import NoteCraftCore
import PDFKit
import Testing

@testable import NoteCraft

@MainActor @Test func passwordPromptCreatesEditableCopyWithoutChangingEncryptedPDF() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let source = try #require(PDFDocument(data: PageRenderer.export(NotebookPackage())))
  let encrypted = try #require(
    source.dataRepresentation(options: [
      PDFDocumentWriteOption.userPasswordOption: "secret",
      PDFDocumentWriteOption.ownerPasswordOption: "owner",
    ]))
  let original = root.appendingPathComponent("Protected.pdf")
  try encrypted.write(to: original)
  let vault = VaultController(preferences: try #require(UserDefaults(suiteName: UUID().uuidString)))
  await vault.choose(root)
  let entry = try #require(vault.entries.first)
  await vault.open(entry)
  #expect(vault.error == nil)
  #expect(vault.lockedPDF?.id == entry.id)
  try await vault.unlockCopy(entry, password: "secret")
  #expect(vault.lockedPDF == nil)
  let session = try #require(vault.active)
  #expect(session.url.lastPathComponent == "Protected unlocked.pdf")
  session.document.package.notebook.pages[0].texts = [
    TextBox(origin: Point(20, 30), text: "An edit")
  ]
  session.document.package.notebook.revision += 1
  vault.changed(session)
  await vault.save(session)
  #expect(!session.dirty)
  #expect(try Data(contentsOf: original) == encrypted)
}

@MainActor @Test func libraryManagementRebasesOpenDocumentsAndBlocksUnsavedConflicts() async throws
{
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let vault = VaultController(preferences: try #require(UserDefaults(suiteName: UUID().uuidString)))
  await vault.choose(root)
  await vault.create(title: "Original", paper: Paper())
  let session = try #require(vault.active)
  await vault.library()
  let entry = try #require(vault.entries.first)
  vault.favorite(entry)
  await vault.rename(entry, to: "Renamed")
  #expect(vault.error == nil)
  #expect(session.url.lastPathComponent == "Renamed.notecraft")
  #expect(session.title == "Renamed")
  #expect(vault.favorites.contains(session.url.vaultPath))
  await vault.createFolder(title: "Projects")
  let destination = try #require(vault.entries.first { $0.kind == .folder }).url
  let renamed = try #require(vault.entries.first { $0.title == "Renamed" })
  await vault.move(renamed, to: destination)
  #expect(session.url.deletingLastPathComponent().vaultPath == destination.vaultPath)
  await vault.navigate(destination)
  let moved = try #require(vault.entries.first)
  await vault.duplicate(moved)
  #expect(vault.entries.count == 2)
  let copy = try #require(vault.entries.first { $0.title == "Renamed copy" })
  #expect(
    try await vault.packages.read(from: copy.url).notebook.id
      != session.document.package.notebook.id)
  await vault.trash(moved)
  #expect(vault.sessions.isEmpty)
  #expect(vault.trashItems.count == 1)
  await vault.restore(try #require(vault.trashItems.first))
  #expect(vault.trashItems.isEmpty)
  #expect(vault.favorites.contains(moved.url.vaultPath))
  #expect(vault.entries.count == 2)
  await vault.open(copy)
  let open = try #require(vault.active)
  var external = try await vault.packages.read(from: copy.url)
  external.notebook.revision += 1
  try await vault.packages.save(external, to: copy.url)
  open.document.package.notebook.revision += 1
  vault.changed(open)
  await vault.trash(copy)
  open.saveTask?.cancel()
  #expect(open.dirty)
  #expect(vault.error != nil)
  #expect(FileManager.default.fileExists(atPath: copy.url.path))
  #expect(vault.trashItems.isEmpty)
}

@MainActor @Test func vaultEditsMarkdownInPlaceAndProtectsExternalChanges() async throws {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  let preferences = try #require(UserDefaults(suiteName: UUID().uuidString))
  let vault = VaultController(preferences: preferences)
  let url = folder.appendingPathComponent("Note.md")
  try Data("# Existing\n[[Wiki link]]\n".utf8).write(to: url)
  await vault.choose(folder)
  #expect(vault.sessions.isEmpty)
  await vault.open(try #require(vault.entries.first))
  let session = try #require(vault.active)
  #expect(session.markdown.contains("[[Wiki link]]"))
  session.markdown += "New line\n"
  vault.changed(session)
  await vault.save(session)
  #expect(try String(contentsOf: url, encoding: .utf8) == session.markdown)
  #expect(!session.dirty)
  try Data("Changed in Obsidian".utf8).write(to: url)
  session.markdown += "My next edit"
  vault.changed(session)
  await vault.save(session)
  session.saveTask?.cancel()
  #expect(session.dirty)
  #expect(vault.error != nil)
  #expect(try String(contentsOf: url, encoding: .utf8) == "Changed in Obsidian")
  let unsaved = session.markdown
  await vault.saveCopy(session)
  #expect(vault.active?.url != url)
  #expect(vault.active?.markdown == unsaved)
  #expect(try String(contentsOf: url, encoding: .utf8) == "Changed in Obsidian")
}

@MainActor @Test func PDFInPlaceSaveKeepsOriginalAnnotationsAndEditableInk() async throws {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  let source = try #require(PDFDocument(data: PageRenderer.export(NotebookPackage())))
  let first = try #require(source.page(at: 0))
  let existing = PDFAnnotation(
    bounds: CGRect(x: 30, y: 600, width: 180, height: 30), forType: .freeText, withProperties: nil)
  existing.contents = "Original annotation"
  first.addAnnotation(existing)
  let url = folder.appendingPathComponent("Lecture.pdf")
  try #require(source.dataRepresentation()).write(to: url)
  let vault = VaultController(preferences: try #require(UserDefaults(suiteName: UUID().uuidString)))
  await vault.choose(folder)
  await vault.open(try #require(vault.entries.first))
  let session = try #require(vault.active)
  let ink = Stroke(
    samples: [Sample(point: Point(50, 100)), Sample(point: Point(220, 130))], color: .blue, width: 3
  )
  session.document.package.notebook.pages[0].strokes.append(ink)
  session.document.package.notebook.revision += 1
  vault.changed(session)
  await vault.save(session)
  session.saveTask?.cancel()
  #expect(!session.dirty)
  let saved = try #require(PDFDocument(url: url))
  let annotations = try #require(saved.page(at: 0)).annotations
  #expect(annotations.contains { $0.contents == "Original annotation" })
  #expect(annotations.contains { $0.type == "Ink" })
  let reopened = VaultController(
    preferences: try #require(UserDefaults(suiteName: UUID().uuidString)))
  await reopened.choose(folder)
  #expect(reopened.entries.count == 1)
  await reopened.open(try #require(reopened.entries.first))
  #expect(reopened.active?.document.package.notebook.pages[0].strokes == [ink])
  let replacement = try PageRenderer.export(
    NotebookPackage(notebook: Notebook(pages: [Page(), Page()])))
  try replacement.write(to: url)
  let externallyUpdated = VaultController(
    preferences: try #require(UserDefaults(suiteName: UUID().uuidString)))
  await externallyUpdated.choose(folder)
  await externallyUpdated.open(try #require(externallyUpdated.entries.first))
  #expect(externallyUpdated.active?.document.package.notebook.pages.count == 2)
  #expect(externallyUpdated.active?.document.package.notebook.pages[0].strokes.isEmpty == true)
}

@MainActor @Test func whiteboardExportIncludesInkBeyondNominalPage() throws {
  var page = Page(paper: Paper(pattern: .blank))
  page.strokes = [
    Stroke(
      samples: [Sample(point: Point(-400, -200)), Sample(point: Point(2800, 2500))], color: .blue,
      width: 3)
  ]
  var notebook = Notebook(pages: [page])
  notebook.kind = .whiteboard
  let package = NotebookPackage(notebook: notebook)
  let pdf = try #require(PDFDocument(data: PageRenderer.export(package)))
  let bounds = try #require(pdf.page(at: 0)).bounds(for: .mediaBox)
  #expect(bounds.width > 3200)
  #expect(bounds.height > 2700)
  #expect(try PageRenderer.thumbnail(package).count > 100)
}

@MainActor @Test func newlyCreatedNotebooksAndWhiteboardsOpenImmediately() async throws {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  let vault = VaultController(preferences: try #require(UserDefaults(suiteName: UUID().uuidString)))
  await vault.choose(folder)
  await vault.create(title: "Class notes", paper: Paper())
  #expect(vault.active?.title == "Class notes")
  #expect(!vault.showLibrary)
  await vault.library()
  await vault.create(title: "Ideas", paper: Paper(pattern: .fineGraph), whiteboard: true)
  let board = try #require(vault.active)
  #expect(board.document.package.notebook.kind == .whiteboard)
  board.document.package.notebook.viewport = ViewTransform(scale: 0.8, offset: Point(-2000, 500))
  board.document.package.notebook.revision += 1
  vault.changed(board)
  await vault.save(board)
  board.saveTask?.cancel()
  let stored = try await PackageStore().read(from: board.url)
  #expect(stored.notebook.viewport == board.document.package.notebook.viewport)
  #expect(stored.notebook.pages[0].paper.pattern == .fineGraph)
}

@MainActor @Test func elementCollectionPersistsAndPreservesUnreadableFiles() throws {
  let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
  let library = ElementLibrary(directory: directory, defaults: defaults)
  var page = Page()
  page.strokes = [Stroke(samples: [Sample(point: Point(10, 20))])]
  let clip = try ElementClip.capture(
    title: "Example", page: page, ids: [page.strokes[0].id], assets: [:])
  try library.add(clip)
  try library.rename(clip.id, title: "Renamed")
  let reopened = ElementLibrary(directory: directory, defaults: defaults)
  #expect(reopened.clips.count == 1 && reopened.clips[0].title == "Renamed")
  try reopened.remove(clip.id)
  #expect(ElementLibrary(directory: directory, defaults: defaults).clips.isEmpty)
  let url = directory.appendingPathComponent("Elements.json")
  let unreadable = Data("invalid content".utf8)
  try unreadable.write(to: url)
  let broken = ElementLibrary(directory: directory, defaults: defaults)
  #expect(broken.loadError != nil)
  #expect(throws: PackageError.self) { try broken.add(clip) }
  #expect(try Data(contentsOf: url) == unreadable)
}

@MainActor @Test func standaloneImagesAreReadOnlyAndImportedNotebooksSaveInk() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let url = root.appendingPathComponent("Diagram.png")
  let data = try PageRenderer.thumbnail(NotebookPackage())
  try data.write(to: url)
  func controller() throws -> VaultController {
    VaultController(preferences: try #require(UserDefaults(suiteName: UUID().uuidString)))
  }
  let vault = try controller()
  await vault.choose(root)
  await vault.open(try #require(vault.entries.first))
  let preview = try #require(vault.active)
  #expect(preview.entryKind == .image)
  vault.changed(preview)
  #expect(!preview.dirty && preview.generation == 0)
  await vault.library()
  #expect(vault.entries.count == 1)
  #expect(try Data(contentsOf: url) == data)
  let sidecar = await vault.files.sidecar(for: url)
  #expect(!FileManager.default.fileExists(atPath: sidecar.path))
  await vault.importImageNotebook(preview)
  let notebook = try #require(vault.active)
  #expect(notebook.entryKind == .notebook && notebook.url.pathExtension == "notecraft")
  #expect(notebook.document.package.notebook.pages[0].images.count == 1)
  let ink = Stroke(samples: [Sample(point: Point(40, 40)), Sample(point: Point(100, 70))])
  notebook.document.package.notebook.pages[0].strokes.append(ink)
  notebook.document.package.notebook.revision += 1
  vault.changed(notebook)
  await vault.library()
  notebook.saveTask?.cancel()
  #expect(!notebook.dirty)
  let reopened = try controller()
  await reopened.choose(root)
  await reopened.open(try #require(reopened.entries.first { $0.kind == .notebook }))
  #expect(reopened.active?.document.package.notebook.pages[0].strokes == [ink])
  await reopened.open(try #require(reopened.entries.first { $0.kind == .image }))
  #expect(reopened.active?.document.package.notebook.pages[0].strokes.isEmpty == true)
  #expect(try Data(contentsOf: url) == data)
  // Data created by the previous image editor remains recoverable through explicit import.
  var legacy = notebook.document.package
  legacy.assets["source.sha256"] = FileStamp(data: data).digest
  try await vault.packages.save(legacy, to: sidecar)
  await reopened.importImageNotebook(try #require(reopened.active))
  #expect(reopened.active?.entryKind == .notebook)
  #expect(reopened.active?.document.package.notebook.pages[0].strokes == [ink])
  #expect(FileManager.default.fileExists(atPath: sidecar.path))
}

// The app ends after the package beside a PDF is written and before the PDF is.
@MainActor @Test func aSaveOfAPDFThatIsCutOffKeepsWhatWasWritten() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let url = root.appendingPathComponent("Script.pdf")
  try PageRenderer.export(NotebookPackage(notebook: Notebook(title: "Script"))).write(to: url)
  func controller() throws -> VaultController {
    VaultController(preferences: try #require(UserDefaults(suiteName: UUID().uuidString)))
  }
  func write(_ text: String, in vault: VaultController) async throws {
    let session = try #require(vault.active)
    session.document.package.notebook.pages[0].texts.append(TextBox(origin: Point(40, 40), text: text))
    session.document.package.notebook.revision += 1
    vault.changed(session)
    session.saveTask?.cancel()
    await vault.save(session)
    #expect(!session.dirty)
  }
  let vault = try controller()
  await vault.choose(root)
  await vault.open(try #require(vault.entries.first { $0.kind == .pdf }))
  try await write("first", in: vault)
  let before = try Data(contentsOf: url)
  try await write("second", in: vault)
  let after = try Data(contentsOf: url)
  #expect(before != after)
  try before.write(to: url)

  let reopened = try controller()
  await reopened.choose(root)
  await reopened.open(try #require(reopened.entries.first { $0.kind == .pdf }))
  let session = try #require(reopened.active)
  #expect(session.document.package.notebook.pages[0].texts.map(\.text) == ["first", "second"])
  #expect(session.dirty, "the PDF is written again")
  session.saveTask?.cancel()
  await reopened.save(session)
  #expect(!session.dirty)
  #expect(try Data(contentsOf: url) != before)

  // Changed by another application: the package belongs to neither PDF, and the PDF counts.
  try PageRenderer.export(NotebookPackage(notebook: Notebook(title: "Other", pages: [Page(), Page()]))).write(to: url)
  let third = try controller()
  await third.choose(root)
  await third.open(try #require(third.entries.first { $0.kind == .pdf }))
  #expect(third.active?.document.package.notebook.pages.count == 2)
  #expect(third.active?.document.package.notebook.pages[0].texts.isEmpty == true)

  // Looking at it changes nothing; the first thing written keeps the earlier notes as a notebook beside the PDF.
  await third.refresh()
  #expect(third.entries.count == 1 && third.error == nil)
  try await write("new", in: third)
  await third.refresh()
  #expect(third.entries.count == 2)
  let kept = try #require(third.entries.first { $0.kind == .notebook })
  #expect(kept.title.hasPrefix("Script ("))
  #expect(third.error?.contains(kept.title) == true)
  let earlier = try await third.packages.read(from: kept.url)
  #expect(earlier.notebook.pages[0].texts.map(\.text) == ["first", "second"])
  #expect(earlier.assets.keys.allSatisfy { !$0.hasPrefix("source.sha256") })
  third.error = nil
  try await write("newer", in: third)
  await third.refresh()
  #expect(third.entries.count == 2 && third.error == nil, "once")

  let fourth = try controller()
  await fourth.choose(root)
  await fourth.open(try #require(fourth.entries.first { $0.kind == .pdf }))
  #expect(fourth.active?.document.package.notebook.pages[0].texts.map(\.text) == ["new", "newer"])
}

@MainActor @Test func storageListRestoresLastFolderAndDocumentPositions() async throws {
  let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  let zhaw = temporary.appendingPathComponent("ZHAW")
  let books = temporary.appendingPathComponent("Books")
  try FileManager.default.createDirectory(at: zhaw, withIntermediateDirectories: true)
  try FileManager.default.createDirectory(at: books, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: temporary) }
  let preferences = try #require(UserDefaults(suiteName: UUID().uuidString))
  let notebookURL = zhaw.appendingPathComponent("Courses.notecraft")
  let package = NotebookPackage(
    notebook: Notebook(title: "Courses", pages: [Page(), Page(), Page(), Page()]))
  try await PackageStore().save(package, to: notebookURL)
  let pdfURL = books.appendingPathComponent("Book.pdf")
  try PageRenderer.export(package).write(to: pdfURL)
  let vault = VaultController(preferences: preferences)
  await vault.choose(zhaw)
  await vault.open(try #require(vault.entries.first))
  let notebook = try #require(vault.active)
  vault.rememberPage(notebook, index: 2)
  #expect(!notebook.dirty)
  let ink = Stroke(samples: [Sample(point: Point(40, 40)), Sample(point: Point(100, 70))])
  notebook.document.package.notebook.pages[2].strokes.append(ink)
  notebook.document.package.notebook.revision += 1
  vault.changed(notebook)
  await vault.choose(books)
  #expect(!notebook.dirty)
  #expect(vault.storages.map(\.name) == ["ZHAW", "Books"])
  await vault.choose(books)
  #expect(vault.storages.count == 2)
  await vault.open(try #require(vault.entries.first))
  let pdf = try #require(vault.active)
  vault.rememberPage(pdf, index: 3)
  #expect(!pdf.dirty)
  await vault.library()
  let restarted = VaultController(preferences: preferences)
  await restarted.restoreLastStorage()
  #expect(restarted.root?.vaultPath == books.vaultPath)
  #expect(restarted.storages.count == 2)
  await restarted.open(try #require(restarted.entries.first))
  #expect(restarted.active?.currentPageIndex == 3)
  // PDFs without edits are freshly imported, so their regenerated page IDs use the index fallback.
  #expect(
    restarted.active?.document.package.notebook.pages[3].id
      != pdf.document.package.notebook.pages[3].id)
  await restarted.selectStorage(try #require(restarted.storages.first { $0.name == "ZHAW" }))
  await restarted.open(try #require(restarted.entries.first))
  #expect(restarted.active?.currentPageIndex == 2)
  #expect(restarted.active?.document.package.notebook.pages[2].strokes == [ink])
  await restarted.library()
  await restarted.rename(try #require(restarted.entries.first), to: "Study")
  let renamed = try #require(restarted.entries.first)
  var reordered = try await restarted.packages.read(from: renamed.url)
  reordered.notebook.pages.swapAt(0, 2)
  reordered.notebook.revision += 1
  try await restarted.packages.save(reordered, to: renamed.url)
  let reopened = VaultController(preferences: preferences)
  await reopened.restoreLastStorage()
  #expect(reopened.root?.vaultPath == zhaw.vaultPath)
  await reopened.open(try #require(reopened.entries.first))
  #expect(
    reopened.active?.currentPageIndex == 0, "Follow the saved page ID when pages are reordered")
  let storageID = reopened.activeStorageID
  await reopened.choose(temporary.appendingPathComponent("Missing"))
  #expect(reopened.root?.vaultPath == zhaw.vaultPath && reopened.activeStorageID == storageID)
  #expect(reopened.storages.count == 2 && reopened.error != nil)
}

@MainActor @Test func legacyStorageBookmarkMigratesWithoutAskingForAnotherFolder() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let preferences = try #require(UserDefaults(suiteName: UUID().uuidString))
  let vault = VaultController(preferences: preferences)
  await vault.choose(root)
  preferences.removeObject(forKey: "savedStorages")
  preferences.removeObject(forKey: "activeStorageID")
  let restarted = VaultController(preferences: preferences)
  await restarted.restoreLastStorage()
  #expect(restarted.root?.vaultPath == root.vaultPath)
  #expect(restarted.storages.count == 1)
  await restarted.restoreLastStorage()
  #expect(restarted.storages.count == 1)
}

// After the iPad was off, or the app was closed, it opens on the notebook and the page it was left on,
// with the other open documents behind it, instead of on the library.
@MainActor @Test func theAppComesBackOnTheDocumentsAndPagesItWasLeftOn() async throws {
  let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  let folder = temporary.appendingPathComponent("Notes")
  let inner = folder.appendingPathComponent("Course")
  try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: temporary) }
  let preferences = try #require(UserDefaults(suiteName: UUID().uuidString))
  let first = folder.appendingPathComponent("First.notecraft")
  let second = inner.appendingPathComponent("Second.notecraft")
  let pages = (0..<5).map { _ in Page() }
  try await PackageStore().save(NotebookPackage(notebook: Notebook(title: "First", pages: pages)), to: first)
  try await PackageStore().save(NotebookPackage(notebook: Notebook(title: "Second", pages: pages)), to: second)

  let vault = VaultController(preferences: preferences)
  await vault.choose(folder)
  await vault.open(try #require(vault.entries.first { $0.title == "First" }))
  vault.rememberPage(try #require(vault.active), index: 3)
  await vault.navigate(inner)
  await vault.open(try #require(vault.entries.first))
  vault.rememberPage(try #require(vault.active), index: 1)
  // Back to the first one: it is the one in front when the app goes away.
  await vault.selectTab(try #require(vault.sessions.first).id)

  let restarted = VaultController(preferences: preferences)
  await restarted.restoreLastStorage()
  #expect(!restarted.showLibrary, "the notebook is open, not the library")
  #expect(restarted.sessions.map(\.title) == ["First", "Second"], "the tabs are in their order")
  #expect(restarted.active?.title == "First" && restarted.active?.currentPageIndex == 3)
  #expect(restarted.sessions.last?.currentPageIndex == 1)
  #expect(restarted.folder?.vaultPath == inner.vaultPath, "the library is in the folder it was in")
  #expect(restarted.error == nil)

  // Left in the library, it comes back in the library, with the documents still open.
  await restarted.library()
  let again = VaultController(preferences: preferences)
  await again.restoreLastStorage()
  #expect(again.showLibrary && again.sessions.count == 2)

  // A document that is gone is left out without a word.
  await again.selectTab(try #require(again.sessions.first).id)
  try FileManager.default.removeItem(at: second)
  let afterDelete = VaultController(preferences: preferences)
  await afterDelete.restoreLastStorage()
  #expect(afterDelete.sessions.map(\.title) == ["First"] && afterDelete.active?.title == "First")
  #expect(afterDelete.error == nil)

  // Choosing another folder starts from nothing, and that is what is remembered.
  let other = temporary.appendingPathComponent("Other")
  try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
  await afterDelete.choose(other)
  let elsewhere = VaultController(preferences: preferences)
  await elsewhere.restoreLastStorage()
  #expect(elsewhere.showLibrary && elsewhere.sessions.isEmpty)
}
