import NoteCraftCore
import PDFKit
import XCTest

@testable import NoteCraft

// The same rule as `aTurnedOrShiftedPDFPageIsDrawnWhereItBelongs` of the package tests, on iOS: PDFKit is a
// different build there, and what `PDFPage.draw` turns by itself is not written down anywhere.
final class PDFPagePlacementTests: XCTestCase {
  @MainActor func testATurnedPDFPageIsDrawnWhereItBelongs() throws {
    for rotation in [0, 90, 180, 270] {
      let data = NSMutableData()
      var box = CGRect(x: 0, y: 0, width: 400, height: 300)
      let context = try XCTUnwrap(CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil))
      context.beginPDFPage(nil)
      context.setFillColor(CGColor(gray: 0, alpha: 1))
      context.fill(CGRect(x: 40, y: 200, width: 120, height: 50))
      context.endPDFPage()
      context.closePDF()
      let source = try XCTUnwrap(PDFDocument(data: data as Data))
      source.page(at: 0)?.rotation = rotation
      let file = try XCTUnwrap(source.dataRepresentation())
      var page = try XCTUnwrap(try PageRenderer.importPDF(file).first)
      page.backgroundPDF = "page.pdf"
      let document = try XCTUnwrap(PDFDocument(data: file))
      let plain = try drawn(page, document, annotations: false)
      let full = try drawn(page, document, annotations: true)
      XCTAssertGreaterThan(plain.filter { $0 < 100 }.count, 5500, "the bar of 120 by 50 is on the page")
      let different = zip(plain, full).filter { abs(Int($0) - Int($1)) > 60 }.count
      XCTAssertLessThan(different, 400, "\(different) pixels differ at \(rotation) degrees")
    }
  }

  @MainActor private func drawn(_ page: Page, _ document: PDFDocument, annotations: Bool) throws -> [UInt8] {
    let size = page.dimensions
    let c = try XCTUnwrap(
      CGContext(
        data: nil, width: Int(size.x), height: Int(size.y), bitsPerComponent: 8, bytesPerRow: Int(size.x),
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
    c.translateBy(x: 0, y: size.y)
    c.scaleBy(x: 1, y: -1)
    PageRenderer.renderContent(
      page, assets: [:], in: c, backgroundDocument: document, includePDFAnnotations: annotations)
    return Array(try XCTUnwrap(c.makeImage()?.dataProvider?.data as Data?))
  }
}
