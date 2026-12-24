import Foundation
import NoteCraftCore
import Testing

@testable import NoteCraft

// Waits until the copy of one document is there (or gone). The copies are written by a queue, not by
// the save that starts them, and other tests may write their own copies into the same store meanwhile,
// so the copy is looked up by its document, never by counting.
@MainActor private func settle(_ store: RecoveryStore, key: String, present: Bool) async throws {
  // A copy waits for a pause of the pen (10 s at most), and other tests write at the same time.
  try await eventually { await store.list().contains { $0.id == key } == present }
}

@MainActor @Suite(.serialized) struct RecoveryFlowTests {
  @Test func aFailingSaveKeepsACopyAndALaterSaveRemovesIt() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let storage = root.appendingPathComponent("Storage", isDirectory: true)
    try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = RecoveryStore(root: root.appendingPathComponent("Recovery", isDirectory: true))
    let previous = RecoveryCopies.shared
    RecoveryCopies.shared = RecoveryCopies(store: store)
    defer { RecoveryCopies.shared = previous }
    let vault = VaultController(preferences: try #require(UserDefaults(suiteName: UUID().uuidString)))
    await vault.choose(storage)
    await vault.create(title: "Lecture", paper: Paper())
    await vault.open(try #require(vault.entries.first))
    let session = try #require(vault.active)
    let original = session.url

    // The document went away under the open session (the folder was unplugged): the save fails.
    try FileManager.default.removeItem(at: original)
    session.document.package.notebook.pages[0].texts = [TextBox(origin: Point(20, 30), text: "Written offline")]
    session.document.package.notebook.revision += 1
    vault.changed(session)
    session.saveTask?.cancel()
    await vault.save(session)
    #expect(session.lastFailure != nil)
    let key = RecoveryCopies.key(session)
    try await settle(store, key: key, present: true)
    let copy = try #require(await store.list().first { $0.id == key })
    #expect(copy.info?.title == "Lecture")
    #expect(copy.info?.kind == "notebook")

    // The document is back and saves again: the copy is no longer needed and is removed.
    var restored = session.document.package
    restored.notebook.revision = session.savedRevision
    try restored.fileWrapper().write(to: original, options: .atomic, originalContentsURL: nil)
    session.document.package.notebook.revision = session.savedRevision + 1
    vault.changed(session)
    session.saveTask?.cancel()
    await vault.save(session)
    #expect(session.lastFailure == nil)
    #expect(!session.dirty)
    try await settle(store, key: key, present: false)
  }

  @Test func restoringACopyWritesANewDocumentBesideTheOriginal() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let storage = root.appendingPathComponent("Storage", isDirectory: true)
    try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = RecoveryStore(root: root.appendingPathComponent("Recovery", isDirectory: true))
    let previous = RecoveryCopies.shared
    RecoveryCopies.shared = RecoveryCopies(store: store)
    defer { RecoveryCopies.shared = previous }
    let vault = VaultController(preferences: try #require(UserDefaults(suiteName: UUID().uuidString)))
    await vault.choose(storage)
    await vault.create(title: "Lecture", paper: Paper())
    await vault.open(try #require(vault.entries.first))
    let session = try #require(vault.active)
    // The original stays in place: the copy is made of what the session holds.
    session.document.package.notebook.pages[0].texts = [TextBox(origin: Point(20, 30), text: "Kept")]
    session.document.package.notebook.revision += 1
    vault.changed(session)
    session.saveTask?.cancel()
    try FileManager.default.removeItem(at: session.url)
    await vault.save(session)
    #expect(session.lastFailure != nil)
    let key = RecoveryCopies.key(session)
    try await settle(store, key: key, present: true)
    let copy = try #require(await store.list().first { $0.id == key })
    let originalBytes = try? Data(contentsOf: session.url)
    #expect(originalBytes == nil)

    await RecoveryCopies.shared.restore(copy, vault: vault)
    let names = try FileManager.default.contentsOfDirectory(atPath: storage.path)
    #expect(names.contains { $0.hasPrefix("Lecture recovered") && $0.hasSuffix(".notecraft") })
    #expect(!(await store.list().contains { $0.id == key }))
  }

  // A copy holds the writing only: the sound of its recordings comes from the document it was made of.
  @Test func aRestoredCopyKeepsTheSoundOfItsRecordings() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let storage = root.appendingPathComponent("Storage", isDirectory: true)
    try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = RecoveryStore(root: root.appendingPathComponent("Recovery", isDirectory: true))
    let copies = RecoveryCopies(store: store)
    let vault = VaultController(preferences: try #require(UserDefaults(suiteName: UUID().uuidString)))
    await vault.choose(storage)
    await vault.create(title: "Lecture", paper: Paper())
    let original = try #require(vault.entries.first).url
    let source = root.appendingPathComponent("take.aac")
    try Data("sound".utf8).write(to: source)
    try RecordingFiles.attach(source, named: "take.aac", to: original)
    let info = RecoveryInfo(
      originalPath: original.path, storageID: nil, title: "Lecture", date: Date(), kind: "notebook")
    try await store.write(key: "earlier", info: info) { url in
      try NotebookPackage(notebook: Notebook(title: "Lecture")).fileWrapper().write(
        to: url, options: .atomic, originalContentsURL: nil)
    }
    let copy = try #require(await store.list().first)
    await copies.restore(copy, vault: vault)
    let names = try FileManager.default.contentsOfDirectory(atPath: storage.path)
    let restored = try #require(names.first { $0.hasPrefix("Lecture recovered") })
    #expect(RecordingFiles.exists("take.aac", in: storage.appendingPathComponent(restored)))
    #expect(RecordingFiles.exists("take.aac", in: original))
  }
}

// The copy of an earlier run holds writing that the document on disk never had. Opening that document and
// saving it must not cost it: the sheet says a copy stays until it is restored or deleted.
@MainActor @Test func aCopyOfAnEarlierRunOutlivesSavesOfItsDocument() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  let storage = root.appendingPathComponent("Storage", isDirectory: true)
  try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let store = RecoveryStore(root: root.appendingPathComponent("Recovery", isDirectory: true))
  let vault = VaultController(preferences: try #require(UserDefaults(suiteName: UUID().uuidString)))
  await vault.choose(storage)
  await vault.create(title: "Lecture", paper: Paper())
  await vault.open(try #require(vault.entries.first))
  let earlier = try #require(vault.active)
  let first = RecoveryCopies(store: store)
  first.failed(earlier, storageID: nil)
  try await settle(store, key: RecoveryCopies.key(earlier), present: true)

  // The app starts again: the copy is offered once, and "Done" leaves it.
  let copies = RecoveryCopies(store: store)
  await copies.offer(open: [], storageID: nil)
  #expect(copies.offerVisible)
  #expect(copies.offered.count == 1)
  copies.offerVisible = false
  await copies.offer(open: [], storageID: nil)
  #expect(!copies.offerVisible, "not again at every return to the library")

  // The same document, open again, fails once and then saves.
  let again = VaultSession(url: earlier.url, kind: .notebook, package: earlier.document.package)
  copies.failed(again, storageID: nil)
  try await settle(store, key: RecoveryCopies.key(again), present: true)
  #expect(await store.list().count == 2)
  copies.saved(again)
  try await settle(store, key: RecoveryCopies.key(again), present: false)
  #expect(await store.list().map(\.id) == [RecoveryCopies.key(earlier)])
}

@MainActor @Test func theInkOnAPDFIsKeptAsANotebook() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let store = RecoveryStore(root: root.appendingPathComponent("Recovery", isDirectory: true))
  let copies = RecoveryCopies(store: store)
  var package = NotebookPackage(notebook: Notebook(title: "Contract"))
  package.notebook.pages[0].texts = [TextBox(origin: Point(20, 30), text: "Agreed")]
  let session = VaultSession(
    url: root.appendingPathComponent("Contract.pdf"), kind: .pdf, package: package)
  copies.failed(session, storageID: nil)
  try await settle(store, key: RecoveryCopies.key(session), present: true)
  let copy = try #require(await store.list().first)
  #expect(copy.info?.kind == "pdf")
  let wrapper = try FileWrapper(url: copy.content, options: .immediate)
  let kept = try NotebookPackage(fileWrapper: wrapper)
  #expect(kept.notebook.pages[0].texts.first?.text == "Agreed")
}

@MainActor @Test func aManagedDictionaryChangeIsReadAgain() throws {
  let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
  let managed = ManagedSettings(defaults: defaults)
  #expect(!managed.exportDisabled)
  defaults.set(["disableExport": true, "disableMarketplace": true], forKey: ManagedConfiguration.key)
  managed.reload()
  #expect(managed.exportDisabled)
  #expect(managed.marketplaceDisabled)
}

@MainActor @Test func aRequiredAppLockStartsLockedAndIsShownAsSetByTheOrganisation() throws {
  let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
  defaults.set(["requireAppLock": true, "appLockDelay": 5], forKey: ManagedConfiguration.key)
  let managed = ManagedSettings(defaults: defaults)
  let lock = AppLock(defaults: defaults, managed: managed)
  #expect(lock.policy.locked)
  #expect(lock.settings.enabled)
  #expect(lock.settings.enabledIsManaged)
  // The person has not chosen a delay, so the shorter one ("immediately") applies; five minutes is the longest.
  #expect(lock.settings.delay == .immediately)
  #expect(lock.settings.delayIsManaged)
  #expect(lock.settings.longestDelay == .fiveMinutes)
}
