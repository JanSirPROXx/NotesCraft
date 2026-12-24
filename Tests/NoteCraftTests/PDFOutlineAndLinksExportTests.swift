import Foundation
import NoteCraftCore
import PDFKit
import Testing

@testable import NoteCraft

// The PDF of a notebook carries its outline as bookmarks, nested by level, and its links: web addresses and links
// between pages. Links to other notebooks are left out.
@Test func anExportedPDFHasTheOutlineAsBookmarksAndItsLinks() throws {
  wakePDFKit()
  var first = Page()
  let box = TextBox(origin: Point(40, 40), text: "See the end")
  first.texts = [box]
  var last = Page()
  let web = TextBox(origin: Point(40, 80), text: "Web")
  last.texts = [web]
  var notebook = Notebook(pages: [first, Page(), last])
  notebook.pages[0].links = [
    PageLink(anchors: [box.id], target: .page(notebook.pages[2].id)),
    PageLink(anchors: [box.id], target: .web("https://example.com/notes")),
  ]
  notebook.pages[2].links = [PageLink(anchors: [web.id], target: .document(UUID(), path: "Other.notecraft"))]
  notebook.outline = [
    OutlineEntry(title: "Start", page: notebook.pages[0].id, level: 0),
    OutlineEntry(title: "Middle", page: notebook.pages[1].id, level: 1),
    OutlineEntry(title: "End", page: notebook.pages[2].id, level: 0),
  ]
  let package = NotebookPackage(notebook: notebook)
  let data = try PDFEditor.export(package)
  let pdf = try #require(PDFDocument(data: data))

  let outline = try #require(pdf.outlineRoot)
  #expect(outline.numberOfChildren == 2)
  #expect(outline.child(at: 0)?.label == "Start")
  #expect(outline.child(at: 0)?.numberOfChildren == 1)
  #expect(outline.child(at: 0)?.child(at: 0)?.label == "Middle")
  #expect(outline.child(at: 1)?.label == "End")
  #expect(outline.child(at: 1)?.destination?.page === pdf.page(at: 2))

  let links = try #require(pdf.page(at: 0)).annotations.filter { $0.type == "Link" }
  #expect(links.contains { ($0.action as? PDFActionURL)?.url?.absoluteString == "https://example.com/notes" })
  #expect(links.contains { ($0.action as? PDFActionGoTo)?.destination.page === pdf.page(at: 2) })
  // The link to another notebook is not in the PDF.
  let lastLinks = try #require(pdf.page(at: 2)).annotations.filter { $0.type == "Link" }
  #expect(lastLinks.isEmpty)
}
