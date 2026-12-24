import Foundation
import Testing

@testable import NoteCraftCore

// What one finished pen stroke costs on a page that is already full of handwriting, measured on the
// parts that run for every stroke (the main thread) and on the autosave that follows a pause. Printed,
// not asserted: they show where a hitch can come from. Run in release for numbers that mean something:
//   NOTECRAFT_COST_BENCHMARK=1 swift test -c release -Xswiftc -enable-testing --filter CommitCost
private func handwritingPage(strokes count: Int = 1620, samplesPerStroke: Int = 60) -> Page {
  var page = Page()
  for n in 0..<count {
    let x = 40 + Double(n % 90) * 6
    let y = 50 + Double(n / 90) * 22
    let samples = (0..<samplesPerStroke).map { i -> Sample in
      let t = Double(i) / Double(samplesPerStroke - 1)
      return Sample(
        point: Point(x + 6 * sin(t * 6.28), y + 14 * t), pressure: 0.4 + 0.3 * t,
        altitude: 0.9)
    }
    page.strokes.append(Stroke(samples: samples, width: 1.5))
  }
  return page
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["NOTECRAFT_COST_BENCHMARK"] != nil))
func commitCostOnAFullPage() throws {
  let clock = ContinuousClock()
  func time(_ label: String, repeats: Int = 1, _ body: () throws -> Void) rethrows {
    let t = try clock.measure { for _ in 0..<repeats { try body() } }
    print("COMMIT \(label): \(t / repeats)")
  }
  let page = handwritingPage()
  var notebook = Notebook(title: "bench", pages: (0..<20).map { _ in handwritingPage() })
  notebook.pages[0] = page
  let package = NotebookPackage(notebook: notebook)
  let newStroke = Stroke(
    samples: (0..<40).map { Sample(point: Point(300 + Double($0), 300 + Double($0) * 0.2)) }, width: 1.5)

  // The model update for one stroke, as `Workspace.edit` does it.
  var undo: [NotebookPackage] = []
  var current = package
  time("edit: snapshot for undo + append one stroke", repeats: 50) {
    undo.append(current)
    current.notebook.pages[0].strokes.append(newStroke)
    current.notebook.revision += 1
    if undo.count > 60 { undo.removeFirst() }
  }
  // The canvas compares the old and the new page to decide what to redraw.
  var after = page
  after.strokes.append(newStroke)
  time("Page == Page (one stroke added)", repeats: 50) { _ = page == after }
  time("PageDiff.change", repeats: 50) { _ = PageDiff.change(from: page, to: after) }
  time("scratchOutcome on a plain stroke", repeats: 50) {
    _ = InkGestures.scratchOutcome(newStroke.samples.map(\.point), strokes: page.strokes)
  }
  time("pruneMissingAssets (20 pages)", repeats: 50) {
    var copy = current
    copy.pruneMissingAssets()
  }

  // The autosave after a pause: the whole notebook is encoded, however little changed.
  var data = Data()
  try time("autosave: manifest.json of 20 full pages") { data = try package.manifestData() }
  print("COMMIT manifest size: \(data.count / 1_000_000) MB")
  let one = NotebookPackage(notebook: Notebook(title: "one", pages: [page]))
  try time("autosave: manifest.json of 1 full page") { data = try one.manifestData() }
  print("COMMIT manifest size (1 page): \(data.count / 1_000_000) MB")
}

// What sorting the keys of the manifest costs: the autosave encodes the whole notebook again, so
// every key of every sample is sorted each time. Printed for the measurement only.
@Test(.enabled(if: ProcessInfo.processInfo.environment["NOTECRAFT_COST_BENCHMARK"] != nil))
func manifestEncodingWithAndWithoutSortedKeys() throws {
  let notebook = Notebook(title: "bench", pages: (0..<20).map { _ in handwritingPage() })
  let clock = ContinuousClock()
  for (label, sorted) in [("sorted keys", true), ("unsorted keys", false), ("sorted keys", true), ("unsorted keys", false)] {
    let encoder = JSONEncoder()
    if sorted { encoder.outputFormatting = [.sortedKeys] }
    var size = 0
    let t = try clock.measure { size = try encoder.encode(notebook).count }
    print("ENCODE \(label): \(t) for \(size / 1_000_000) MB")
  }
}
