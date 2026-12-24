import Foundation
import NoteCraftCore
import Testing

@testable import NoteCraft

// Several windows of one app: a document open in two of them is one VaultSession, and each window has
// its own tabs, page and state.
@MainActor private struct Desk {
  let root: URL
  let preferences: UserDefaults
  let shared = VaultShared()

  init() throws {
    root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    preferences = try #require(UserDefaults(suiteName: UUID().uuidString))
  }
  func window(_ key: String? = nil, in shared: VaultShared? = nil) -> VaultController {
    let vault = VaultController(preferences: preferences, shared: shared ?? self.shared)
    vault.windowKey = key
    return vault
  }
  func open(_ title: String, in vault: VaultController) async throws -> VaultSession {
    await vault.refresh()
    await vault.open(try #require(vault.entries.first { $0.title == title }))
    return try #require(vault.active)
  }
  func clean() { try? FileManager.default.removeItem(at: root) }
}

@MainActor @Test func aDocumentOpenInTwoWindowsIsOneSession() async throws {
  let desk = try Desk()
  defer { desk.clean() }
  let first = desk.window()
  let second = desk.window()
  await first.choose(desk.root)
  await first.create(title: "Shared", paper: Paper())
  let session = try #require(first.active)
  await second.choose(desk.root)
  #expect(try await desk.open("Shared", in: second) === session)
  // Ink written in one window is in the document the other window shows.
  session.document.package.notebook.pages[0].texts = [TextBox(origin: Point(20, 30), text: "Once")]
  session.document.package.notebook.revision += 1
  first.changed(session)
  #expect(second.active?.document.package.notebook.pages[0].texts.first?.text == "Once")
  // Closing it in one window keeps it open in the other, and it is released with the last one.
  await first.closeTab(session.id)
  #expect(first.sessions.isEmpty)
  #expect(second.active === session)
  #expect(desk.shared.isOpen(session))
  await second.closeTab(session.id)
  #expect(!desk.shared.isOpen(session))
  #expect(!session.dirty)
}

@MainActor @Test func twoWindowsThatReadTheSameFileAtOnceShareIt() async throws {
  let desk = try Desk()
  defer { desk.clean() }
  let first = desk.window()
  await first.choose(desk.root)
  await first.create(title: "Shared", paper: Paper())
  await first.closeTab(try #require(first.activeID))
  let second = desk.window()
  await second.choose(desk.root)
  let entry = try #require(second.entries.first { $0.title == "Shared" })
  async let a: Void = first.open(entry)
  async let b: Void = second.open(entry)
  _ = await (a, b)
  #expect(first.active != nil)
  #expect(first.active === second.active)
  #expect(desk.shared.sessions.count == 1)
}

@MainActor @Test func everyWindowKeepsItsOwnPageOfADocument() async throws {
  let desk = try Desk()
  defer { desk.clean() }
  let first = desk.window()
  let second = desk.window()
  await first.choose(desk.root)
  await first.create(title: "Pages", paper: Paper())
  let session = try #require(first.active)
  session.document.package.notebook.pages = (0..<5).map { _ in Page(paper: Paper()) }
  first.changed(session)
  await second.choose(desk.root)
  _ = try await desk.open("Pages", in: second)
  first.rememberPage(session, index: 1)
  second.rememberPage(session, index: 4)
  #expect(first.page(of: session) == 1)
  #expect(second.page(of: session) == 4)
  let shown = session.document.package.notebook.pages[4].id

  // Pages that come before the one shown move it along; the other window stays where it is.
  session.document.package.notebook.pages.insert(Page(paper: Paper()), at: 0)
  first.changed(session)
  #expect(second.page(of: session) == 5)
  #expect(session.document.package.notebook.pages[second.page(of: session)].id == shown)

  // The page itself is deleted, and it was the last: the window shows the last one there is.
  session.document.package.notebook.pages.removeLast(3)
  #expect(second.page(of: session) == 2, "never a page that does not exist, not even for a moment")
  first.changed(session)
  #expect(second.page(of: session) == 2)
}

@MainActor @Test func windowsComeBackWithWhatEachOfThemShowed() async throws {
  let desk = try Desk()
  defer { desk.clean() }
  let left = desk.window("left")
  await left.choose(desk.root)
  await left.create(title: "Alpha", paper: Paper())
  await left.create(title: "Beta", paper: Paper())
  let right = desk.window("right")
  await right.choose(desk.root)
  _ = try await desk.open("Alpha", in: right)
  await left.library()

  let restarted = VaultShared()
  // The system brings the windows back in any order.
  let rightAgain = desk.window("right", in: restarted)
  await rightAgain.restoreLastStorage()
  let leftAgain = desk.window("left", in: restarted)
  await leftAgain.restoreLastStorage()
  #expect(rightAgain.sessions.map(\.title) == ["Alpha"])
  #expect(!rightAgain.showLibrary)
  #expect(leftAgain.sessions.map(\.title) == ["Alpha", "Beta"])
  #expect(leftAgain.showLibrary)
  #expect(leftAgain.sessions[0] === rightAgain.sessions[0])
}

@MainActor @Test func aNewWindowShowsWhatItWasOpenedFor() async throws {
  let desk = try Desk()
  defer { desk.clean() }
  let first = desk.window("first")
  await first.choose(desk.root)
  await first.create(title: "Alpha", paper: Paper())
  await first.create(title: "Beta", paper: Paper())
  let beta = try #require(first.active)
  desk.shared.hasRestored = true

  let asked = desk.window("asked")
  await asked.restoreLastStorage(
    request: WindowRequest(storageID: first.activeStorageID, path: beta.url.vaultPath))
  #expect(asked.active === beta)
  #expect(!asked.showLibrary)

  // ⌘N: a window of its own in the library, not a copy of the first one.
  let empty = desk.window("empty")
  await empty.restoreLastStorage()
  #expect(empty.root?.vaultPath == desk.root.vaultPath)
  #expect(empty.sessions.isEmpty)
  #expect(empty.showLibrary)
  #expect(first.sessions.count == 2)
}

@MainActor @Test func renamingAndDeletingReachesTheOtherWindow() async throws {
  let desk = try Desk()
  defer { desk.clean() }
  let first = desk.window()
  let second = desk.window()
  await first.choose(desk.root)
  await first.create(title: "Draft", paper: Paper())
  let session = try #require(first.active)
  await second.choose(desk.root)
  await second.rename(try #require(second.entries.first { $0.title == "Draft" }), to: "Final")
  #expect(first.active?.title == "Final")
  #expect(session.url.lastPathComponent == "Final.notecraft")
  // It is saved to where it is now.
  session.document.package.notebook.pages[0].texts = [TextBox(origin: Point(20, 30), text: "After")]
  session.document.package.notebook.revision += 1
  first.changed(session)
  await first.save(session)
  #expect(first.error == nil)
  #expect(!session.dirty)

  await second.trash(try #require(second.entries.first { $0.title == "Final" }))
  #expect(first.sessions.isEmpty)
  #expect(first.showLibrary)
  #expect(!desk.shared.isOpen(session))
}

@MainActor @Test func aClosedWindowHasSavedItsDocuments() async throws {
  let desk = try Desk()
  defer { desk.clean() }
  let first = desk.window("first")
  let second = desk.window("second")
  await first.choose(desk.root)
  await second.choose(desk.root)
  await second.create(title: "Closing", paper: Paper())
  let session = try #require(second.active)
  session.document.package.notebook.pages[0].texts = [TextBox(origin: Point(20, 30), text: "Kept")]
  session.document.package.notebook.revision += 1
  second.changed(session)
  #expect(desk.shared.front === second)
  await second.windowClosed()
  #expect(!session.dirty)
  #expect(desk.shared.front === first)
  #expect(desk.shared.sessions.isEmpty)
  let saved = try await PackageStore().read(from: session.url)
  #expect(saved.notebook.pages[0].texts.first?.text == "Kept")
}

@MainActor @Test func aFavoriteAndANewFolderShowInTheOtherWindow() async throws {
  let desk = try Desk()
  defer { desk.clean() }
  let first = desk.window()
  let second = desk.window()
  await first.choose(desk.root)
  await second.choose(desk.root)
  await second.createFolder(title: "Lectures")
  let entry = try #require(second.entries.first { $0.title == "Lectures" })
  second.favorite(entry)
  for _ in 0..<500 where first.favorites.isEmpty || first.entries.isEmpty {
    try await Task.sleep(for: .milliseconds(10))
  }
  #expect(first.entries.map(\.title) == ["Lectures"])
  #expect(first.favorites == [entry.url.vaultPath])
}

@Test func onlyTheLatestWindowsAreRemembered() {
  var states = WindowStates()
  let start = Date(timeIntervalSince1970: 0)
  for i in 0..<(WindowStates.kept + 5) {
    states.set(OpenState(folder: "\(i)"), for: "window-\(i)", at: start.addingTimeInterval(Double(i)))
  }
  #expect(states.entries.count == WindowStates.kept)
  #expect(states["window-0"] == nil)
  #expect(states["window-\(WindowStates.kept + 4)"]?.folder == "\(WindowStates.kept + 4)")
}
