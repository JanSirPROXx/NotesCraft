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
  // An address that came while the app was locked. It is opened once the app is unlocked, not dropped.
  private static var pending: URL?

  // The entry a document is opened with: its real kind (a whiteboard, a PDF, Markdown), read from the file.
  static func entry(for url: URL) -> VaultEntry {
    VaultEntry(
      url: url, kind: QuickFind.kind(of: url), title: url.deletingPathExtension().lastPathComponent,
      modified: (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        ?? Date())
  }

  // Every window receives an address; only the one in front acts on it, once.
  static func open(_ url: URL, receivedBy vault: VaultController, shared: VaultShared = .app) {
    guard shared.front === vault else { return }
    guard NotescraftAddress.parse(url) != nil else { return }
    if AppLock.shared.policy.locked {
      pending = url
      return
    }
    guard let target = NotescraftAddress.parse(url), let root = vault.root else { return }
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
      await vault.open(entry(for: found))
      if let page = target.page, let session = vault.active {
        let last = max(0, session.document.package.notebook.pages.count - 1)
        session.currentPageIndex = min(max(0, page - 1), last)
      }
    }
  }

  // Called when the app is unlocked: an address that waited for it is opened now.
  static func resume(receivedBy vault: VaultController, shared: VaultShared = .app) {
    guard !AppLock.shared.policy.locked, let url = pending else { return }
    pending = nil
    open(url, receivedBy: vault, shared: shared)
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
