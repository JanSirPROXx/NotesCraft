import Foundation

// A sticky note is a square of paper on a page that holds its own writing: the pen strokes that
// start on it (`Stroke.note`) and its text boxes (`TextBox.note`). Moving the note moves what is
// on it, deleting the note deletes it, and folded it is a small marker that opens with a tap.
// Everything is stored as optional keys: a build that does not know notes shows the writing
// without the paper, and nothing is lost.
public struct StickyNote: Codable, Equatable, Identifiable, Sendable {
  public var id: UUID
  // The paper, in page units. Its size is the note's size when open.
  public var frame: Rect
  public var color: InkColor
  // Stored as `true` only when folded; absent means open.
  public var folded: Bool?

  public static let defaultSize = 200.0
  // The marker a folded note leaves, in the note's top-left corner.
  public static let markerSize = 36.0
  // Colours a note can be put on: the paper of a sticky pad, not the ink colours.
  public static let colors: [InkColor] = [
    InkColor(hex: "#FFE983")!, InkColor(hex: "#FFC9D9")!, InkColor(hex: "#BFE3FF")!,
    InkColor(hex: "#CDEFC4")!, InkColor(hex: "#FFD6A5")!,
  ]

  public init(id: UUID = UUID(), frame: Rect, color: InkColor = StickyNote.colors[0], folded: Bool = false) {
    self.id = id
    self.frame = frame
    self.color = color
    self.folded = folded ? true : nil
  }

  public var isFolded: Bool { folded == true }

  // Where the note is drawn as a marker when folded, and the area it covers in either state.
  public var marker: Rect {
    Rect(x: frame.x, y: frame.y, width: StickyNote.markerSize, height: StickyNote.markerSize)
  }
  public var shown: Rect { isFolded ? marker : frame }

  // A square note at `centre`, of the default size, moved in from the edge of a page of `size`.
  public static func at(
    _ centre: Point, on size: Point? = nil, color: InkColor = StickyNote.colors[0]
  ) -> StickyNote {
    let side = defaultSize
    var corner = Point(centre.x - side / 2, centre.y - side / 2)
    if let size {
      corner.x = max(0, min(corner.x, size.x - side))
      corner.y = max(0, min(corner.y, size.y - side))
    }
    return StickyNote(frame: Rect(x: corner.x, y: corner.y, width: side, height: side), color: color)
  }
}

extension Page {
  public func note(id: UUID) -> StickyNote? { notes?.first { $0.id == id } }

  // The open note whose paper holds `point`, the top-most one. A folded note is only its marker,
  // so it is found by `noteMarker(at:)`.
  public func openNote(at point: Point, tolerance: Double = 0) -> StickyNote? {
    notes?.last { !$0.isFolded && $0.frame.inset(by: -tolerance).contains(point) }
  }

  public func noteMarker(at point: Point, tolerance: Double = 0) -> StickyNote? {
    notes?.last { $0.isFolded && $0.marker.inset(by: -tolerance).contains(point) }
  }

  // The note a pen stroke that starts at `point` belongs to. It is an open note only.
  public func owner(startingAt point: Point) -> UUID? { openNote(at: point)?.id }

  // Whether something of this note is drawn: a folded note hides its writing, and so does a note
  // that is gone (its ink is then the page's own).
  public func isHidden(_ owner: UUID?) -> Bool {
    guard let owner, let note = note(id: owner) else { return false }
    return note.isFolded
  }

  // Everything that is on a note, as the page's own items.
  public func contents(of id: UUID) -> (strokes: [Stroke], texts: [TextBox]) {
    (strokes.filter { $0.note == id }, texts.filter { $0.note == id })
  }

  public mutating func addNote(_ note: StickyNote) {
    if notes == nil { notes = [] }
    notes?.append(note)
  }

  // Puts new ink on the page, or on the open note it was made on. The paper of a note covers the page:
  // ink that stayed the page's own would vanish under it as soon as it is drawn. Strokes that come
  // together (a signature) stay together. Tape lies over everything and belongs to the page.
  public mutating func write(_ new: [Stroke]) {
    guard notes?.isEmpty == false, let place = Self.place(of: new), let note = owner(startingAt: place)
    else {
      strokes += new
      return
    }
    strokes += new.map {
      var stroke = $0
      if !stroke.isTape { stroke.note = note }
      return stroke
    }
  }

  // Where ink begins, for a line that is written; the middle of a shape, a sticker or several strokes.
  private static func place(of new: [Stroke]) -> Point? {
    if new.count == 1, new[0].shape == nil { return new[0].samples.first?.point }
    let boxes = new.map(\.bounds)
    guard let left = boxes.map(\.x).min(), let top = boxes.map(\.y).min(),
      let right = boxes.map({ $0.x + $0.width }).max(), let bottom = boxes.map({ $0.y + $0.height }).max()
    else { return nil }
    return Point((left + right) / 2, (top + bottom) / 2)
  }

  public mutating func setNoteFolded(_ id: UUID, _ folded: Bool) {
    guard let index = notes?.firstIndex(where: { $0.id == id }) else { return }
    notes?[index].folded = folded ? true : nil
  }

  // Takes the note, its writing and its text boxes. Ink of other notes and of the page stays.
  public mutating func deleteNote(_ id: UUID) {
    notes?.removeAll { $0.id == id }
    if notes?.isEmpty == true { notes = nil }
    strokes.removeAll { $0.note == id }
    texts.removeAll { $0.note == id }
  }

  public mutating func setNoteColor(_ id: UUID, _ color: InkColor) {
    guard let index = notes?.firstIndex(where: { $0.id == id }) else { return }
    notes?[index].color = color
  }
}

extension Rect {
  public func inset(by amount: Double) -> Rect {
    Rect(x: x + amount, y: y + amount, width: width - 2 * amount, height: height - 2 * amount)
  }
}

// What cannot be seen on a page with notes, so no gesture may act on it: the writing of a folded
// note, and page ink or text that lies under the paper of an open note (the paper covers it, as
// it covers the page where it is drawn). Eraser, scribble to erase, lasso and taps leave these alone.
extension Page {
  public var coveredStrokeIDs: Set<UUID> {
    guard let notes, !notes.isEmpty else { return [] }
    let folded = Set(notes.filter(\.isFolded).map(\.id))
    let open = notes.filter { !$0.isFolded }
    var ids = Set<UUID>()
    for stroke in strokes where !stroke.isTape {
      if let owner = stroke.note {
        if folded.contains(owner) { ids.insert(stroke.id) }
        continue
      }
      // Page ink is covered when most of it lies under an open note's paper.
      guard !stroke.samples.isEmpty else { continue }
      let box = stroke.bounds
      for note in open where note.frame.intersects(box) {
        let under = stroke.samples.filter { note.frame.contains($0.point) }.count
        if under * 2 > stroke.samples.count {
          ids.insert(stroke.id)
          break
        }
      }
    }
    return ids
  }

  public var coveredTextIDs: Set<UUID> {
    guard let notes, !notes.isEmpty else { return [] }
    let folded = Set(notes.filter(\.isFolded).map(\.id))
    let open = notes.filter { !$0.isFolded }
    return Set(
      texts.filter { text in
        if let owner = text.note { return folded.contains(owner) }
        return open.contains { $0.frame.contains(text.origin) }
      }.map(\.id))
  }

  // The page as a gesture may see it: covered items removed.
  public var uncoveredView: Page {
    let hiddenStrokes = coveredStrokeIDs
    let hiddenTexts = coveredTextIDs
    guard !hiddenStrokes.isEmpty || !hiddenTexts.isEmpty else { return self }
    var page = self
    page.strokes.removeAll { hiddenStrokes.contains($0.id) }
    page.texts.removeAll { hiddenTexts.contains($0.id) }
    return page
  }

  // The same page with new ids for its notes, and its writing pointed at them: a duplicate must not
  // share a note with the page it came from.
  public func renewingNoteIDs() -> Page {
    guard let notes, !notes.isEmpty else { return self }
    var page = self
    var map: [UUID: UUID] = [:]
    page.notes = notes.map {
      var note = $0
      let fresh = UUID()
      map[$0.id] = fresh
      note.id = fresh
      return note
    }
    for i in page.strokes.indices { if let owner = page.strokes[i].note { page.strokes[i].note = map[owner] } }
    for i in page.texts.indices { if let owner = page.texts[i].note { page.texts[i].note = map[owner] } }
    return page
  }
}
