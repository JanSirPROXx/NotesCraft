import NoteCraftCore
import SwiftUI
#if os(iOS)
  import UIKit
#else
  import AppKit
#endif

// `notescraft://` addresses: "Copy link to this page" puts one on the clipboard, and an address from another app
// opens the notebook in the window in front. Addresses are untrusted: only a document inside the storage folder
// opens, nothing happens while the app is locked, and a missing document says so calmly.
@MainActor enum AddressLinks {
  // An address that cannot be opened yet: the app is starting and no folder is open, no window is in front, or the
  // app is locked. It waits for those, for at most `waitingTime`, then it is dropped so a stale address never fires.
  private static var pending: (url: URL, expires: Date)?
  static let waitingTime: TimeInterval = 30
  static var hasPending: Bool { pending != nil }

  // The entry a document is opened with: its real kind (a whiteboard, a PDF, Markdown), read from the file.
  static func entry(for url: URL) -> VaultEntry {
    VaultEntry(
      url: url, kind: QuickFind.kind(of: url), title: url.deletingPathExtension().lastPathComponent,
      modified: (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        ?? Date())
  }

  // Every window receives an address; only the one in front acts on it, once. While nothing can act on it yet, it
  // is kept (see `pending`) and `resume` opens it when the folder is open, the window is in front and the app is
  // unlocked.
  static func open(
    _ url: URL, receivedBy vault: VaultController, shared: VaultShared = .app, starting: Bool = false,
    now: Date = Date()
  ) {
    guard let target = NotescraftAddress.parse(url) else { return }
    let ready =
      !starting && shared.front === vault && vault.root != nil && !AppLock.shared.policy.locked
    guard ready, let root = vault.root else {
      // Another window in front takes it from there; otherwise this window keeps it for a moment.
      if shared.front == nil || shared.front === vault {
        pending = (url, now.addingTimeInterval(waitingTime))
      }
      return
    }
    route(target, root: root, vault: vault)
  }

  // Called when the folder opens, the window comes to the front or the app is unlocked: a waiting address is taken
  // up once, by the window in front, and dropped when it has waited too long.
  static func resume(
    receivedBy vault: VaultController, shared: VaultShared = .app, now: Date = Date()
  ) {
    guard let waiting = pending else { return }
    guard now < waiting.expires else {
      pending = nil
      return
    }
    guard shared.front === vault, let root = vault.root, !AppLock.shared.policy.locked else { return }
    pending = nil
    guard let target = NotescraftAddress.parse(waiting.url) else { return }
    route(target, root: root, vault: vault)
  }

  private static func route(_ target: NotescraftAddress.Target, root: URL, vault: VaultController) {
    Task {
      let found: URL? = await Task.detached(priority: .userInitiated) {
        if let notebook = target.notebook {
          return QuickFind.resolve(document: notebook, lastPath: target.path ?? "", root: root)
        }
        guard let path = target.path, let file = NotescraftAddress.contained(path, in: root),
          FileManager.default.fileExists(atPath: file.path)
        else { return nil }
        return file
      }.value
      guard let found else {
        vault.error = tr("This link points to a notebook that is not in the storage folder.")
        return
      }
      await vault.open(entry(for: found)) { _ in target.page.map { max(0, $0 - 1) } }
    }
  }

  // The address of a page of an open notebook, on the clipboard. The path is only put in when the notebook is in
  // the storage folder: an address the app would refuse is not made.
  static func copyLink(to session: VaultSession, root: URL?, page: Int) {
    let notebook = session.document.package.notebook.id
    var path: String?
    if let root, session.url.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/") {
      path = QuickFind.relativePath(of: session.url, in: root)
    }
    guard let url = NotescraftAddress.make(notebook: notebook, path: path, page: page) else { return }
    #if os(iOS)
      UIPasteboard.general.url = url
    #else
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(url.absoluteString, forType: .string)
    #endif
  }
}

extension VaultController {
  // Follows a link to another document of the storage folder, to the page it names, wherever that is now. False
  // when the document is gone. The Back pill leads to `page` of the document the link is in.
  func follow(_ target: LinkTarget, from page: UUID) async -> Bool {
    guard let id = target.document, let path = target.path, let root, let current = active else { return false }
    let origin = AddressLinks.entry(for: current.url)
    let found = await Task.detached(priority: .userInitiated) {
      QuickFind.resolve(document: id, lastPath: path, root: root)
    }.value
    guard let found else { return false }
    await open(AddressLinks.entry(for: found)) { pages in
      target.page.flatMap { id in pages.firstIndex { $0.id == id } }
    }
    if active?.url.vaultPath == found.vaultPath {
      linkReturn = LinkReturn(document: origin, page: page, shownIn: found.vaultPath)
    }
    return true
  }

  func goBackFromLink() async {
    guard let back = linkReturn else { return }
    linkReturn = nil
    guard let entry = back.document ?? active.map({ AddressLinks.entry(for: $0.url) }) else { return }
    await open(entry) { pages in pages.firstIndex { $0.id == back.page } }
  }
}
