import Foundation
import NoteCraftCore
import Testing

@testable import NoteCraft

// Words typed on a folded sticky note are found: folding tidies a note away, it does not hide it.
// Only a strip of tape hides words. Their highlight marks the marker, the only place that is drawn.
@MainActor @Test func aWordOnAFoldedNoteIsFoundAndItsHighlightMarksTheMarker() {
  var page = Page(paper: Paper(pattern: .blank))
  let note = StickyNote(frame: Rect(x: 100, y: 100, width: 200, height: 200), folded: true)
  page.addNote(note)
  var text = TextBox(origin: Point(130, 160), text: "Milk and eggs")
  text.note = note.id
  page.texts = [text]
  let package = NotebookPackage(notebook: Notebook(pages: [page]))
  let found = DocumentSearch.find(package, query: "milk")
  #expect(found.count == 1)
  #expect(found.first?.highlights == [note.marker])
  // An open note shows its words where they are written.
  var open = page
  open.setNoteFolded(note.id, false)
  let shown = DocumentSearch.find(NotebookPackage(notebook: Notebook(pages: [open])), query: "milk")
  #expect(shown.first?.highlights == [text.bounds])
}
