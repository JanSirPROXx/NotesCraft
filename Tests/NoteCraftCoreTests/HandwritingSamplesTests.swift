import Foundation
import Testing

@testable import NoteCraftCore

private func ink(_ points: [Point], tool: InkTool = .pen) -> Stroke {
  Stroke(samples: points.map { Sample(point: $0) }, tool: tool)
}
private let bow = (0...60).map { i in Point(100 + 8 * cos(Double(i) / 12), 50 + 8 * sin(Double(i) / 12)) }

@Test func onlyThePathsOfThePenAreTaken() throws {
  var page = Page()
  var marker = ink(bow, tool: .highlighter)
  marker.width = 12
  var tape = ink([Point(0, 0), Point(50, 0)])
  tape.tape = Tape()
  let shape = Stroke.shape(
    ShapeSpec(kind: .rectangle, center: Point(200, 200), width: 100, height: 60), color: .ink, width: 2)
  page.strokes = [marker, ink(bow), tape, shape, ink([Point(5, 6)])]
  page.texts = [TextBox(origin: Point(20, 30), text: "typed secret")]
  let samples = HandwritingSamples(notebook: Notebook(title: "Diary", pages: [Page(), page]))
  #expect(samples.pages.count == 1, "a page without handwriting is left out")
  #expect(samples.strokeCount == 2)
  let json = String(decoding: try JSONEncoder().encode(samples), as: UTF8.self)
  #expect(!json.contains("Diary") && !json.contains("typed secret"))
  #expect(!json.contains(page.id.uuidString) && !json.contains(page.strokes[1].id.uuidString))
}

@Test func aStrokeKeepsItsShapeWithFewerPoints() {
  let steps = HandwritingSamples.steps(bow)
  let kept = HandwritingSamples.points(steps)
  #expect(kept.count < bow.count * 3 / 5)
  #expect(kept.first == bow[0].onGrid && kept.last == bow[60].onGrid)
  for point in bow {
    let away = zip(kept, kept.dropFirst()).map { Editing.distance(point, toSegmentFrom: $0, to: $1) }.min()!
    #expect(away < HandwritingSamples.tolerance + 0.01)
  }
  #expect(HandwritingSamples.points(HandwritingSamples.steps([Point(5, 6)])) == [Point(5, 6)], "a dot stays")
}
extension Point {
  fileprivate var onGrid: Point { Point((x * 100).rounded() / 100, (y * 100).rounded() / 100) }
}

@Test func theArchiveNamesNoNotebook() throws {
  var page = Page()
  page.strokes = [ink(bow)]
  let samples = HandwritingSamples(notebook: Notebook(title: "Diary", pages: [page]))
  let files = try ZipArchive.read(try HandwritingSamples.archive([samples, samples]))
  #expect(files.keys.sorted() == ["notebook-001.json", "notebook-002.json"])
  #expect(try JSONDecoder().decode(HandwritingSamples.self, from: files["notebook-001.json"]!) == samples)
}

// An export of made-up notebooks, to try the tools in scripts/symbols without anybody's notes:
// `NOTECRAFT_SAMPLE_EXPORT=<file.zip>` writes it, and beside it what every stroke is
// (`{"page": {"stroke": symbol}}`, pages numbered through as notebook_strokes.py does).
private let sampleExport = ProcessInfo.processInfo.environment["NOTECRAFT_SAMPLE_EXPORT"]

@Test(.enabled(if: sampleExport != nil)) func anExportOfMadeUpNotebooks() throws {
  let path = try #require(sampleExport)
  var rng = SeededGenerator(seed: 7)
  let symbols = Dictionary(grouping: StockGlyphs.all, by: { $0.symbol }).filter { SymbolNet.symbols.contains($0.key) }
  let names = symbols.keys.sorted()
  var truth: [String: [String: String]] = [:]
  var notebooks: [HandwritingSamples] = []
  var number = 0
  // One hand is small, the other writes three times as large.
  for tall in [7.5, 22.0] {
    var notebook = Notebook(title: "Made up", pages: [])
    for _ in 0..<6 {
      number += 1
      var page = Page()
      var strokes: [String: String] = [:]
      for row in 0..<Int(700 / (tall * 3)) {
        var x = 30.0
        while x < 540 {
          // Two of three are symbols with space around them, the rest is joined-up writing.
          let word = Int.random(in: 0..<3, using: &rng) == 0
          let name = word ? "reject" : names.randomElement(using: &rng)!
          let lines: [[Point]]
          if word {
            let phase = Double.random(in: 0...6, using: &rng)
            lines = [(0...60).map { i in
              let t = Double(i) / 60
              return Point(t * 2.4, 0.6 + 0.3 * sin(t * 26 + phase) * cos(t * 9 + phase))
            }]
          } else {
            lines = StockGlyphs.perturbed(symbols[name]!.randomElement(using: &rng)!.strokes, strength: 0.8, using: &rng)
          }
          for line in lines {
            strokes["\(page.strokes.count)"] = name
            page.strokes.append(
              ink(line.map { Point(x + $0.x * tall, 40 + Double(row) * tall * 3 + $0.y * tall) }))
          }
          x += tall * (word ? 3.2 : 1.7)
        }
      }
      truth["\(number)"] = strokes
      notebook.pages.append(page)
    }
    notebooks.append(HandwritingSamples(notebook: notebook))
  }
  try HandwritingSamples.archive(notebooks).write(to: URL(fileURLWithPath: path))
  try JSONEncoder().encode(truth).write(to: URL(fileURLWithPath: path + ".truth.json"))
}
