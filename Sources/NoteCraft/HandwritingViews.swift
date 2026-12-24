import NoteCraftCore
import SwiftUI

// Under the search of a document: what is not searchable yet, and that handwriting nobody could read is
// not found. A view of its own, so a page that was read redraws this line and not the workspace.
struct HandwritingSearchStatus: View {
  let index: HandwritingIndex
  let session: VaultSession
  let nothingFound: Bool

  var body: some View {
    let progress = index.progress[session.id] ?? .init()
    VStack(alignment: .leading, spacing: 4) {
      if progress.waiting > 0 {
        HStack(spacing: 6) {
          ProgressView().controlSize(.mini)
          Text("Reading handwriting, pages left: \(progress.waiting)")
        }.accessibilityElement(children: .combine).accessibilityIdentifier("handwritingWaiting")
      } else if nothingFound {
        Text("Words in unclear handwriting may be missing here.")
      }
      if progress.failed > 0 {
        Text("Pages with handwriting that could not be read: \(progress.failed)")
      }
    }.font(.theme(.caption)).foregroundStyle(.secondary)
  }
}
