import Foundation
import Testing

@testable import NoteCraftCore

private func ink(at point: Point, on note: UUID? = nil) -> Stroke {
  var stroke = Stroke(samples: [
    Sample(point: point), Sample(point: Point(point.x + 20, point.y + 10)),
  ])
  stroke.note = note
  return stroke
}

private func pageWithNote() -> (Page, StickyNote, Stroke, Stroke, TextBox) {
  var page = Page()
  let note = StickyNote(frame: Rect(x: 100, y: 100, width: 200, height: 200))
  page.addNote(note)
  let owned = ink(at: Point(120, 130), on: note.id)
  let outside = ink(at: Point(400, 400))
  var text = TextBox(origin: Point(130, 200), text: "Milk")
  text.note = note.id
  page.strokes = [outside, owned]
  page.texts = [text]
  return (page, note, owned, outside, text)
}

@Test func aPageWithoutNotesHasNoNoteKeysInItsFile() throws {
  var page = Page()
  page.strokes = [ink(at: Point(10, 10))]
  let data = try JSONEncoder().encode(page)
  let json = String(decoding: data, as: UTF8.self)
  #expect(!json.contains("\"notes\""))
  #expect(!json.contains("\"note\""))
  #expect(!json.contains("\"folded\""))
  // An old file (no keys at all) still opens with no notes.
  let decoded = try JSONDecoder().decode(Page.self, from: data)
  #expect(decoded.notes == nil)
  #expect(decoded.strokes.first?.note == nil)
}

@Test func notesRoundTripWithWhatIsOnThem() throws {
  let (page0, note, owned, _, text) = pageWithNote()
  var page = page0
  page.setNoteFolded(note.id, true)
  let data = try JSONEncoder().encode(page)
  let json = String(decoding: data, as: UTF8.self)
  #expect(json.contains("\"folded\":true"))
  let back = try JSONDecoder().decode(Page.self, from: data)
  #expect(back == page)
  #expect(back.note(id: note.id)?.isFolded == true)
  #expect(back.strokes.first { $0.id == owned.id }?.note == note.id)
  #expect(back.texts.first?.note == text.note)
}

@Test func anOpenNoteIsFoundWhereItsPaperIs() {
  let (page, note, _, _, _) = pageWithNote()
  #expect(page.openNote(at: Point(150, 150))?.id == note.id)
  #expect(page.openNote(at: Point(50, 50)) == nil)
  #expect(page.owner(startingAt: Point(150, 150)) == note.id)
  #expect(page.owner(startingAt: Point(400, 400)) == nil)
}

@Test func aFoldedNoteIsItsMarkerAndNoLongerTakesInk() {
  var (page, note, _, _, _) = pageWithNote()
  page.setNoteFolded(note.id, true)
  #expect(page.openNote(at: Point(150, 150)) == nil)
  #expect(page.noteMarker(at: Point(110, 110))?.id == note.id)
  #expect(page.noteMarker(at: Point(250, 250)) == nil)
  #expect(page.owner(startingAt: Point(150, 150)) == nil)
  #expect(page.isHidden(note.id))
  page.setNoteFolded(note.id, false)
  #expect(!page.isHidden(note.id))
  #expect(page.note(id: note.id)?.folded == nil)
}

@Test func movingANoteMovesWhatIsOnItAndNothingElse() {
  var (page, note, owned, outside, text) = pageWithNote()
  page.moveNote(note.id, by: Point(10, -5))
  #expect(page.note(id: note.id)?.frame == Rect(x: 110, y: 95, width: 200, height: 200))
  let moved = page.strokes.first { $0.id == owned.id }
  #expect(moved?.samples.first?.point == Point(130, 125))
  #expect(page.strokes.first { $0.id == outside.id } == outside)
  #expect(page.texts.first?.origin == Point(140, 195))
  #expect(page.texts.first?.id == text.id)
}

@Test func deletingANoteTakesItsInkAndTextAndKeepsTheRest() {
  var (page, note, _, outside, _) = pageWithNote()
  page.deleteNote(note.id)
  #expect(page.notes == nil)
  #expect(page.strokes.map(\.id) == [outside.id])
  #expect(page.texts.isEmpty)
}

@Test func deletingOneOfTwoNotesKeepsTheOther() {
  var (page, note, _, _, _) = pageWithNote()
  let second = StickyNote(frame: Rect(x: 400, y: 50, width: 200, height: 200))
  page.addNote(second)
  page.deleteNote(note.id)
  #expect(page.notes?.map(\.id) == [second.id])
}

@Test func aNoteCentredOnAPointHasTheDefaultSize() {
  let note = StickyNote.at(Point(300, 300))
  #expect(note.frame.width == StickyNote.defaultSize)
  #expect(note.frame.x + note.frame.width / 2 == 300)
  #expect(note.frame.y + note.frame.height / 2 == 300)
  #expect(!note.isFolded)
}

@Test func movingAFoldedNoteChangesOnlyItsMarkerArea() {
  var (old, note, _, _, _) = pageWithNote()
  old.setNoteFolded(note.id, true)
  var new = old
  new.moveNote(note.id, by: Point(300, 0))
  guard case .area(let area) = PageDiff.change(from: old, to: new) else {
    Issue.record("expected a changed area")
    return
  }
  #expect(area.intersects(Rect(x: 100, y: 100, width: 36, height: 36)))
  #expect(area.intersects(Rect(x: 400, y: 100, width: 36, height: 36)))
  #expect(!area.intersects(Rect(x: 600, y: 600, width: 10, height: 10)))
}

@Test func foldingANoteRedrawsWhatIsOnIt() {
  let (old, note, _, _, _) = pageWithNote()
  var new = old
  new.setNoteFolded(note.id, true)
  guard case .area(let area) = PageDiff.change(from: old, to: new) else {
    Issue.record("expected a changed area")
    return
  }
  #expect(area.intersects(Rect(x: 120, y: 120, width: 10, height: 10)))
}

@Test func typingOnANoteRedrawsOnlyThatNote() {
  let (old, note, _, _, text) = pageWithNote()
  var new = old
  new.texts[0].text = "Milk and eggs"
  #expect(old.note(id: note.id) != nil)
  guard case .area(let area) = PageDiff.change(from: old, to: new) else {
    Issue.record("expected a changed area")
    return
  }
  #expect(area.intersects(text.bounds))
  #expect(!area.intersects(Rect(x: 400, y: 400, width: 10, height: 10)))
}
