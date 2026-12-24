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

  // Links to a page of this document that was deleted are removed: nothing is left pointing at nothing.
  public static func droppingTargets(_ links: [PageLink], deletedPages: Set<UUID>) -> [PageLink] {
    links.filter { link in
      guard link.target.kind == .page, let page = link.target.page else { return true }
      return !deletedPages.contains(page)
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
