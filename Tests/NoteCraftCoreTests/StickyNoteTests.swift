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
  page = InkGestures.translate(page, ids: [note.id], by: Point(10, -5))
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
  new = InkGestures.translate(new, ids: [note.id], by: Point(300, 0))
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

@Test func whatIsUnderAnOpenNoteOrInAFoldedOneCannotBeSeenByGestures() {
  var (page, note, owned, outside, text) = pageWithNote()
  // Page ink under the paper is covered; the note's own writing and the page ink beside it are not.
  let under = ink(at: Point(150, 160))
  page.strokes.append(under)
  #expect(page.coveredStrokeIDs.contains(under.id))
  #expect(!page.coveredStrokeIDs.contains(owned.id))
  #expect(!page.coveredStrokeIDs.contains(outside.id))
  #expect(page.coveredTextIDs.isEmpty)
  page.setNoteFolded(note.id, true)
  #expect(page.coveredStrokeIDs.contains(owned.id))
  #expect(page.coveredTextIDs.contains(text.id))
  let view = page.uncoveredView
  #expect(!view.strokes.contains { $0.id == owned.id })
  #expect(view.strokes.contains { $0.id == outside.id })
  page.setNoteFolded(note.id, false)
  #expect(page.coveredStrokeIDs.contains(under.id))
  #expect(!page.coveredStrokeIDs.contains(owned.id))
}

@Test func theEraserLeavesCoveredInkAlone() {
  var (page, _, owned, _, _) = pageWithNote()
  let under = ink(at: Point(150, 160))
  page.strokes.append(under)
  let covered = page.coveredStrokeIDs
  let erased = Editing.erase(
    strokes: page.strokes, at: Point(120, 130), radius: 20, mode: .stroke, highlighterOnly: false,
    covered: covered)
  #expect(erased.first { $0.id == under.id } == under)
  let swept = Editing.erase(
    strokes: page.strokes, along: [Point(100, 165), Point(220, 165)], radius: 12, mode: .stroke,
    highlighterOnly: false, covered: covered)
  #expect(swept.first { $0.id == under.id } == under)
  #expect(swept.first { $0.id == owned.id } == owned)
}

@Test func anErasedPieceOfANoteStrokeKeepsItsNote() {
  let (page, note, owned, _, _) = pageWithNote()
  var long = owned
  long.samples = (0..<40).map { Sample(point: Point(110 + Double($0) * 4, 130)) }
  var pages = page
  pages.strokes = [long]
  let erased = Editing.erase(
    strokes: pages.strokes, at: Point(150, 130), radius: 6, mode: .precision, highlighterOnly: false)
  #expect(erased.count >= 2)
  #expect(erased.allSatisfy { $0.note == note.id })
}

@Test func aNoteIsSelectedByItsPaperAndMovedStretchedWithWhatIsOnIt() {
  let (page, note, owned, outside, text) = pageWithNote()
  #expect(InkGestures.objectID(at: Point(290, 290), page: page, tolerance: 2) == note.id)
  #expect(InkGestures.objectFrame(page: page, ids: [note.id])?.width == 200)
  let moved = InkGestures.translate(page, ids: [note.id], by: Point(10, 0))
  #expect(moved.note(id: note.id)?.frame.x == 110)
  #expect(moved.strokes.first { $0.id == owned.id }?.samples.first?.point.x == 130)
  #expect(moved.strokes.first { $0.id == outside.id } == outside)
  #expect(moved.texts.first { $0.id == text.id }?.origin.x == 140)
  let stretched = InkGestures.transform(
    page, ids: [note.id],
    by: SelectionTransform(center: Point(160, 180), scale: 1, angle: 0, translation: Point(0, 0), stretch: Point(2, 1), axis: 0))
  #expect(stretched.note(id: note.id)?.frame.width == 400)
  #expect(stretched.note(id: note.id)?.frame.height == 200)
}

@Test func aDuplicatedPageHasNewNotesThatItsWritingPointsTo() {
  let (page, note, owned, _, text) = pageWithNote()
  let copy = InkGestures.duplicatePage(page)
  let newNote = copy.notes?.first?.id
  #expect(newNote != nil)
  #expect(newNote != note.id)
  #expect(copy.strokes.first { $0.note != nil }?.note == newNote)
  #expect(copy.texts.first?.note == newNote)
  _ = owned
  _ = text
}

@Test func erasingKeepsTheOrderOfCoveredInkAndTheChangeStaysLocal() {
  var (page, note, owned, outside, _) = pageWithNote()
  let under = ink(at: Point(150, 160))
  let beside = ink(at: Point(400, 100))
  page.strokes = [under, outside, owned, beside]
  page.setNoteFolded(note.id, false)
  let before = page
  let covered = page.coveredStrokeIDs
  #expect(covered.contains(under.id))
  var erased = before
  erased.strokes = Editing.erase(
    strokes: before.strokes, along: [Point(390, 100), Point(420, 100)], radius: 8, mode: .stroke,
    highlighterOnly: false, covered: covered)
  // The covered stroke keeps its place; the erased one is gone; the rest keeps its order.
  #expect(erased.strokes.map(\.id) == [under.id, outside.id, owned.id])
  guard case .area(let area) = PageDiff.change(from: before, to: erased) else {
    Issue.record("the erase should change only an area")
    return
  }
  #expect(area.intersects(beside.bounds))
  #expect(!area.intersects(under.bounds))
  // The scribble path keeps the order too.
  let scribbled = InkGestures.scratchOutcome(
    (0..<30).map { Point(380 + Double($0 % 6) * 8, 90 + Double($0) * 1.0) }, strokes: before.strokes,
    locked: covered)
  if let scribbled {
    #expect(scribbled.strokes.allSatisfy { !covered.contains($0.id) || before.strokes.contains($0) })
    let kept = scribbled.strokes.map(\.id)
    #expect(kept == before.strokes.map(\.id).filter(kept.contains))
  }
}

// The paper of an open note covers the page: anything drawn on it that stayed the page's own would vanish.
@Test func whateverIsDrawnOnAnOpenNoteBelongsToIt() {
  var page = Page()
  let note = StickyNote(frame: Rect(x: 100, y: 100, width: 200, height: 200))
  page.addNote(note)
  func line(_ x: Double, _ y: Double, tool: InkTool) -> Stroke {
    Stroke(samples: [Sample(point: Point(x, y)), Sample(point: Point(x + 40, y))], tool: tool)
  }
  page.write([line(120, 120, tool: .pen)])
  page.write([line(120, 150, tool: .highlighter)])
  page.write([Stroke.sticker(.star, at: Point(200, 200))])
  // A signature is several strokes; one of them may begin beside the paper.
  page.write([line(90, 260, tool: .pen), line(200, 260, tool: .pen)])
  #expect(page.strokes.count == 5)
  #expect(page.strokes.allSatisfy { $0.note == note.id })
  page.write([line(400, 400, tool: .pen)])
  #expect(page.strokes.last?.note == nil)
  page.setNoteFolded(note.id, true)
  page.write([line(110, 110, tool: .pen)])
  #expect(page.strokes.last?.note == nil, "a folded note is only its marker")
  // A star keeps its place on the note when the note moves.
  let moved = InkGestures.translate(page, ids: [note.id], by: Point(50, 0))
  #expect(moved.strokes[2].shape?.center == Point(250, 200))
}

@Test func aNoteAtTheEdgeStaysOnThePage() {
  let size = Point(595, 842)
  for corner in [Point(0, 0), Point(595, 842), Point(300, 5)] {
    let frame = StickyNote.at(corner, on: size).frame
    #expect(frame.x >= 0 && frame.y >= 0 && frame.x + frame.width <= size.x && frame.y + frame.height <= size.y)
  }
}

private func line(from a: Point, to b: Point) -> Stroke { Stroke(samples: [Sample(point: a), Sample(point: b)], width: 2) }

@Test func aCopiedNoteIsPastedWithItsWritingWhereItWasTapped() throws {
  var page = Page()
  let note = StickyNote(frame: Rect(x: 100, y: 100, width: 100, height: 100))
  page.addNote(note)
  page.write([line(from: Point(110, 110), to: Point(130, 110))])
  let ids = Set([note.id]).union(InkGestures.writingOf(notes: [note.id], in: page))
  let clip = PageClip(strokes: page.strokes.filter { ids.contains($0.id) }, notes: page.notes ?? [])
  let pasted = page.paste(clip, at: Point(400, 500))
  #expect(pasted.count == 2 && pasted.isDisjoint(with: ids))
  let copy = try #require(page.notes?.last)
  #expect(copy.frame == Rect(x: 350, y: 450, width: 100, height: 100), "the paper is centred, not its writing")
  let writing = page.contents(of: copy.id).strokes
  #expect(writing.count == 1 && writing.first?.samples.first?.point == Point(360, 460))
  #expect(page.contents(of: note.id).strokes.count == 1, "the original keeps its own")
}

@Test func inkPastedOnAnOpenNoteBelongsToItAndInkCopiedFromANoteDoesNotGoBackThere() throws {
  var page = Page()
  let note = StickyNote(frame: Rect(x: 100, y: 100, width: 100, height: 100))
  page.addNote(note)
  page.write([line(from: Point(110, 110), to: Point(130, 110))])
  let clip = PageClip(strokes: page.strokes)
  page.paste(clip, at: Point(400, 500))
  #expect(page.strokes.last?.note == nil, "on the page it is the page's own")
  page.paste(clip, at: Point(150, 150))
  #expect(page.strokes.last?.note == note.id, "its paper would cover it otherwise")
  #expect(page.coveredStrokeIDs.isEmpty)

  var package = NotebookPackage(notebook: Notebook(pages: [page]))
  let element = try ElementClip.capture(title: "Word", page: page, ids: [page.strokes[0].id], assets: [:])
  try element.insert(into: &package, pageIndex: 0, at: Point(400, 700))
  #expect(package.notebook.pages[0].strokes.last?.note == nil)
}
