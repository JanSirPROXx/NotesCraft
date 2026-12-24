import NoteCraftCore
import SwiftUI

// What the menu bar and the hardware-keyboard shortcut overlay (hold ⌘ on iPad) can do in the
// notebook that is in front. The workspace publishes it as a focused scene value, so with several
// notebooks or windows the shortcut always reaches the one being used.
// A step of zoom asked for from outside the notebook view (⌘+ and ⌘−); a new `id` is a new request.
struct ZoomRequest: Equatable {
  var id = 0
  var factor = 1.0
}

struct WorkspaceActions {
  struct ToolEntry: Identifiable {
    var tool: InkTool
    var title: String
    var id: InkTool { tool }
  }
  var tools: [ToolEntry]
  var selectTool: (InkTool) -> Void
  var toggleEraser: () -> Void
  var previousPage: () -> Void
  var nextPage: () -> Void
  var addPage: () -> Void
  var openQuickly: () -> Void
  var fitToWidth: () -> Void
  var zoomBy: (Double) -> Void
  var canGoBack: Bool
  var canGoForward: Bool
}

private struct WorkspaceActionsKey: FocusedValueKey {
  typealias Value = WorkspaceActions
}

extension FocusedValues {
  var workspaceActions: WorkspaceActions? {
    get { self[WorkspaceActionsKey.self] }
    set { self[WorkspaceActionsKey.self] = newValue }
  }
}

#if DEBUG && targetEnvironment(macCatalyst)
  // The Mac App Store screenshots are the window at 2x, which a screen capture of a background app
  // cannot give: this draws the key window into /private/tmp/notecraft-shots/<n>.png (the debug entitlements
  // allow exactly that folder).
  enum WindowSnapshot {
    @MainActor static func save() {
      let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      guard let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first
      else { return }
      let format = UIGraphicsImageRendererFormat()
      format.scale = 2
      format.opaque = true
      let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
        window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
      }
      let folder = URL(fileURLWithPath: "/private/tmp/notecraft-shots", isDirectory: true)
      try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let count = (try? FileManager.default.contentsOfDirectory(atPath: folder.path).count) ?? 0
      try? image.pngData()?.write(to: folder.appendingPathComponent("\(count + 1).png"))
    }
  }
#endif

struct WorkspaceCommands: Commands {
  @FocusedValue(\.workspaceActions) private var actions

  var body: some Commands {
    CommandGroup(after: .newItem) {
      Button("Open Quickly") { actions?.openQuickly() }
        .keyboardShortcut("k", modifiers: .command)
        .disabled(actions == nil)
    }
    #if DEBUG && targetEnvironment(macCatalyst)
      CommandMenu("Debug") {
        Button("Save Window Snapshot") { WindowSnapshot.save() }
          .keyboardShortcut("9", modifiers: [.command, .option, .shift])
      }
    #endif
    CommandMenu("Tools") {
      // ⌘1…⌘9 in toolbar order; unmodified letters would collide with typing into text boxes.
      ForEach(Array((actions?.tools ?? []).enumerated()), id: \.element.id) { index, entry in
        if index < 9, let key = "123456789".dropFirst(index).first {
          Button(entry.title) { actions?.selectTool(entry.tool) }
            .keyboardShortcut(KeyEquivalent(key), modifiers: .command)
        }
      }
      Divider()
      Button("Switch to Eraser") { actions?.toggleEraser() }
        .keyboardShortcut("e", modifiers: .command)
        .disabled(actions == nil)
    }
    CommandMenu("Page") {
      Button("Previous Page") { actions?.previousPage() }
        .keyboardShortcut("[", modifiers: .command)
        .disabled(actions?.canGoBack != true)
      Button("Next Page") { actions?.nextPage() }
        .keyboardShortcut("]", modifiers: .command)
        .disabled(actions?.canGoForward != true)
      Divider()
      Button("Fit to Width") { actions?.fitToWidth() }
        .keyboardShortcut("0", modifiers: .command)
        .disabled(actions == nil)
      Button("Zoom In") { actions?.zoomBy(1.25) }
        .keyboardShortcut("+", modifiers: .command)
        .disabled(actions == nil)
      Button("Zoom Out") { actions?.zoomBy(0.8) }
        .keyboardShortcut("-", modifiers: .command)
        .disabled(actions == nil)
      Divider()
      Button("Quick note") { QuickNoteRequest.shared.ask() }
        .keyboardShortcut("n", modifiers: [.command, .option])
      Button("Add Page") { actions?.addPage() }
        .keyboardShortcut("n", modifiers: [.command, .shift])
        .disabled(actions == nil)
    }
  }
}
