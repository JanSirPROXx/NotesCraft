import SwiftUI

// Draws its content again only when `key` changed, or on every update while `always` holds (a popover
// of the content is open and shows state of its own). SwiftUI otherwise re-evaluates and compares
// every bar of the workspace for each stroke, although a stroke changes nothing they show: that was
// about half of the main thread's work per stroke. `key` has to hold every value the content shows;
// a value that is missing stays as it was until something in the key changes.
struct RedrawGate<Key: Equatable, Content: View>: View, Equatable {
  let key: Key
  var always = false
  // Gets the key: what the content shows comes from it, not from the owner's observed state, whose
  // every change (a stroke changes the document and the undo history) would draw it again past
  // the gate.
  @ViewBuilder let content: (Key) -> Content

  var body: some View { content(key) }

  nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
    MainActor.assumeIsolated { !lhs.always && !rhs.always && lhs.key == rhs.key }
  }
}
