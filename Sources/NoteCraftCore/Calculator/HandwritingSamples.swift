import Foundation

// Pen strokes from notebooks as they were written while taking notes: what the calculator pen's network
// learns from (docs/CALCULATOR.md, "Data from normal writing"). Only the paths of the pen are taken, in
// writing order. No title, typed text, picture, PDF page, colour, date or identifier goes with them.
// What the strokes mean is worked out later, on the Mac (scripts/symbols).
public struct HandwritingSamples: Codable, Equatable, Sendable {
  public struct Page: Codable, Equatable, Sendable {
    // One list of whole numbers per stroke, in hundredths of a point: x and y of the first point, then
    // the step to each next one. A page of handwriting is a hundred thousand samples; without the ones
    // that lie on the line between their neighbours, and written as steps, it is far less.
    public var strokes: [[Int]]
  }
  public var version = 1
  public var pages: [Page] = []
  public var strokeCount: Int { pages.reduce(0) { $0 + $1.strokes.count } }

  // How far a dropped sample may lie from the line that replaces it, in points. The network sees a
  // symbol 20 pixels tall, so this is about a tenth of a pixel for handwriting of an ordinary size.
  static let tolerance = 0.05

  public init(notebook: Notebook) {
    pages = notebook.pages.compactMap { page in
      let strokes = page.strokes.filter(Self.isHandwriting).map { Self.steps($0.samples.map(\.point)) }
      return strokes.isEmpty ? nil : Page(strokes: strokes)
    }
  }

  // Ink of a pen. Marker, tape and drawn shapes are not writing.
  static func isHandwriting(_ stroke: Stroke) -> Bool {
    stroke.tool == .pen && stroke.tape == nil && stroke.shape == nil && !stroke.samples.isEmpty
  }

  static func steps(_ points: [Point]) -> [Int] {
    var out: [Int] = []
    var last = (x: 0, y: 0)
    for point in Editing.simplify(points, tolerance: tolerance) {
      let next = (x: Int((point.x * 100).rounded()), y: Int((point.y * 100).rounded()))
      out.append(next.x - last.x)
      out.append(next.y - last.y)
      last = next
    }
    return out
  }
  // The points of a stroke again.
  static func points(_ steps: [Int]) -> [Point] {
    var x = 0
    var y = 0
    return stride(from: 0, to: steps.count - 1, by: 2).map { i in
      x += steps[i]
      y += steps[i + 1]
      return Point(Double(x) / 100, Double(y) / 100)
    }
  }

  // One file with the handwriting of several notebooks, each under a number instead of its name.
  public static func archive(_ notebooks: [HandwritingSamples]) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    var files: [String: Data] = [:]
    for (i, samples) in notebooks.enumerated() {
      files[String(format: "notebook-%03d.json", i + 1)] = try encoder.encode(samples)
    }
    return try ZipArchive.write(files)
  }
}
