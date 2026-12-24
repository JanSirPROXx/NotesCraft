import CoreGraphics
import Foundation
import NoteCraftCore
import PDFKit
import Testing

@testable import NoteCraft

// What the autosave of a lecture PDF costs: the whole PDF is exported again after every pause.
//   NOTECRAFT_COST_BENCHMARK=1 swift test -c release -Xswiftc -enable-testing --filter SaveCost
@Test(.enabled(if: ProcessInfo.processInfo.environment["NOTECRAFT_COST_BENCHMARK"] != nil))
func saveCostOfALecturePDF() throws {
  wakePDFKit()
  let clock = ContinuousClock()
  let slides = 80
  var base = Notebook(title: "base", pages: (0..<slides).map { n in
    var page = Page(paper: Paper(pattern: .blank))
    page.backgroundSize = Point(720, 540)
    page.texts = [TextBox(origin: Point(40, 60), text: "Slide \(n) of the lecture")]
    return page
  })
  base.kind = .notebook
  let baseData = try PageRenderer.export(NotebookPackage(notebook: base))
  print("SAVE lecture pdf: \(baseData.count / 1000) kB, \(slides) pages")

  var pages: [Page] = []
  for n in 0..<slides {
    var page = Page(paper: Paper(pattern: .blank))
    page.backgroundPDF = "lecture.pdf"
    page.backgroundPage = n
    page.backgroundSize = Point(720, 540)
    // Ink on every second slide, 250 strokes each: notes in a lecture.
    if n.isMultiple(of: 2) {
      for s in 0..<250 {
        let x = 40 + Double(s % 20) * 30
        let y = 60 + Double(s / 20) * 30
        page.strokes.append(
          Stroke(
            samples: (0..<40).map { i in
              let t = Double(i) / 39
              return Sample(point: Point(x + 10 * sin(t * 6), y + 14 * t), pressure: 0.5, altitude: 0.9)
            }, width: 1.5))
      }
    }
    pages.append(page)
  }
  let package = NotebookPackage(
    notebook: Notebook(title: "lecture", pages: pages), assets: ["lecture.pdf": baseData])

  var pdf = Data()
  let export = try clock.measure { pdf = try PDFEditor.export(package) }
  print("SAVE PDFEditor.export (whole lecture): \(export), \(pdf.count / 1000) kB")
  let manifest = try clock.measure { _ = try package.manifestDataForBenchmark() }
  print("SAVE sidecar manifest: \(manifest)")
}

extension NotebookPackage {
  fileprivate func manifestDataForBenchmark() throws -> Data {
    try JSONEncoder().encode(notebook)
  }
}
