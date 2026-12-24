import CoreGraphics
import Foundation
import NoteCraftCore
import PDFKit
import Testing

@testable import NoteCraft

// The words that were read, laid over an exported page: found where the ink is, never seen.
@MainActor @Suite struct TextLayerTests {
  // Three words side by side, as wide as the wave that stands for the writing.
  private struct Reader: HandwritingRecognizing {
    let version = "test"
    func read(_ strokes: [Stroke]) async throws -> [[HandwrittenWord]] {
      guard !strokes.isEmpty else { return [] }
      return [[("Termin", true), ("Keller", false), ("neun", true)].enumerated().map { index, word in
        HandwrittenWord(
          text: word.0, bounds: Rect(x: 100 + Double(index) * 62, y: 288, width: 56, height: 24), sure: word.1)
      }]
    }
    func readPicture(_ image: CGImage) async throws -> [[HandwrittenWord]] { [] }
  }
  private let reader = Reader()

  private func written(background: String? = nil, assets: [String: Data] = [:]) -> NotebookPackage {
    var page = Page(paper: Paper(pattern: .blank))
    page.backgroundPDF = background
    if background != nil { page.backgroundPage = 0 }
    // Three words of 60 points each, 300 points from the top.
    page.strokes = [
      Stroke(samples: stride(from: 100.0, through: 280, by: 4).map {
        Sample(point: Point($0, 300 + 12 * sin($0 / 6)))
      })
    ]
    return NotebookPackage(notebook: Notebook(pages: [page]), assets: assets)
  }
  private func layer(_ package: NotebookPackage) async throws -> TextLayer {
    try await PageReader.layer(of: package, kept: nil, reader: reader) { _ in }
  }
  private func pixels(_ data: Data) throws -> Data {
    let page = try #require(PDFDocument(data: data)?.page(at: 0))
    let box = page.bounds(for: .mediaBox)
    let context = try #require(
      CGContext(
        data: nil, width: Int(box.width), height: Int(box.height), bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: box.width, height: box.height))
    page.draw(with: .mediaBox, to: context)
    return Data(bytes: try #require(context.data), count: context.bytesPerRow * context.height)
  }

  @Test(arguments: [false, true]) func handwritingIsFoundInTheExportedPDFWhereItIsWritten(flattened: Bool) async throws {
    let package = written()
    let data = try PDFEditor.export(package, flattened: flattened, text: try await layer(package))
    let document = try #require(PDFDocument(data: data))
    let found = document.findString("termin", withOptions: .caseInsensitive)
    let selection = try #require(found.first)
    let page = try #require(document.page(at: 0))
    let place = selection.bounds(for: page)
    let height = page.bounds(for: .mediaBox).height
    #expect(found.count == 1)
    #expect(abs(place.minX - 100) < 3 && abs(place.maxX - 156) < 3, "\(place)")
    #expect(abs((height - place.midY) - 300) < 14, "\(place)")
    #expect(document.string?.contains("neun") == true)
    #expect(document.string?.contains("Keller") == false, "it was not read with certainty")
    let plain = try PDFEditor.export(package, flattened: flattened)
    #expect(PDFDocument(data: plain)?.string?.contains("Termin") != true)
    #expect(try pixels(data) == pixels(plain), "nothing of the text is seen")
  }

  @Test func thePDFUnderTheWritingKeepsItsOwnText() async throws {
    var printed = Page(paper: Paper(pattern: .blank))
    printed.texts = [TextBox(origin: Point(80, 100), text: "Printed nebula")]
    let source = try PageRenderer.export(NotebookPackage(notebook: Notebook(pages: [printed])))
    let package = written(background: "source.pdf", assets: ["source.pdf": source])
    let text = try await layer(package)
    for flattened in [false, true] {
      let document = try #require(
        PDFDocument(data: try PDFEditor.export(package, flattened: flattened, text: text)))
      #expect(document.findString("nebula", withOptions: .caseInsensitive).count == 1)
      #expect(document.findString("Termin", withOptions: .caseInsensitive).count == 1)
    }
  }

  @Test func whatThePageHidesIsNotInTheFile() async throws {
    var package = written()
    var strip = Stroke(samples: [Sample(point: Point(90, 300)), Sample(point: Point(170, 300))], width: 60)
    strip.tape = Tape(pattern: .plain, revealed: false)
    package.notebook.pages[0].strokes.append(strip)
    var text = try PDFDocument(data: PDFEditor.export(package, text: try await layer(package)))?.string ?? ""
    #expect(!text.contains("Termin") && text.contains("neun"))

    package = written()
    let note = StickyNote(frame: Rect(x: 80, y: 250, width: 220, height: 200), folded: true)
    package.notebook.pages[0].addNote(note)
    package.notebook.pages[0].strokes[0].note = note.id
    text = try PDFDocument(data: PDFEditor.export(package, text: try await layer(package)))?.string ?? ""
    #expect(!text.contains("Termin") && !text.contains("neun"), "a folded note is only its marker")
  }

  @Test func theJobReadsBeforeItRendersAndCanBeStoppedMeanwhile() async throws {
    let package = written()
    let plan = try ExportPlan(scope: .notebook, notebook: package.notebook)
    let reader = reader
    let job = ExportJob()
    var result: Result<Data, any Error>?
    job.start(package, plan: plan, read: { package, progress in
      try await PageReader.layer(of: package, kept: nil, reader: reader, progress: progress)
    }) { result = $0 }
    #expect(job.phase == .reading(ExportProgress(completed: 0, total: 1)))
    try await eventually { result != nil }
    #expect(PDFDocument(data: try #require(try result?.get()))?.string?.contains("Termin") == true)

    result = nil
    job.start(package, plan: plan, read: { _, _ in
      try await Task.sleep(for: .seconds(60))
      return .none
    }) { result = $0 }
    job.cancel()
    #expect(job.phase == .stopping)
    try await eventually { !job.isRunning }
    #expect(result == nil)
  }
}
