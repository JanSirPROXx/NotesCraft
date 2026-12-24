import CoreGraphics
import CoreText
import Foundation
import NoteCraftCore

// What was read from the writing and the scans of a page, laid over it in an exported PDF as text that is not
// drawn: a PDF reader finds, marks and copies it where the ink is, and the page looks the same. Only words that
// were read with certainty, and none that the page does not show.
struct TextLayer: Sendable {
  // By the page's ID; a page without anything to add has no entry.
  private(set) var pages: [UUID: [[HandwrittenWord]]] = [:]
  static let none = TextLayer()

  subscript(page: UUID) -> [[HandwrittenWord]]? { pages[page] }

  mutating func add(_ lines: [[HandwrittenWord]], for page: Page) {
    let shown = Self.shown(lines, on: page)
    if !shown.isEmpty { pages[page.id] = shown }
  }

  // Without the words that tape hides, that are on a folded sticky note, or that lie under an open one.
  static func shown(_ lines: [[HandwrittenWord]], on page: Page) -> [[HandwrittenWord]] {
    let covered = page.coveredStrokeIDs
    let hidden = covered.isEmpty ? [] : page.strokes.filter { covered.contains($0.id) }.map(\.bounds)
    return HandwritingText.uncovered(lines, under: page.strokes).map { line in
      line.filter { word in
        let middle = Point(word.bounds.x + word.bounds.width / 2, word.bounds.y + word.bounds.height / 2)
        return word.sure && !word.text.isEmpty && !hidden.contains { $0.contains(middle) }
      }
    }.filter { !$0.isEmpty }
  }

  // Draws nothing that can be seen. `c` is in page units with y running down, as `renderContent` leaves it.
  static func draw(_ lines: [[HandwrittenWord]], in c: CGContext) {
    c.saveGState()
    c.setTextDrawingMode(.invisible)
    for line in lines {
      // One size for a line, so that a reader sees its words as one line and not as many.
      let heights = line.map(\.bounds.height).sorted()
      let size = max(4, heights[heights.count / 2] * 0.8)
      let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
      for word in line where word.bounds.width > 0 {
        let text = CTLineCreateWithAttributedString(
          NSAttributedString(
            string: word.text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
        let width = CTLineGetTypographicBounds(text, nil, nil, nil)
        // Drawn by its glyphs: a line drawn as a whole keeps the distances of its letters unscaled.
        guard width > 0 else { continue }
        // As wide as the word is written, on a line a third of the size below its middle.
        c.textMatrix = CGAffineTransform(
          a: word.bounds.width / width, b: 0, c: 0, d: -1, tx: 0, ty: 0)
        c.textPosition = CGPoint(
          x: word.bounds.x, y: word.bounds.y + word.bounds.height / 2 + size * 0.35)
        for run in (CTLineGetGlyphRuns(text) as? [CTRun]) ?? [] {
          let count = CTRunGetGlyphCount(run), all = CFRange(location: 0, length: 0)
          var glyphs = [CGGlyph](repeating: 0, count: count)
          var positions = [CGPoint](repeating: .zero, count: count)
          CTRunGetGlyphs(run, all, &glyphs)
          CTRunGetPositions(run, all, &positions)
          // Letters Helvetica does not have come in a run with a font of their own.
          let attributes = CTRunGetAttributes(run) as NSDictionary
          let own = attributes[kCTFontAttributeName as String].map { $0 as! CTFont } ?? font
          CTFontDrawGlyphs(own, &glyphs, &positions, count, c)
        }
      }
    }
    c.restoreGState()
  }
}
