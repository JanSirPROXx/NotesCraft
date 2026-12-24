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
}
