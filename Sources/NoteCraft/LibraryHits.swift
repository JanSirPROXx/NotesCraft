import NoteCraftCore
import SwiftUI

// What a search of the library found inside the documents of the storage folder, above the documents of the
// folder that is shown. One block per document: its name, and the pages with the words around the match.
struct LibraryHits: View {
  let vault: VaultController
  let query: String
  let hits: [LibraryHit]
  @State private var whole: Set<String> = []
  // More pages than this are behind "Show all pages", so that one long document does not hide the others.
  private static let shown = 3

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("In your documents").font(.theme(17, .semibold))
      LazyVStack(alignment: .leading, spacing: 0) {
        ForEach(hits) { hit in
          document(hit)
          let pages = whole.contains(hit.path) ? hit.pages : Array(hit.pages.prefix(Self.shown))
          ForEach(pages) { page in row(page, of: hit) }
          if hit.pages.count > pages.count {
            Button {
              whole.insert(hit.path)
            } label: {
              Text("Show all pages (\(hit.pages.count))").font(.theme(13, .medium))
                .foregroundStyle(Color.theme(.accent)).padding(.leading, 44).frame(minHeight: 44)
                .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("libraryHitAll")
          }
          Divider().overlay(Color.theme(.separator))
        }
      }
    }.padding(.bottom, 28).frame(maxWidth: .infinity, alignment: .leading)
      .onChange(of: query) { whole = [] }
  }

  private func document(_ hit: LibraryHit) -> some View {
    Button {
      Task { await vault.open(hit, at: hit.pages.first, query: query) }
    } label: {
      HStack(spacing: 14) {
        Symbol(icon(hit)).font(.theme(18)).foregroundStyle(Color.theme(.accent)).frame(width: 30)
        Text(hit.title).font(.theme(15, .semibold)).lineLimit(1)
        if let folder = folder(hit) {
          Text(folder).font(.theme(13)).foregroundStyle(Color.theme(.textSecondary)).lineLimit(1).truncationMode(.head)
        }
        Spacer(minLength: 0)
      }.frame(minHeight: 44).contentShape(Rectangle())
    }.buttonStyle(.plain).disabled(vault.busy).accessibilityIdentifier("libraryHitDocument")
  }
  private func row(_ page: LibraryHit.Page, of hit: LibraryHit) -> some View {
    Button {
      Task { await vault.open(hit, at: page, query: query) }
    } label: {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        if let number = page.number {
          Text("Page \(number)").foregroundStyle(Color.theme(.textSecondary)).monospacedDigit()
        }
        snippet(page).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
        switch page.source {
        case .text: EmptyView()
        case .handwriting: Text("Handwriting").foregroundStyle(Color.theme(.textSecondary))
        case .possible: Text("Possible match").foregroundStyle(Color.theme(.textSecondary))
        }
      }.font(.theme(13)).padding(.leading, 44).padding(.vertical, 8).frame(minHeight: 44)
        .contentShape(Rectangle())
    }.buttonStyle(.plain).disabled(vault.busy).accessibilityIdentifier("libraryHit")
  }
  private func snippet(_ page: LibraryHit.Page) -> Text {
    var text = AttributedString(page.before)
    guard !page.match.isEmpty else { return Text(text) }
    if !page.before.isEmpty { text += AttributedString(" ") }
    var match = AttributedString(page.match)
    match.inlinePresentationIntent = .stronglyEmphasized
    match.backgroundColor = Color.theme(.accent).opacity(0.22)
    text += match
    if !page.after.isEmpty { text += AttributedString(" " + page.after) }
    return Text(text)
  }
  private func icon(_ hit: LibraryHit) -> String {
    switch (hit.path as NSString).pathExtension.lowercased() {
    case "pdf": "doc.richtext"
    case "notecraft": "book.closed"
    default: "doc.text"
    }
  }
  // Where the document is, when it is not at the top of the storage folder.
  private func folder(_ hit: LibraryHit) -> String? {
    let folder = (hit.path as NSString).deletingLastPathComponent
    return folder.isEmpty ? nil : folder
  }
}

// How far the texts of the storage folder are read. A view of its own: a document that was read redraws this
// line and not the form.
struct LibraryIndexStatus: View {
  let index: LibraryIndex

  var body: some View {
    let progress = index.progress
    if progress.total > 0 {
      VStack(alignment: .leading, spacing: 4) {
        Text("Documents ready for search: \(progress.done) of \(progress.total)")
        if progress.elsewhere > 0 { Text("Not downloaded to this device: \(progress.elsewhere)") }
        if progress.unread > 0 { Text("Could not be read: \(progress.unread)") }
      }.font(.theme(.caption)).foregroundStyle(.secondary).accessibilityIdentifier("libraryIndexStatus")
    }
  }
}
