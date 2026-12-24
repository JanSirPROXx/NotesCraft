import NoteCraftCore
import SwiftUI

// Links on selections and text boxes: the small marker beside a link, the sheet that makes one (a page of this
// notebook, another notebook of the storage folder, or a web address), and the Back pill after following a link.
// The stored link is anchored to object ids (`PageLink`), so the marker follows its objects when they move.

// What the link sheet is about: the selected objects and the link they already carry, if any.
struct LinkEdit: Identifiable {
  let id = UUID()
  let anchors: [UUID]
  let existing: PageLink?
}

// Where the Back pill returns to after following a link. The window keeps it (`VaultController.linkReturn`), not
// the editor: that one starts anew with every document.
struct LinkReturn {
  // The document the link was in; nil when it led to a page of the same one.
  var document: VaultEntry?
  var page: UUID
  // The document it led to. The pill is shown there and nowhere else.
  var shownIn: String
}

enum PageLinkGeometry {
  // The rectangle of one link on the page (see `rects(of:)` for many).
  static func bounds(of link: PageLink, on page: Page) -> Rect? { rects(of: page)[link.id] }

  // The rectangle of every link on the page, in page points, keyed by link id: the union of its anchors' bounds.
  // One pass over the page's objects, so it costs O(objects + anchors) however many links there are.
  static func rects(of page: Page) -> [UUID: Rect] {
    guard let links = page.links, !links.isEmpty else { return [:] }
    var objects: [UUID: Rect] = [:]
    for s in page.strokes { objects[s.id] = s.bounds }
    for t in page.texts { objects[t.id] = t.bounds }
    for i in page.images { objects[i.id] = i.bounds }
    var result: [UUID: Rect] = [:]
    for link in links {
      var union: Rect?
      for anchor in link.anchors {
        guard let r = objects[anchor] else { continue }
        if let current = union {
          let minX = min(current.x, r.x), minY = min(current.y, r.y)
          let maxX = max(current.x + current.width, r.x + r.width)
          let maxY = max(current.y + current.height, r.y + r.height)
          union = Rect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        } else {
          union = r
        }
      }
      if let union { result[link.id] = union }
    }
    return result
  }

  // Links that have a target a person can see: a page of this notebook, a document, or a web address.
  static func isValid(_ link: PageLink, pages: [Page.ID]) -> Bool {
    switch link.target.kind {
    case .page: return link.target.page.map { pages.contains($0) } ?? false
    case .document: return link.target.document != nil && link.target.path != nil
    case .web: return link.target.url.flatMap { LinkTarget.webURL(from: $0) } != nil
    }
  }
}

// Rectangles of the links of each page, computed once per page and notebook revision: zooming and scrolling only
// move them (the view body runs at every step, the geometry must not).
@MainActor final class LinkRectCache {
  static let shared = LinkRectCache()
  private var pages: [UUID: (revision: UInt64, rects: [UUID: Rect])] = [:]

  func rects(for page: Page, revision: UInt64) -> [UUID: Rect] {
    if let hit = pages[page.id], hit.revision == revision { return hit.rects }
    let rects = PageLinkGeometry.rects(of: page)
    if pages.count > 300 { pages.removeAll() }
    pages[page.id] = (revision, rects)
    return rects
  }
}

// The marker: a small round link badge at the top right of the selection. It is a 44 pt target, so it is easy to
// hit with a finger; it is the only part of the overlay that takes touches.
struct LinkMarkerLayer: View {
  let links: [PageLink]
  let rects: [UUID: Rect]
  let scale: Double
  let offset: Point
  let onFollow: (PageLink) -> Void

  var body: some View {
    ZStack(alignment: .topLeading) {
      ForEach(links) { link in
        if let r = rects[link.id] {
          Button {
            onFollow(link)
          } label: {
            Symbol("link").font(.theme(12, .semibold))
              .foregroundStyle(Color.theme(.quickBarText))
              .frame(width: 24, height: 24)
              .background(Color.theme(.quickBar), in: Circle())
              .frame(width: 44, height: 44)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .position(x: (r.x + r.width) * scale + offset.x, y: r.y * scale + offset.y)
          .accessibilityLabel(tr("Follow link"))
          .accessibilityIdentifier("linkMarker")
        }
      }
    }
  }
}

// Shown after a link was followed: one tap goes back to where the reader was.
struct LinkBackPill: View {
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Label {
        Text("Back")
      } icon: {
        Symbol("arrow.uturn.backward")
      }
      .font(.theme(.subheadline)).fontWeight(.semibold)
      .foregroundStyle(Color.theme(.quickBarText))
      .padding(.horizontal, 16)
      .frame(minHeight: 44)
      .background(Color.theme(.quickBar), in: Capsule())
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("linkBackPill")
  }
}

// Makes or changes a link. Its page list and the storage folder come from the workspace.
struct LinkSheet: View {
  let root: URL?
  let pages: [Page.ID]
  let existing: PageLink?
  let onSave: (LinkTarget) -> Void
  let onRemove: () -> Void
  @State private var kind = 0
  @State private var pageNumber = ""
  @State private var address = ""
  @State private var query = ""
  @State private var items: [QuickItem] = []
  @State private var results: [QuickItem] = []
  @State private var chosen: QuickItem?
  @State private var header: DocumentHeader?
  @State private var documentPage = ""
  @Environment(\.dismiss) private var dismiss

  init(
    root: URL?, pages: [Page.ID], existing: PageLink?, onSave: @escaping (LinkTarget) -> Void,
    onRemove: @escaping () -> Void
  ) {
    self.root = root
    self.pages = pages
    self.existing = existing
    self.onSave = onSave
    self.onRemove = onRemove
    switch existing?.target.kind {
    case .page:
      _kind = State(initialValue: 0)
      if let id = existing?.target.page, let i = pages.firstIndex(of: id) {
        _pageNumber = State(initialValue: String(i + 1))
      }
    case .document: _kind = State(initialValue: 1)
    case .web:
      _kind = State(initialValue: 2)
      _address = State(initialValue: existing?.target.url ?? "")
    case nil: break
    }
  }

  // The target the sheet describes, nil while it is not complete.
  private var target: LinkTarget? {
    switch kind {
    case 0:
      guard let n = Int(pageNumber), pages.indices.contains(n - 1) else { return nil }
      return .page(pages[n - 1])
    case 1:
      guard let chosen, let header, let root else { return nil }
      let path = QuickFind.relativePath(of: chosen.entry.url, in: root)
      let page = Int(documentPage).flatMap { header.pages.indices.contains($0 - 1) ? header.pages[$0 - 1] : nil }
      return .document(header.id, path: path, page: page)
    default:
      return LinkTarget.webURL(from: address).map { LinkTarget.web($0.absoluteString) }
    }
  }

  private func rank() {
    let snapshot = items, text = query
    Task {
      results = await Task.detached(priority: .userInitiated) { QuickFind.rank(snapshot, query: text) }.value
    }
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          Picker("Link to", selection: $kind) {
            Text("Page").tag(0)
            Text("Document").tag(1)
            Text("Web").tag(2)
          }.pickerStyle(.segmented)
        }
        switch kind {
        case 0:
          Section {
            HStack {
              TextField("Page number", text: $pageNumber)
                .numberKeyboard()
                .accessibilityIdentifier("linkPageField")
              Text("of \(pages.count)").foregroundStyle(.secondary)
            }
          } footer: {
            Text("A page of this notebook.")
          }
        case 1:
          Section {
            TextField("Search", text: $query)
              .autocorrectionDisabled()
              .onChange(of: query) { rank() }
            ForEach(results.filter { $0.entry.kind == .notebook || $0.entry.kind == .whiteboard }) { item in
              Button {
                chosen = item
                documentPage = ""
                header = nil
                let url = item.entry.url
                Task {
                  let read = await Task.detached { QuickFind.header(of: url) }.value
                  // Another one was tapped in the meantime: this answer is not about it.
                  if chosen?.id == item.id { header = read }
                }
              } label: {
                HStack {
                  Text(item.entry.title).lineLimit(1)
                  Spacer()
                  if chosen?.id == item.id { Symbol("checkmark") }
                }.frame(minHeight: 44).contentShape(Rectangle())
              }.buttonStyle(.plain)
            }
            if chosen != nil, let header {
              TextField("Page number (optional)", text: $documentPage).numberKeyboard()
                .accessibilityIdentifier("linkDocumentPageField")
              Text("\(header.pages.count) pages").foregroundStyle(.secondary)
            }
          } footer: {
            Text("A notebook of the storage folder. It is found again after a rename or a move.")
          }
        default:
          Section {
            TextField("https://", text: $address)
              .urlKeyboard()
              .autocorrectionDisabled()
              .accessibilityIdentifier("linkAddressField")
          }
        }
        Section {
          Button("Save link") {
            if let target { onSave(target) }
            dismiss()
          }.disabled(target == nil)
          .accessibilityIdentifier("saveLinkButton")
          if existing != nil {
            Button("Remove link", role: .destructive) {
              onRemove()
              dismiss()
            }
          }
        }
      }
      .navigationTitle(tr("Link"))
      #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
    }
    .frame(minWidth: 380, minHeight: 440).themedSheet()
    .task {
      guard let root else { return }
      items = await Task.detached(priority: .userInitiated) { QuickFind.index(root: root) }.value
      rank()
    }
  }
}

// Keyboards are an iOS concept; on the Mac the text field simply takes the keys.
extension View {
  @ViewBuilder func numberKeyboard() -> some View {
    #if os(iOS)
      self.keyboardType(.numberPad)
    #else
      self
    #endif
  }
  @ViewBuilder func urlKeyboard() -> some View {
    #if os(iOS)
      self.keyboardType(.URL).textInputAutocapitalization(.never)
    #else
      self
    #endif
  }
}
