import NoteCraftCore
import SwiftUI

// "Open quickly": a few letters find a document of the storage folder, Return (or a tap) opens it as a tab. The
// folder is indexed off the main actor when the sheet appears, and each change of the query is ranked off it too,
// so typing stays instant with thousands of files.
struct OpenQuicklySheet: View {
  let root: URL
  let onOpen: (VaultEntry) -> Void
  @State private var query = ""
  @State private var items: [QuickItem] = []
  @State private var results: [QuickItem] = []
  @State private var indexing = true
  @State private var rankGeneration = 0
  @Environment(\.dismiss) private var dismiss
  @FocusState private var focused: Bool

  private func rank() {
    rankGeneration += 1
    let generation = rankGeneration
    let snapshot = items
    let text = query
    Task {
      let ranked = await Task.detached(priority: .userInitiated) {
        QuickFind.rank(snapshot, query: text)
      }.value
      if generation == rankGeneration { results = ranked }
    }
  }

  private func open(_ item: QuickItem) {
    onOpen(item.entry)
    dismiss()
  }

  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        TextField("Open quickly", text: $query)
          .textFieldStyle(.roundedBorder)
          .autocorrectionDisabled()
          .submitLabel(.go)
          .focused($focused)
          .accessibilityIdentifier("openQuicklyField")
          .onSubmit { if let first = results.first { open(first) } }
          .padding(.horizontal, 20)
          .padding(.vertical, 12)
        List {
          if results.isEmpty {
            Text(indexing && items.isEmpty ? "Looking through the storage folder…" : "No document matches.")
              .foregroundStyle(.secondary)
          }
          ForEach(results) { item in
            Button {
              open(item)
            } label: {
              HStack(spacing: 12) {
                Symbol(Self.symbol(item.entry.kind)).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                  Text(item.entry.title).lineLimit(1)
                  if item.path != item.entry.title {
                    Text(item.path).font(.theme(.caption)).foregroundStyle(.secondary).lineLimit(1)
                  }
                }
                Spacer(minLength: 0)
              }
              .frame(minHeight: 44)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("openQuicklyResult")
          }
        }
        .listStyle(.plain)
      }
      .navigationTitle(tr("Open quickly"))
      #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
    .frame(minWidth: 380, minHeight: 460).themedSheet()
    .task {
      let folder = root
      items = await Task.detached(priority: .userInitiated) { QuickFind.index(root: folder) }.value
      indexing = false
      rank()
    }
    .onChange(of: query) { rank() }
    .onAppear { focused = true }
  }

  private static func symbol(_ kind: VaultEntryKind) -> String {
    switch kind {
    case .pdf: "doc.richtext"
    case .markdown: "text.alignleft"
    case .whiteboard: "square.dashed"
    default: "book.closed"
    }
  }
}
