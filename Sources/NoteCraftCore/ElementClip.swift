import Foundation

public struct ElementClip: Codable, Equatable, Identifiable, Sendable {
  public var id: UUID
  public var title: String
  public var content: Page
  public var assets: [String: Data]

  public init(id: UUID = UUID(), title: String, content: Page, assets: [String: Data] = [:]) {
    self.id = id
    self.title = title
    self.content = content
    self.assets = assets
  }

  public static func capture(title: String, page: Page, ids: Set<UUID>, assets: [String: Data])
    throws -> Self
  {
    guard let bounds = InkGestures.selectionBounds(page: page, ids: ids) else {
      throw PackageError.invalidPackage
    }
    var content = Page(paper: Paper(pattern: .blank))
    content.strokes = page.strokes.filter { ids.contains($0.id) }
    content.texts = page.texts.filter { ids.contains($0.id) }
    content.images = page.images.filter { ids.contains($0.id) }
    var media: [String: Data] = [:]
    for image in content.images {
      guard let data = assets[image.filename] else {
        throw PackageError.invalidAsset(image.filename)
      }
      media[image.filename] = data
    }
    content = InkGestures.translate(content, ids: ids, by: Point(-bounds.x, -bounds.y))
    content.backgroundSize = Point(max(1, bounds.width), max(1, bounds.height))
    return Self(title: title, content: content, assets: media)
  }

  public func insert(into package: inout NotebookPackage, pageIndex: Int, at point: Point) throws {
    guard package.notebook.pages.indices.contains(pageIndex) else {
      throw PackageError.invalidPackage
    }
    // Remap media and object identities so a clip from another vault cannot replace existing content.
    var content = content
    var media: [String: Data] = [:]
    var filenames: [String: String] = [:]
    for image in content.images {
      guard let data = assets[image.filename] else {
        throw PackageError.invalidAsset(image.filename)
      }
      if filenames[image.filename] == nil {
        let name = UUID().uuidString + ".image"
        filenames[image.filename] = name
        media[name] = data
      }
    }
    for i in content.images.indices {
      content.images[i].id = UUID()
      content.images[i].filename = filenames[content.images[i].filename]!
    }
    // An element does not belong to the note it was once taken from, but to the one it lands on.
    for i in content.strokes.indices {
      content.strokes[i].id = UUID()
      content.strokes[i].note = nil
    }
    let owner = package.notebook.pages[pageIndex].owner(startingAt: point)
    for i in content.texts.indices {
      content.texts[i].id = UUID()
      content.texts[i].note = owner
    }
    let ids = Set(content.strokes.map(\.id) + content.texts.map(\.id) + content.images.map(\.id))
    let bounds =
      InkGestures.selectionBounds(page: content, ids: ids)
      ?? Rect(x: 0, y: 0, width: 0, height: 0)
    content = InkGestures.translate(
      content, ids: ids,
      by: Point(point.x - bounds.x - bounds.width / 2, point.y - bounds.y - bounds.height / 2))
    package.assets.merge(media) { existing, _ in existing }
    package.notebook.pages[pageIndex].write(content.strokes)
    package.notebook.pages[pageIndex].texts += content.texts
    package.notebook.pages[pageIndex].images += content.images
  }
}

// What was copied from a page: ink, pictures, typed text, and sticky notes together with their writing.
public struct PageClip: Equatable, Sendable {
  public var strokes: [Stroke] = []
  public var images: [PageAsset] = []
  public var texts: [TextBox] = []
  public var notes: [StickyNote] = []
  public init(strokes: [Stroke] = [], images: [PageAsset] = [], texts: [TextBox] = [], notes: [StickyNote] = []) {
    self.strokes = strokes
    self.images = images
    self.texts = texts
    self.notes = notes
  }
  public var isEmpty: Bool { strokes.isEmpty && images.isEmpty && texts.isEmpty && notes.isEmpty }
  public var middle: Point? {
    let boxes = strokes.map(\.bounds) + images.map(\.bounds) + texts.map(\.bounds) + notes.map(\.shown)
    guard let left = boxes.map(\.x).min(), let top = boxes.map(\.y).min(),
      let right = boxes.map({ $0.x + $0.width }).max(), let bottom = boxes.map({ $0.y + $0.height }).max()
    else { return nil }
    return Point((left + right) / 2, (top + bottom) / 2)
  }
}

extension Page {
  // Puts a copy on the page, its middle at `target`, or a little beside the original so that it is seen. A
  // copied note comes with what was written on it. Anything else is new on this page: it belongs to the open
  // note it lands on, whose paper would cover it otherwise. Returns what was pasted, for the selection.
  @discardableResult public mutating func paste(_ clip: PageClip, at target: Point? = nil) -> Set<UUID> {
    var by = Point(20, 20)
    if let target, let middle = clip.middle { by = Point(target.x - middle.x, target.y - middle.y) }
    var fresh = Set<UUID>()
    func new() -> UUID {
      let id = UUID()
      fresh.insert(id)
      return id
    }
    var own: [Stroke] = []
    var onNotes: [Stroke] = []
    var renamed: [UUID: UUID] = [:]
    var pastedNotes = clip.notes
    for i in pastedNotes.indices {
      let id = new()
      renamed[pastedNotes[i].id] = id
      pastedNotes[i].id = id
      pastedNotes[i].frame.x += by.x
      pastedNotes[i].frame.y += by.y
    }
    for original in clip.strokes {
      var stroke = original
      stroke.id = new()
      stroke.note = original.note.flatMap { renamed[$0] }
      for i in stroke.samples.indices {
        stroke.samples[i].point.x += by.x
        stroke.samples[i].point.y += by.y
      }
      stroke.shape?.center.x += by.x
      stroke.shape?.center.y += by.y
      if stroke.note == nil { own.append(stroke) } else { onNotes.append(stroke) }
    }
    // Before the copied notes are there: those are not what the rest lands on.
    if !own.isEmpty { write(own) }
    for original in clip.images {
      var image = original
      image.id = new()
      image.frame.x += by.x
      image.frame.y += by.y
      images.append(image)
    }
    for original in clip.texts {
      var text = original
      text.id = new()
      text.origin.x += by.x
      text.origin.y += by.y
      text.note = original.note.flatMap { renamed[$0] } ?? owner(startingAt: text.origin)
      texts.append(text)
    }
    strokes += onNotes
    for note in pastedNotes { addNote(note) }
    return fresh
  }
}

extension InkGestures {
  public static func duplicatePage(_ page: Page) -> Page {
    var result = page
    result.id = UUID()
    for i in result.strokes.indices { result.strokes[i].id = UUID() }
    for i in result.texts.indices { result.texts[i].id = UUID() }
    for i in result.images.indices { result.images[i].id = UUID() }
    return result.renewingNoteIDs()
  }
}
