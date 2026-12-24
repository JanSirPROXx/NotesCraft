import Foundation

// The outline and the links are optional extras. An entry this build does not understand (a later version's kind,
// a damaged element) is dropped on its own; the notebook still opens with everything else. The other keys decode
// exactly as before.

// One list element, decoded or nil. It always consumes its element, so the list goes on after a bad one.
struct Lossy<Element: Decodable>: Decodable {
  let value: Element?
  init(from decoder: Decoder) throws {
    value = try? Element(from: decoder)
  }
}

// An array that keeps only the elements that decode.
struct LossyList<Element: Decodable>: Decodable {
  let values: [Element]
  init(from decoder: Decoder) throws {
    var container = try decoder.unkeyedContainer()
    var kept: [Element] = []
    while !container.isAtEnd {
      if let value = try container.decode(Lossy<Element>.self).value { kept.append(value) }
    }
    values = kept
  }
}

extension Notebook {
  private enum DecodeKeys: String, CodingKey {
    case viewport, kind, id, title, pages, revision, outline, recordings
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: DecodeKeys.self)
    viewport = try c.decodeIfPresent(ViewTransform.self, forKey: .viewport)
    kind = try c.decodeIfPresent(NotebookKind.self, forKey: .kind)
    id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
    title = try c.decode(String.self, forKey: .title)
    pages = try c.decode([Page].self, forKey: .pages)
    revision = try c.decodeIfPresent(UInt64.self, forKey: .revision) ?? 0
    outline = try? c.decodeIfPresent(LossyList<OutlineEntry>.self, forKey: .outline)?.values
    recordings = try? c.decodeIfPresent(LossyList<Recording>.self, forKey: .recordings)?.values
  }
}

extension Page {
  private enum DecodeKeys: String, CodingKey {
    case id, paper, strokes, texts, images, backgroundPDF, backgroundPage, backgroundSize, bookmarked, links, notes
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: DecodeKeys.self)
    self.init(paper: try c.decode(Paper.self, forKey: .paper))
    id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
    strokes = try c.decodeIfPresent([Stroke].self, forKey: .strokes) ?? []
    texts = try c.decodeIfPresent([TextBox].self, forKey: .texts) ?? []
    images = try c.decodeIfPresent([PageAsset].self, forKey: .images) ?? []
    backgroundPDF = try c.decodeIfPresent(String.self, forKey: .backgroundPDF)
    backgroundPage = try c.decodeIfPresent(Int.self, forKey: .backgroundPage)
    backgroundSize = try c.decodeIfPresent(Point.self, forKey: .backgroundSize)
    bookmarked = try c.decodeIfPresent(Bool.self, forKey: .bookmarked) ?? false
    links = try? c.decodeIfPresent(LossyList<PageLink>.self, forKey: .links)?.values
    notes = try? c.decodeIfPresent(LossyList<StickyNote>.self, forKey: .notes)?.values
  }
}
