import Foundation
import NoteCraftCore
import Testing

@testable import NoteCraft

// Waits until the copy of one document is there (or gone). The copies are written by a queue, not by
// the save that starts them, and other tests may write their own copies into the same store meanwhile,
// so the copy is looked up by its document, never by counting.
private func settle(_ store: RecoveryStore, key: String, present: Bool) async throws {
  for _ in 0..<300 {
    if (await store.list().contains { $0.id == key }) == present { return }
    try await Task.sleep(for: .milliseconds(10))
  }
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
    let key = RecoveryStore.key(forPath: session.url.vaultPath)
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
    let key = RecoveryStore.key(forPath: session.url.vaultPath)
    try await settle(store, key: key, present: true)
    let copy = try #require(await store.list().first { $0.id == key })
    let originalBytes = try? Data(contentsOf: session.url)
    #expect(originalBytes == nil)

    await RecoveryCopies.shared.restore(copy, vault: vault)
    let names = try FileManager.default.contentsOfDirectory(atPath: storage.path)
    #expect(names.contains { $0.hasPrefix("Lecture recovered") && $0.hasSuffix(".notecraft") })
    #expect(!(await store.list().contains { $0.id == key }))
  }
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
