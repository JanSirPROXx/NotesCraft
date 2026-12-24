import NoteCraftCore
import PDFKit

// A final copy: every page is drawn into the content of a new PDF, so nothing in it can be changed
// any more. The source PDF's own content is copied as it is (text stays selectable), its widgets
// and annotations are drawn as their appearances, and the notebook's ink, text, images and tape
// are drawn as vector content on top, through the same renderer the screen uses. No annotation,
// widget or bitmap of the page is added: the file has none to change.
//
// The page boxes are the source's: media box and crop box are copied, and the rotation is set
// after the file is written (a CGPDF page has no rotation of its own). The outline is kept. Links
// are dropped with the other annotations, since a link is an annotation.
enum FlatExport {
  nonisolated static func export(
    _ package: NotebookPackage, text: TextLayer = .none, afterPage: ((ExportProgress) throws -> Void)?
  ) throws -> Data {
    let data = NSMutableData()
    guard let consumer = CGDataConsumer(data: data),
      let c = CGContext(consumer: consumer, mediaBox: nil, nil)
    else { throw PackageError.invalidPackage }
    var originals: [String: PDFDocument] = [:]
    var pageMap: [String: [Int: Int]] = [:]
    for (index, page) in package.notebook.pages.enumerated() {
      if let name = page.backgroundPDF, let number = page.backgroundPage {
        if pageMap[name]?[number] == nil { pageMap[name, default: [:]][number] = index }
      }
    }
    var rotations: [Int] = []
    var attributes: [AnyHashable: Any]?
    let total = package.notebook.pages.count
    for (index, page) in package.notebook.pages.enumerated() {
      try autoreleasepool {
        try drawPage(
          page, text: text[page.id], package: package, originals: &originals, context: c,
          rotations: &rotations, attributes: &attributes)
      }
      try afterPage?(ExportProgress(completed: index + 1, total: total))
    }
    c.closePDF()
    guard let flat = PDFDocument(data: data as Data) else { throw PackageError.invalidPackage }
    for (index, rotation) in rotations.enumerated() {
      flat.page(at: index)?.rotation = rotation
    }
    if let attributes { flat.documentAttributes = attributes }
    PDFEditor.attachOutline(to: flat, package: package, originals: originals, pageMap: pageMap)
    guard let result = flat.dataRepresentation() else { throw PackageError.invalidPackage }
    return result
  }

  private nonisolated static func drawPage(
    _ page: Page, text: [[HandwrittenWord]]?, package: NotebookPackage, originals: inout [String: PDFDocument],
    context c: CGContext, rotations: inout [Int], attributes: inout [AnyHashable: Any]?
  ) throws {
    guard let name = page.backgroundPDF, let number = page.backgroundPage else {
      // A blank page is drawn the way `PageRenderer.export` draws it: paper, then the content, with
      // y running down from the top of the page.
      let size = page.dimensions
      beginPage(c, media: CGRect(x: 0, y: 0, width: size.x, height: size.y), crop: nil)
      c.saveGState()
      c.translateBy(x: 0, y: size.y)
      c.scaleBy(x: 1, y: -1)
      PageRenderer.renderContent(
        page, assets: package.assets, in: c, backgroundDocument: nil, includeBackground: true)
      if let text { TextLayer.draw(text, in: c) }
      c.restoreGState()
      c.endPDFPage()
      rotations.append(0)
      return
    }
    if originals[name] == nil, let bytes = package.assets[name] {
      originals[name] = PDFDocument(data: bytes)
    }
    guard let original = originals[name] else { throw PackageError.invalidPackage }
    guard !original.isLocked else { throw PackageError.lockedPDF }
    guard let source = original.page(at: number), let reference = source.pageRef else {
      throw PackageError.invalidPackage
    }
    if attributes == nil { attributes = original.documentAttributes }
    let media = source.bounds(for: .mediaBox)
    beginPage(c, media: media, crop: source.bounds(for: .cropBox))
    // The source's own content, then its widgets and annotations as their appearances (what a
    // reader shows for a filled field). Links and hidden annotations are not part of a print.
    c.drawPDFPage(reference)
    for annotation in source.annotations
    where annotation.shouldDisplay && annotation.type != "Link" && annotation.type != "Popup" {
      annotation.draw(with: .mediaBox, in: c)
    }
    // The notebook's content, in the page's own coordinates: the inverse of the drawing transform
    // the renderer uses for the background, so ink lands where it was written over the PDF.
    let size = page.dimensions
    let drawing = reference.getDrawingTransform(
      .mediaBox, rect: CGRect(x: 0, y: 0, width: size.x, height: size.y), rotate: 0,
      preserveAspectRatio: true)
    let flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.y)
    c.saveGState()
    c.concatenate(flip.concatenating(drawing.inverted()))
    PageRenderer.renderContent(
      page, assets: package.assets, in: c, backgroundDocument: nil, includeBackground: false)
    if let text { TextLayer.draw(text, in: c) }
    c.restoreGState()
    c.endPDFPage()
    rotations.append(source.rotation)
  }

  private nonisolated static func beginPage(_ c: CGContext, media: CGRect, crop: CGRect?) {
    var info: [String: Any] = [kCGPDFContextMediaBox as String: rectData(media)]
    if let crop { info[kCGPDFContextCropBox as String] = rectData(crop) }
    c.beginPDFPage(info as CFDictionary)
  }

  private nonisolated static func rectData(_ rect: CGRect) -> Data {
    var value = rect
    return withUnsafeBytes(of: &value) { Data($0) }
  }
}
