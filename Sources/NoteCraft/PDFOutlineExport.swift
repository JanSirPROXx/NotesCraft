import NoteCraftCore
import PDFKit

// The notebook's outline as the PDF's own outline (bookmarks): one node per entry, nested by level, each
// pointing at the top of its page in the export. The source PDFs' outlines follow it (see `attachOutline`).
enum NotebookPDFOutline {
  // Pages of the export are the pages of the notebook, in order, so an entry's page index is its place in the
  // notebook. Entries whose page is not there are skipped.
  static func nodes(_ package: NotebookPackage, in result: PDFDocument) -> [PDFOutline] {
    guard let entries = package.notebook.outline, !entries.isEmpty else { return [] }
    var positions: [UUID: Int] = [:]
    for (i, p) in package.notebook.pages.enumerated() where positions[p.id] == nil { positions[p.id] = i }
    var roots: [PDFOutline] = []
    var stack: [(level: Int, node: PDFOutline)] = []
    for entry in entries {
      guard let index = positions[entry.page], let page = result.page(at: index) else { continue }
      while let last = stack.last, last.level >= entry.level { stack.removeLast() }
      let node = PDFOutline()
      node.label = entry.title
      node.destination = PDFDestination(page: page, at: CGPoint(x: 0, y: page.bounds(for: .mediaBox).height))
      node.isOpen = false
      if let parent = stack.last?.node {
        parent.insertChild(node, at: parent.numberOfChildren)
      } else {
        roots.append(node)
      }
      stack.append((entry.level, node))
    }
    return roots
  }
}
