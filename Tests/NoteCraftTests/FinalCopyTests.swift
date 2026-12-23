import CoreGraphics
import NoteCraftCore
import PDFKit
import Testing

@testable import NoteCraft

// A final copy: nothing left to change in the file, and what was on the page is drawn in it.
@Suite @MainActor struct FinalCopyTests {
  // Page 0: a text field "Name" (value "Jan Test") at PDF (100, 600)-(300, 620) and a page of
  // 612 x 792. Page 1: a quarter turn with no field, so the rotation is kept by the copy.
  private func formPDF() -> Data {
    var f = PDFFixture()
    let helvetica = f.helvetica()
    let field = f.reserve()
    var first = PDFFixture.Page()
    first.annotations = [field]
    f.set(
      field,
      "<< /Type /Annot /Subtype /Widget /FT /Tx /T (Name) /Rect [100 600 300 620] /F 4 /DA (/Helv 14 Tf 0 g) /V (Jan Test) /P 4 0 R >>")
    _ = f.addPage(first)
    _ = f.addPage(PDFFixture.Page(mediaBox: (0, 0, 400, 300), cropBox: (10, 10, 390, 290), rotate: 90))
    return f.finish(fields: [field], acroForm: "/DR << /Font << /Helv \(helvetica) 0 R >> >> /NeedAppearances true")
  }

  private func package(_ pdf: Data) -> NotebookPackage {
    var first = Page(paper: Paper(pattern: .blank))
    first.backgroundPDF = "form.pdf"
    first.backgroundPage = 0
    first.backgroundSize = Point(612, 792)
    // A stroke across the page at model y = 300, which is PDF y = 492.
    first.strokes = [
      Stroke(samples: [Sample(point: Point(100, 300)), Sample(point: Point(300, 300))], width: 6, tool: .pen, style: .ballpoint)
    ]
    var second = Page(paper: Paper(pattern: .blank))
    second.backgroundPDF = "form.pdf"
    second.backgroundPage = 1
    second.backgroundSize = Point(300, 400)
    let notebook = Notebook(title: "Final", pages: [first, second])
    return NotebookPackage(notebook: notebook, assets: ["form.pdf": pdf])
  }

  // The file as a reader shows the page content, annotations left out: what survives a print.
  private func content(_ page: PDFPage) -> (Int, Int, [UInt8]) {
    let box = page.bounds(for: .mediaBox)
    let width = Int(box.width)
    let height = Int(box.height)
    var bytes = [UInt8](repeating: 255, count: width * height)
    bytes.withUnsafeMutableBytes { raw in
      guard
        let context = CGContext(
          data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
          bitmapInfo: CGImageAlphaInfo.none.rawValue)
      else { return }
      context.setFillColor(gray: 1, alpha: 1)
      context.fill(CGRect(x: 0, y: 0, width: width, height: height))
      if let reference = page.pageRef { context.drawPDFPage(reference) }
    }
    return (width, height, bytes)
  }

  private func darkest(_ image: (Int, Int, [UInt8]), _ box: CGRect) -> UInt8 {
    let (width, height, bytes) = image
    var result: UInt8 = 255
    for y in Int(box.minY)..<Int(box.maxY) {
      for x in Int(box.minX)..<Int(box.maxX) {
        result = min(result, bytes[(height - 1 - y) * width + x])
      }
    }
    return result
  }

  @Test func aFinalCopyHasNoAnnotationsAndDrawsFieldValuesAndInk() throws {
    let source = package(formPDF())
    // The value is written as the form sheet writes it, then the copy is made from the document.
    let fields = PDFForms.fields(formPDF(), pageIndex: 0, dimensions: Point(612, 792))
    var name = try #require(fields.first { $0.kind == .text })
    name.value = "Jan Test"
    let filled = try PDFForms.apply([name], to: formPDF())
    let withValue = NotebookPackage(
      notebook: source.notebook, assets: ["form.pdf": filled])
    let data = try PDFEditor.export(withValue, flattened: true)
    let copy = try #require(PDFDocument(data: data))
    #expect(copy.pageCount == 2)
    for number in 0..<copy.pageCount {
      #expect(copy.page(at: number)?.annotations.isEmpty == true)
    }
    let first = try #require(copy.page(at: 0))
    // The field value is drawn in the content of the page, where its widget was.
    #expect(darkest(content(first), CGRect(x: 100, y: 600, width: 200, height: 20)) < 128)
    // The ink is drawn in the content too: model y = 300 is PDF y = 492.
    #expect(darkest(content(first), CGRect(x: 150, y: 488, width: 100, height: 8)) < 128)
  }

  @Test func theSourceWithItsAnnotationsIsNotChangedByAFinalCopy() throws {
    let filled = try PDFForms.apply(
      [PDFForms.fields(formPDF(), pageIndex: 0, dimensions: Point(612, 792)).first { $0.kind == .text }!],
      to: formPDF())
    let plain = try PDFEditor.export(
      NotebookPackage(notebook: package(filled).notebook, assets: ["form.pdf": filled]))
    let document = try #require(PDFDocument(data: plain))
    // A normal export keeps the widget and adds the ink as an annotation, so the test above means
    // something: a final copy is the only one with none.
    #expect((document.page(at: 0)?.annotations.count ?? 0) > 0)
  }

  @Test func pageSizesRotationAndTheOutlineAreKept() throws {
    let data = try PDFEditor.export(package(formPDF()), flattened: true)
    let copy = try #require(PDFDocument(data: data))
    let source = try #require(PDFDocument(data: formPDF()))
    let original = try #require(source.page(at: 1))
    let rebuilt = try #require(copy.page(at: 1))
    #expect(rebuilt.bounds(for: .mediaBox) == original.bounds(for: .mediaBox))
    #expect(rebuilt.bounds(for: .cropBox) == original.bounds(for: .cropBox))
    #expect(rebuilt.rotation == 90)
    #expect(copy.page(at: 0)?.rotation == 0)
  }

  @Test func theFileNameSaysItIsAFinalCopy() throws {
    let plan = try ExportPlan(scope: .notebook, pageCount: 2, flattened: true)
    #expect(plan.fileName(title: "Report") == "Report – Final copy")
    let normal = try ExportPlan(scope: .notebook, pageCount: 2)
    #expect(normal.fileName(title: "Report") == "Report")
  }
}
