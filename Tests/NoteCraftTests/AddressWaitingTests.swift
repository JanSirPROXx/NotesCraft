import Foundation
import NoteCraftCore
import Testing

@testable import NoteCraft

// An address that arrives before its folder is open (the app is starting) waits for it, and is dropped if the
// folder never opens. It is taken up once.
@Suite(.serialized) @MainActor struct AddressWaitingTests {
  private func address() -> URL {
    NotescraftAddress.make(notebook: UUID(), path: "Work/Plan.notecraft", page: 2)!
  }

  @Test func anAddressThatArrivedBeforeTheFolderWaitsForIt() throws {
    let shared = VaultShared()
    let vault = VaultController(shared: shared)
    shared.add(vault)
    let start = Date()
    AddressLinks.open(address(), receivedBy: vault, shared: shared, now: start)
    #expect(AddressLinks.hasPending, "no folder yet: the address is kept")

    // The folder opens a moment later: the address is taken up, once.
    vault.root = FileManager.default.temporaryDirectory
    AddressLinks.resume(receivedBy: vault, shared: shared, now: start.addingTimeInterval(1))
    #expect(!AddressLinks.hasPending)
    AddressLinks.resume(receivedBy: vault, shared: shared, now: start.addingTimeInterval(2))
    #expect(!AddressLinks.hasPending, "it is not taken up twice")
  }

  // The folder is open, but the documents of the last time are still coming back: they would open in front.
  @Test func anAddressWaitsUntilTheLastDocumentsAreBack() {
    let shared = VaultShared()
    let vault = VaultController(shared: shared)
    shared.add(vault)
    vault.root = FileManager.default.temporaryDirectory
    AddressLinks.open(address(), receivedBy: vault, shared: shared, starting: true)
    #expect(AddressLinks.hasPending)
    AddressLinks.resume(receivedBy: vault, shared: shared)
    #expect(!AddressLinks.hasPending)
  }

  @Test func aWaitingAddressIsDroppedAfterItsTime() {
    let shared = VaultShared()
    let vault = VaultController(shared: shared)
    shared.add(vault)
    let start = Date()
    AddressLinks.open(address(), receivedBy: vault, shared: shared, now: start)
    #expect(AddressLinks.hasPending)
    // The folder never opens; when something resumes an hour later, the stale address is gone.
    AddressLinks.resume(receivedBy: vault, shared: shared, now: start.addingTimeInterval(3600))
    #expect(!AddressLinks.hasPending)
    #expect(vault.root == nil, "nothing was opened")
  }

  // A link into another notebook opens at its page, and the way back leads to the page the link is on.
  @Test func aLinkLeadsToThePageOfAnotherNotebookAndBack() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let here = Notebook(title: "Here", pages: [Page(), Page(), Page()])
    let there = Notebook(title: "There", pages: [Page(), Page(), Page(), Page()])
    let store = PackageStore()
    try await store.save(NotebookPackage(notebook: here), to: root.appendingPathComponent("Here.notecraft"))
    try await store.save(NotebookPackage(notebook: there), to: root.appendingPathComponent("There.notecraft"))
    let vault = VaultController(
      preferences: try #require(UserDefaults(suiteName: UUID().uuidString)), shared: VaultShared())
    await vault.choose(root)
    let start = try #require(vault.entries.first { $0.title == "Here" })
    await vault.open(start) { _ in 1 }
    #expect(vault.active.map(vault.page(of:)) == 1)

    // The page is found by its id, also when the notebook was renamed since the link was made.
    let target = LinkTarget.document(there.id, path: "Old name.notecraft", page: there.pages[2].id)
    #expect(await vault.follow(target, from: here.pages[1].id))
    #expect(vault.active?.document.package.notebook.id == there.id)
    #expect(vault.active.map(vault.page(of:)) == 2)
    #expect(vault.linkReturn?.shownIn == vault.active?.url.vaultPath)

    await vault.goBackFromLink()
    #expect(vault.active?.document.package.notebook.id == here.id)
    #expect(vault.active.map(vault.page(of:)) == 1)
    #expect(vault.linkReturn == nil)

    // A page that is gone: the notebook opens where it was read. A notebook that is gone: nothing moves.
    #expect(await vault.follow(LinkTarget.document(there.id, path: "x", page: UUID()), from: here.pages[1].id))
    #expect(vault.active.map(vault.page(of:)) == 2)
    #expect(await vault.follow(LinkTarget.document(UUID(), path: "x"), from: there.pages[2].id) == false)
    #expect(vault.active?.document.package.notebook.id == there.id)
  }
}
