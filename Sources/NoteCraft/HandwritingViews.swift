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

// The pages a search of the library found by their handwriting, above the documents it found by name.
struct HandwritingHits: View {
  let vault: VaultController
  let query: String
  let hits: [HandwritingHit]

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("In your handwriting").font(.theme(17, .semibold))
      LazyVStack(spacing: 0) {
        ForEach(hits) { hit in
          Button {
            Task { await vault.open(hit, query: query) }
          } label: {
            HStack(spacing: 14) {
              Symbol("scribble").font(.theme(20)).foregroundStyle(Color.theme(.accent)).frame(width: 30)
              VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                  Text(hit.title).font(.theme(15, .medium)).lineLimit(1)
                  Text("Page \(hit.pageNumber)").foregroundStyle(Color.theme(.textSecondary))
                  if !hit.sure {
                    Text("Possible match").foregroundStyle(Color.theme(.textSecondary))
                  }
                }
                Text(hit.snippet).foregroundStyle(Color.theme(.textSecondary)).lineLimit(1)
              }.font(.theme(13))
              Spacer(minLength: 0)
            }.padding(.vertical, 10).frame(minHeight: 44).contentShape(Rectangle())
          }.buttonStyle(.plain).accessibilityIdentifier("handwritingHit").disabled(vault.busy)
          Divider().overlay(Color.theme(.separator))
        }
      }
      Text("Handwriting is found in notebooks you have opened on this device.")
        .font(.theme(12)).foregroundStyle(Color.theme(.textSecondary))
    }.padding(.bottom, 28).frame(maxWidth: .infinity, alignment: .leading)
  }
}
