import NoteCraftCore
import SwiftUI

// The outline a person keeps for a notebook: a compact list in the page sidebar, and an editable section in
// the navigator beside bookmarks and the PDF's own contents. Every change is one pure transform of the entries
// (`Outline` in NoteCraftCore), so the navigator can show it at once and the document gets the same result.

typealias OutlineChange = ([OutlineEntry]) -> [OutlineEntry]

enum OutlineSupport {
  // The title a new entry gets: typed text first. Without it, the top line of the handwriting (`reading`), if
  // every word of that line was read with certainty. Otherwise "Page N". What a strip of tape hides is not given
  // away: the title shows in the sidebar and in an exported PDF.
  static func proposedTitle(for page: Page, number: Int, reading: [[HandwrittenWord]] = []) -> String {
    let covers = page.strokes.filter(\.isCover)
    let reading = HandwritingText.uncovered(reading, under: page.strokes)
    let typed = page.texts.filter { text in
      let box = text.layoutBounds
      return !covers.contains { $0.tapeCovers(Point(box.x + box.width / 2, box.y + box.height / 2)) }
    }.sorted { ($0.origin.y, $0.origin.x) < ($1.origin.y, $1.origin.x) }
      .map(\.text).first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    if typed == nil, let top = reading.first, !top.isEmpty, top.allSatisfy(\.sure) {
      return Outline.proposedTitle(firstText: HandwritingText.plain([top]), pageNumber: number)
    }
    return Outline.proposedTitle(firstText: typed, pageNumber: number)
  }

  // Empty outlines are stored as no outline at all, so a notebook without one is unchanged on disk.
  static func stored(_ entries: [OutlineEntry]) -> [OutlineEntry]? {
    entries.isEmpty ? nil : entries
  }

  // Page numbers by page id, built once per redraw (a long notebook has hundreds of pages).
  static func numbers(_ pages: [Page]) -> [UUID: Int] {
    var result: [UUID: Int] = [:]
    result.reserveCapacity(pages.count)
    for (i, p) in pages.enumerated() { result[p.id] = i + 1 }
    return result
  }
}

// Rows of the outline in the sidebar: a tap goes to the page, long press offers the same edits as the navigator.
struct OutlineSidebarList: View {
  let entries: [OutlineEntry]
  let pages: [Page]
  let current: Int
  let onOpen: (Int) -> Void
  let onChange: (@escaping OutlineChange) -> Void
  @State private var renaming: OutlineEntry?
  @State private var draft = ""

  var body: some View {
    let numbers = OutlineSupport.numbers(pages)
    VStack(alignment: .leading, spacing: 2) {
      Text("Outline").font(.theme(.caption)).foregroundStyle(.secondary).padding(.bottom, 4)
        .accessibilityAddTraits(.isHeader)
      ForEach(entries) { entry in
        let number = numbers[entry.page]
        Button {
          if let number { onOpen(number - 1) }
        } label: {
          HStack(spacing: 6) {
            Text(entry.title).font(.theme(.footnote)).lineLimit(2).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if let number { Text("\(number)").font(.theme(.caption2)).foregroundStyle(.secondary) }
          }
          .padding(.leading, CGFloat(entry.level) * 12)
          .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(number == nil)
        .accessibilityIdentifier("outlineSidebarEntry")
        .contextMenu { OutlineEntryMenu(entry: entry, onChange: onChange) { renaming = entry; draft = entry.title } }
      }
    }
    .alert("Rename entry", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
      TextField("Title", text: $draft)
      Button("Cancel", role: .cancel) {}
      Button("Rename") {
        if let entry = renaming {
          let number = numbers[entry.page] ?? 1
          let title = draft
          onChange { Outline.renaming($0, id: entry.id, to: title, pageNumber: number) }
        }
      }
    }
  }
}

// The actions for one entry, used by the sidebar menu and the navigator's context menu.
struct OutlineEntryMenu: View {
  let entry: OutlineEntry
  let onChange: (@escaping OutlineChange) -> Void
  let onRename: () -> Void

  var body: some View {
    Button("Rename", systemImage: Icon.name("pencil"), action: onRename)
    Button("Move up", systemImage: Icon.name("arrow.up")) {
      onChange { entries in
        guard let i = entries.firstIndex(where: { $0.id == entry.id }), i > 0 else { return entries }
        return Outline.moving(entries, from: IndexSet(integer: i), to: i - 1)
      }
    }
    Button("Move down", systemImage: Icon.name("arrow.down")) {
      onChange { entries in
        guard let i = entries.firstIndex(where: { $0.id == entry.id }), i < entries.count - 1 else { return entries }
        return Outline.moving(entries, from: IndexSet(integer: i), to: i + 2)
      }
    }
    Button("Indent", systemImage: Icon.name("increase.indent")) {
      onChange { Outline.changingLevel($0, id: entry.id, by: 1) }
    }
    Button("Outdent", systemImage: Icon.name("decrease.indent")) {
      onChange { Outline.changingLevel($0, id: entry.id, by: -1) }
    }
    Divider()
    Button("Remove from outline", systemImage: Icon.name("minus.circle"), role: .destructive) {
      onChange { Outline.removing($0, id: entry.id) }
    }
  }
}

// The outline section of the navigator's Contents tab: reorder with Edit, swipe to indent or remove, rename by
// long press. Returns every change through `onChange`, and keeps its own copy so the list updates at once.
struct OutlineNavigatorSection: View {
  @Binding var entries: [OutlineEntry]
  let pages: [Page]
  let onOpen: (UUID) -> Void
  let onChange: (@escaping OutlineChange) -> Void
  @State private var renaming: OutlineEntry?
  @State private var draft = ""

  private func apply(_ change: @escaping OutlineChange) {
    entries = change(entries)
    onChange(change)
  }

  var body: some View {
    let numbers = OutlineSupport.numbers(pages)
    Section {
      if entries.isEmpty {
        Text("Add a page to the outline from the page's menu.").foregroundStyle(.secondary)
      }
      ForEach(entries) { entry in
        let number = numbers[entry.page]
        Button {
          onOpen(entry.page)
        } label: {
          HStack {
            Text(entry.title)
            Spacer()
            if let number { Text("\(number)").foregroundStyle(.secondary) }
          }
          .padding(.leading, CGFloat(entry.level) * 16)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(number == nil)
        .accessibilityIdentifier("outlineNavigatorEntry")
        .swipeActions(edge: .trailing) {
          Button("Remove", role: .destructive) { apply { Outline.removing($0, id: entry.id) } }
        }
        .swipeActions(edge: .leading) {
          Button("Indent") { apply { Outline.changingLevel($0, id: entry.id, by: 1) } }
          Button("Outdent") { apply { Outline.changingLevel($0, id: entry.id, by: -1) } }
        }
        .contextMenu {
          OutlineEntryMenu(entry: entry, onChange: apply) {
            renaming = entry
            draft = entry.title
          }
        }
      }
      .onMove { offsets, destination in
        apply { Outline.moving($0, from: offsets, to: destination) }
      }
    } header: {
      Text("Outline")
    }
    .alert("Rename entry", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
      TextField("Title", text: $draft)
      Button("Cancel", role: .cancel) {}
      Button("Rename") {
        if let entry = renaming {
          let number = numbers[entry.page] ?? 1
          let title = draft
          apply { Outline.renaming($0, id: entry.id, to: title, pageNumber: number) }
        }
      }
    }
  }
}
