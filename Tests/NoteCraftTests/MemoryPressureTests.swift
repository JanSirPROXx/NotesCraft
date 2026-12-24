import CoreGraphics
import NoteCraftCore
import Testing

@testable import NoteCraft

// A memory warning lets go of the PDF documents kept for the pages, and a page that is drawn
// afterwards reads them again with the same result.
@MainActor @Test func memoryWarningReleasesPDFDocumentsAndPagesStillDraw() throws {
  var background = Page()
  background.strokes = [Stroke(samples: [Sample(point: Point(100, 100))], color: .red, width: 50)]
  let pdf = try PageRenderer.export(NotebookPackage(notebook: Notebook(pages: [background])))
  var page = Page()
  page.backgroundPDF = "background.pdf"
  page.backgroundPage = 0
  func draw() throws -> [UInt8] {
    let context = try #require(
      CGContext(
        data: nil, width: 595, height: 842, bitsPerComponent: 8, bytesPerRow: 595 * 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    PageRenderer.render(page, assets: ["background.pdf": pdf], in: context)
    let data = try #require(context.data)
    return Array(UnsafeRawBufferPointer(start: data, count: 595 * 842 * 4).bindMemory(to: UInt8.self))
  }
  let before = try draw()
  #expect(PageRenderer.cachedDocumentCount > 0)
  PageRenderer.releaseCaches()
  #expect(PageRenderer.cachedDocumentCount == 0)
  #expect(try draw() == before)
}
