import Foundation
import NoteCraftCore
import Observation
import SwiftUI

#if os(iOS)
  import UIKit
#endif

// What a new window opens: a document of a storage folder, or its library when there is no path.
// The `id` makes two requests for the same document two windows, which is what "new window" means.
struct WindowRequest: Codable, Hashable {
  var id = UUID()
  var storageID: UUID?
  var path: String?
}

// What the windows of the app have in common. Each window has a `VaultController` of its own (its
// storage folder, tabs, library folder); a document that is open in two of them is one `VaultSession`,
// so there is one truth, one undo history and one save. Nothing is counted: which documents are open
// is what the windows hold at the moment.
@MainActor @Observable final class VaultShared {
  static let app = VaultShared()
  // One reader and writer for all windows. `PackageStore` remembers what it last wrote of a package to
  // write only what changed: two of them would each believe an outdated state.
  @ObservationIgnored let files = VaultFiles()
  @ObservationIgnored let packages = PackageStore()

  private struct Window { weak var vault: VaultController? }
  @ObservationIgnored private var registered: [Window] = []
  // The window used last: it shows what concerns the whole app (recovered writing), and its tabs are
  // the ones that come back when nothing is known about a window.
  private(set) var frontID: UUID?
  // Only the first window of a start takes over what was open when the app went away.
  @ObservationIgnored var hasRestored = false
  // Windows that are moving, renaming or deleting files: nobody saves into a path that is on the move.
  @ObservationIgnored private var managers: Set<UUID> = []

  var windows: [VaultController] { registered.compactMap(\.vault) }
  var front: VaultController? { windows.first { $0.windowID == frontID } ?? windows.last }
  var sessions: [VaultSession] {
    var seen: Set<UUID> = []
    return windows.flatMap(\.sessions).filter { seen.insert($0.id).inserted }
  }
  var isManaging: Bool { !managers.isEmpty }

  func add(_ vault: VaultController) {
    registered.removeAll { $0.vault == nil }
    registered.append(Window(vault: vault))
  }
  // Keeps the window's state until its scene is gone: SwiftUI may drop the view first, and with it
  // what was not saved yet.
  @ObservationIgnored private var kept: [UUID: VaultController] = [:]
  func keep(_ vault: VaultController) {
    kept[vault.windowID] = vault
    #if os(iOS)
      followScenes()
    #endif
  }
  #if os(iOS)
    @ObservationIgnored private var followingScenes = false
    private func followScenes() {
      guard !followingScenes else { return }
      followingScenes = true
      NotificationCenter.default.addObserver(
        forName: UIScene.didDisconnectNotification, object: nil, queue: .main
      ) { [weak self] note in
        // Delivered on the main queue, where the scene belongs.
        nonisolated(unsafe) let note = note
        MainActor.assumeIsolated {
          guard let self, let scene = note.object as? UIScene,
            let vault = self.kept.values.first(where: { $0.scene === scene })
          else { return }
          RecoveryCopies.shared.runWhileLeaving { await vault.windowClosed() }
        }
      }
    }
  #endif
  func remove(_ vault: VaultController) {
    kept[vault.windowID] = nil
    registered.removeAll { $0.vault == nil || $0.vault === vault }
    managers.remove(vault.windowID)
    if frontID == vault.windowID { frontID = registered.last?.vault?.windowID }
  }
  func used(_ vault: VaultController) {
    if frontID != vault.windowID { frontID = vault.windowID }
  }
  func setManaging(_ vault: VaultController, _ on: Bool) {
    if on { managers.insert(vault.windowID) } else { managers.remove(vault.windowID) }
  }

  func session(at path: String) -> VaultSession? { sessions.first { $0.url.vaultPath == path } }
  func isOpen(_ session: VaultSession) -> Bool { sessions.contains { $0 === session } }
  // The other windows that show the same storage folder.
  func neighbours(of vault: VaultController) -> [VaultController] {
    windows.filter { $0 !== vault && $0.root != nil && $0.root?.vaultPath == vault.root?.vaultPath }
  }
}

// The state of every window that was open, by the key the system keeps with the window
// (`@SceneStorage`). A window the person closed never asks for its state again, so only the latest few
// are kept.
struct WindowStates: Codable, Equatable {
  struct Entry: Codable, Equatable {
    var state: OpenState
    var date: Date
  }
  static let kept = 12
  private(set) var entries: [String: Entry] = [:]

  subscript(key: String) -> OpenState? { entries[key]?.state }
  mutating func set(_ state: OpenState, for key: String, at date: Date) {
    entries[key] = Entry(state: state, date: date)
    guard entries.count > Self.kept else { return }
    let latest = entries.sorted { $0.value.date > $1.value.date }.prefix(Self.kept)
    entries = Dictionary(uniqueKeysWithValues: latest.map { ($0.key, $0.value) })
  }
}

// Offers "Open in New Window" where the device has several windows (iPad and Mac).
struct NewWindowButton: View {
  let request: () -> WindowRequest
  @Environment(\.supportsMultipleWindows) private var supported
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    if supported {
      Button("Open in New Window", systemImage: Icon.name("macwindow.badge.plus")) {
        openWindow(id: Self.windowID, value: request())
      }.accessibilityIdentifier("openInNewWindow")
    }
  }
  static let windowID = "notes"
}

#if os(iOS)
  // Tells which window scene the content is in, so that its end is noticed: SwiftUI reports a window
  // that goes to the background, but not one that is closed.
  struct WindowSceneReader: UIViewRepresentable {
    let found: (UIWindowScene) -> Void

    final class Probe: UIView {
      var found: ((UIWindowScene) -> Void)?
      override func didMoveToWindow() {
        super.didMoveToWindow()
        if let scene = window?.windowScene { found?(scene) }
      }
    }
    func makeUIView(context: Context) -> Probe {
      let probe = Probe()
      probe.isUserInteractionEnabled = false
      probe.found = found
      return probe
    }
    func updateUIView(_ probe: Probe, context: Context) { probe.found = found }
  }
#endif
