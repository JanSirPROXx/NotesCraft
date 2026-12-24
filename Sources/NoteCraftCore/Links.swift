import Foundation

// Where a link goes. A document is found by its notebook id first (it survives a rename or a move inside the
// storage folder) and by its last known relative path second. A web address is kept as written.
public struct LinkTarget: Codable, Equatable, Sendable {
  public enum Kind: String, Codable, Sendable { case page, document, web }
  public var kind: Kind
  // `page`: a page of this document. `document`: a page of the other document, if one is named.
  public var page: UUID?
  public var document: UUID?
  public var path: String?
  public var url: String?

  public static func page(_ page: UUID) -> LinkTarget {
    LinkTarget(kind: .page, page: page)
  }
  public static func document(_ document: UUID, path: String, page: UUID? = nil) -> LinkTarget {
    LinkTarget(kind: .document, page: page, document: document, path: path)
  }
  public static func web(_ url: String) -> LinkTarget {
    LinkTarget(kind: .web, url: url)
  }

  // Only http and https addresses with a host are links; anything else (file:, javascript:, a custom
  // scheme typed by hand) is refused so a page cannot start another app.
  public static func webURL(from text: String) -> URL? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
      scheme == "http" || scheme == "https", url.host?.isEmpty == false
    else { return nil }
    return url
  }
}

// A link on one or more objects of a page. Its anchors are the stroke, text box and picture ids it sits on; the
// marker is drawn beside their combined bounds, so it moves and scales with them. A link without a living anchor
// is removed, so no marker floats in empty space. Stored as the optional `links` key of a page.
public struct PageLink: Codable, Equatable, Identifiable, Sendable {
  public var id = UUID()
  public var anchors: [UUID]
  public var target: LinkTarget

  public init(anchors: [UUID], target: LinkTarget) {
    self.anchors = anchors
    self.target = target
  }
}

public enum Links {
  // Links that still have at least one anchor among `objectIDs`. Used after objects are deleted.
  public static func pruned(_ links: [PageLink], liveObjects: Set<UUID>) -> [PageLink] {
    links.compactMap { link in
      let alive = link.anchors.filter { liveObjects.contains($0) }
      guard !alive.isEmpty else { return nil }
      var copy = link
      copy.anchors = alive
      return copy
    }
  }

  // Links to a page of this document that no longer exists are removed: nothing is left pointing at nothing.
  public static func droppingTargets(_ links: [PageLink], existingPages: Set<UUID>) -> [PageLink] {
    links.filter { link in
      guard link.target.kind == .page, let page = link.target.page else { return true }
      return existingPages.contains(page)
    }
  }

  // Copies of links for a duplicated page: the anchors are new object ids (`renamed` maps old to new). A link
  // to a page of the same document keeps its target, so it still points at the original.
  public static func copied(_ links: [PageLink], renamed: [UUID: UUID]) -> [PageLink] {
    links.compactMap { link in
      let anchors = link.anchors.compactMap { renamed[$0] }
      guard !anchors.isEmpty else { return nil }
      return PageLink(anchors: anchors, target: link.target)
    }
  }
}

// Pages are copied with new object ids in the same order (see `InkGestures.duplicatePage`), so the copy's objects
// correspond to the original's by position.
public extension Page {
  static func objectCorrespondence(from original: Page, to copy: Page) -> [UUID: UUID] {
    var map: [UUID: UUID] = [:]
    for (a, b) in zip(original.strokes, copy.strokes) { map[a.id] = b.id }
    for (a, b) in zip(original.texts, copy.texts) { map[a.id] = b.id }
    for (a, b) in zip(original.images, copy.images) { map[a.id] = b.id }
    return map
  }
}

public extension Page {
  // A stroke with a link that the eraser cut: the link stays on its pieces.
  mutating func carryLinks(_ cut: StrokePieces) {
    guard let links, !cut.isEmpty else { return }
    let anchors = Set(links.flatMap(\.anchors))
    let pieces = Dictionary(grouping: cut.origins(among: { anchors.contains($0) }), by: \.stroke)
    guard !pieces.isEmpty else { return }
    self.links = links.map {
      var link = $0
      link.anchors = link.anchors.flatMap { pieces[$0]?.map(\.piece) ?? [$0] }
      return link
    }
  }
}

public extension Notebook {
  // Inserts a copy of the page at `index` after it: the copy's links move with its objects, and the outline gets
  // an entry for the copy beside the original's (see `Outline.pageDuplicated`).
  mutating func insertPageCopy(_ copy: Page, after index: Int) {
    guard pages.indices.contains(index) else { return }
    let original = pages[index]
    var next = copy
    let links = Links.copied(original.links ?? [], renamed: Page.objectCorrespondence(from: original, to: copy))
    next.links = links.isEmpty ? nil : links
    pages.insert(next, at: index + 1)
    if let entries = outline {
      outline = Outline.pageDuplicated(entries, original: original.id, copy: next.id)
    }
  }

  // Brings outline and links back in line with the pages after an edit. Entries of deleted pages go (their
  // sub-entries move up) and links to deleted pages are removed: both are page ids, so this costs one pass over
  // the page list and the links, not over the ink. Anchors can only go away on the page that was edited, so only
  // that page's objects are looked at, and only when it has links. A plain added stroke therefore costs nothing.
  mutating func keepOutlineAndLinksConsistent(editedPage: Int? = nil) {
    let existing = Set(pages.map(\.id))
    if let entries = outline {
      let missing = Set(entries.map(\.page)).subtracting(existing)
      let kept = missing.isEmpty ? entries : Outline.pagesRemoved(entries, removed: missing)
      outline = kept.isEmpty ? nil : kept
    }
    for index in pages.indices where pages[index].links != nil {
      var links = pages[index].links ?? []
      if index == editedPage {
        var live = Set(pages[index].strokes.map(\.id))
        live.formUnion(pages[index].texts.map(\.id))
        live.formUnion(pages[index].images.map(\.id))
        links = Links.pruned(links, liveObjects: live)
      }
      let kept = Links.droppingTargets(links, existingPages: existing)
      // Written only when something was dropped: a page that keeps its links is not touched at all.
      if kept.count != (pages[index].links?.count ?? 0) {
        pages[index].links = kept.isEmpty ? nil : kept
      }
    }
  }
}
