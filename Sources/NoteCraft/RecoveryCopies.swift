import Foundation
import NoteCraftCore
import Observation
#if os(iOS)
  import UIKit
#endif

// The app's side of recovery copies (Core: `RecoveryStore`). A copy is written when a save of a document
// fails and when the app leaves the foreground with a document that is still unsaved; a normal save that
// succeeds removes it. Writing costs nothing while saves succeed: nothing is encoded then.
//
// Writes of one document are queued and run one after the other, so the last capture is the one that
// stays on disk, whatever the order the tasks were started in. A copy belongs to the open document
// (`VaultSession`) that made it, not to the path: only a save of that very document replaces or removes
// it. A copy an earlier run left stays until the person restores or deletes it, also when they open and
// save the document it came from. The pen is not waited for when the app
// is leaving the foreground: the system gives a few seconds and a copy written then is the whole point.
@MainActor @Observable final class RecoveryCopies {
  // A variable so that a test can keep its copies apart from the app's.
  static var shared = RecoveryCopies()

  // A copy that is offered to the person, and whether the sheet that offers them is up.
  private(set) var offered: [RecoveryCopy] = []
  var offerVisible = false
  // Where a failure of the copies is reported (the vault shows it like a failed save).
  @ObservationIgnored var onError: ((String) -> Void)?

  @ObservationIgnored let store: RecoveryStore
  // The documents that have a copy on disk, so a successful save knows whether there is one to remove.
  @ObservationIgnored private var known: Set<String> = []
  @ObservationIgnored private var pending: [String: Job] = [:]
  @ObservationIgnored private var writers: [String: Task<Void, Never>] = [:]
  // How many windows are leaving the foreground at the moment; each one ends its own.
  @ObservationIgnored private var leaving = 0
  private var leavingForeground: Bool { leaving > 0 }
  // What was offered since the app was started: "Done" means later, not at every return to the library.
  @ObservationIgnored private var seen: Set<String> = []

  private struct Job {
    enum Action {
      case write(RecoveryInfo, @Sendable (URL) throws -> Void)
      case remove
    }
    let action: Action
    // A capture made while a save fails: it waits for a pause in the writing, like the autosave does.
    let waitsForPen: Bool
  }

  init(store: RecoveryStore? = nil) {
    self.store = store ?? RecoveryStore(root: Self.defaultRoot)
  }

  // In the app's own container, not in the storage folder: copies stay out of the library and iCloud.
  static var defaultRoot: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("NotesCraft/Recovery", isDirectory: true)
  }

  // MARK: capturing

  // A save of the document failed: keep what it holds now.
  func failed(_ session: VaultSession, storageID: String?) {
    guard let capture = Self.capture(session, storageID: storageID) else { return }
    enqueue(capture.key, Job(action: capture.action, waitsForPen: !leavingForeground))
  }

  // A save succeeded: the copy of the document is older than what is on disk now, so it goes.
  func saved(_ session: VaultSession) {
    let key = Self.key(session)
    guard known.contains(key) || writers[key] != nil else { return }
    known.remove(key)
    enqueue(key, Job(action: .remove, waitsForPen: false))
  }

  static func key(_ session: VaultSession) -> String { session.id.uuidString }

  // Runs what must finish when the app leaves the foreground (the saves, then the copies). The system is
  // asked for the time before the work starts: asked afterwards, it may already have suspended the app.
  func runWhileLeaving(_ work: @escaping @MainActor () async -> Void) {
    leaving += 1
    #if os(iOS)
      // The task is ended when the time runs out too: the system ends an app that still holds one then.
      let time = BackgroundTime()
      time.begin("NotesCraft leaving")
      Task {
        await work()
        leaving -= 1
        time.end()
      }
    #else
      Task {
        await work()
        leaving -= 1
      }
    #endif
  }

  // Every document that is still unsaved when the app leaves the foreground gets a copy; the pen is not
  // waited for here (the system gives a few seconds, and a copy then is the point of it).
  func leaving(_ sessions: [VaultSession], storageID: String?, all: Bool = false) async {
    var keys: [String] = []
    for session in sessions where session.dirty || all {
      guard let capture = Self.capture(session, storageID: storageID) else { continue }
      enqueue(capture.key, Job(action: capture.action, waitsForPen: false))
      keys.append(capture.key)
    }
    for key in keys { await writers[key]?.value }
  }

  // MARK: offering

  // Lists the copies when a storage is opened and when the library comes back to the front. The copy of a
  // document that is still open is the live document's own, and is not offered. A copy from another
  // storage waits until that storage is open.
  func offer(open sessions: [VaultSession], storageID: String?) async {
    guard writers.isEmpty else { return }
    let copies = await store.list()
    let open = Set(sessions.map(Self.key))
    offered = copies.filter { copy in
      guard !open.contains(copy.id) else { return false }
      guard let stored = copy.info?.storageID else { return true }
      return stored == storageID
    }
    if offered.contains(where: { !seen.contains($0.id) }) { offerVisible = true }
    seen.formUnion(offered.map(\.id))
  }

  // MARK: acting on a copy

  // Saves the copy as a new document next to the original, or in the current folder when the original's
  // folder is gone. The name is free (the original is never overwritten). The copy is removed once the
  // new document is there.
  func restore(_ copy: RecoveryCopy, vault: VaultController) async {
    await writers[copy.id]?.value
    let isPackage = Self.isDirectory(copy.content)
    let original = copy.info.map { URL(fileURLWithPath: $0.originalPath) }
    guard let folder = Self.folder(for: original, vault: vault) else { return }
    let originalExtension = original?.pathExtension ?? ""
    let ext = isPackage ? "notecraft" : (originalExtension.isEmpty ? "md" : originalExtension)
    let title = copy.info?.title ?? tr("Recovered document")
    let destination = await vault.files.availableURL(in: folder, title: tr("\(title) recovered"), extension: ext)
    do {
      try await store.restore(copy, to: destination)
      // A copy holds the writing. The sound of its recordings is still in the document it was made from,
      // if that is there.
      if isPackage, let original {
        let sound = original.pathExtension.lowercased() == "pdf" ? LibraryListing.sidecar(of: original) : original
        await Task.detached { try? RecordingFiles.copyAll(from: sound, to: destination) }.value
      }
      try await store.remove(key: copy.id)
      known.remove(copy.id)
      offered.removeAll { $0.id == copy.id }
      offerVisible = !offered.isEmpty
      await vault.refresh()
      let candidates = try await vault.files.list(destination.deletingLastPathComponent())
      if let entry = candidates.first(where: { $0.url.vaultPath == destination.vaultPath }) {
        await vault.open(entry)
      }
    } catch {
      vault.error = error.localizedDescription
    }
  }

  // Removes a copy the person chose to delete (they are asked first, in the sheet).
  func delete(_ copy: RecoveryCopy) async {
    known.remove(copy.id)
    enqueue(copy.id, Job(action: .remove, waitsForPen: false))
    await writers[copy.id]?.value
    offered.removeAll { $0.id == copy.id }
    offerVisible = !offered.isEmpty
  }

  #if DEBUG
    // What an earlier run of the app leaves when it could not save: UI tests start with it.
    func leaveCopy(title: String, storageID: String?) async {
      var package = NotebookPackage(notebook: Notebook(title: title))
      package.notebook.pages[0].texts = [TextBox(origin: Point(60, 80), text: "Written offline")]
      let session = VaultSession(
        url: URL(fileURLWithPath: "/gone/\(title).notecraft"), kind: .notebook, package: package)
      await leaving([session], storageID: storageID, all: true)
    }
  #endif

  // MARK: queue

  private func enqueue(_ key: String, _ job: Job) {
    pending[key] = job
    guard writers[key] == nil else { return }
    writers[key] = Task {
      while let next = pending.removeValue(forKey: key) {
        if next.waitsForPen, !leavingForeground {
          await InkActivity.shared.idle(grace: .seconds(1), maxWait: .seconds(10))
        }
        do {
          switch next.action {
          case .write(let info, let write):
            try await store.write(key: key, info: info, writeContent: write)
            known.insert(key)
          case .remove:
            try await store.remove(key: key)
          }
        } catch {
          onError?(error.localizedDescription)
        }
      }
      writers[key] = nil
    }
  }

  // The copy a document needs now, or nil for an image, which has nothing to keep. A PDF is kept as the
  // notebook it is edited as, with its pages, the ink and what was filled in; that is what is restored,
  // since the PDF itself may be the file that could not be written.
  private struct Capture {
    let key: String
    let action: Job.Action
  }
  private static func capture(_ session: VaultSession, storageID: String?) -> Capture? {
    let kind: String
    let write: @Sendable (URL) throws -> Void
    switch session.entryKind {
    case .markdown:
      let text = session.markdown
      kind = "markdown"
      write = { try Data(text.utf8).write(to: $0) }
    case .notebook, .whiteboard, .pdf:
      let package = session.document.package
      kind = session.entryKind == .whiteboard ? "whiteboard" : session.entryKind == .pdf ? "pdf" : "notebook"
      write = { try package.fileWrapper().write(to: $0, options: .atomic, originalContentsURL: nil) }
    case .image, .folder, .other:
      return nil
    }
    let info = RecoveryInfo(
      originalPath: session.url.vaultPath, storageID: storageID, title: session.title, date: .now,
      kind: kind)
    return Capture(key: key(session), action: .write(info, write))
  }

  private static func isDirectory(_ url: URL) -> Bool {
    (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
  }

  // The original's folder when it is still there and inside the open storage; the storage's folder
  // otherwise.
  private static func folder(for original: URL?, vault: VaultController) -> URL? {
    if let original, let root = vault.root {
      let parent = original.deletingLastPathComponent()
      var isFolder: ObjCBool = false
      let inside = parent.vaultPath == root.vaultPath || parent.vaultPath.hasPrefix(root.vaultPath + "/")
      if inside, FileManager.default.fileExists(atPath: parent.path, isDirectory: &isFolder), isFolder.boolValue {
        return parent
      }
    }
    return vault.folder ?? vault.root
  }
}

#if os(iOS)
  // The time the system gives an app that leaves the foreground, given back exactly once.
  @MainActor private final class BackgroundTime {
    private var task = UIBackgroundTaskIdentifier.invalid
    func begin(_ name: String) {
      task = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
        MainActor.assumeIsolated { self?.end() }
      }
    }
    func end() {
      guard task != .invalid else { return }
      UIApplication.shared.endBackgroundTask(task)
      task = .invalid
    }
  }
#endif
