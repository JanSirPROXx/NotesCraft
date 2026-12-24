import CoreGraphics
import NoteCraftCore

// How a sticky note is drawn: a square of coloured paper with a soft shadow, and its writing on
// top of it (drawn by `PageRenderer.renderContent`). A folded note is a small marker with a turned
// corner. Everything is fills, paths and one shadow, so a tile, the page cache and an exported
// picture show the same thing.
extension PageRenderer {
  // The area a note takes on the page, with its shadow: what a tile has to cover to show it.
  nonisolated static func noteArea(_ note: StickyNote) -> CGRect {
    let r = note.shown
    return CGRect(x: r.x, y: r.y, width: r.width, height: r.height).insetBy(dx: -12, dy: -12)
  }

  nonisolated static func drawPaper(of note: StickyNote, in c: CGContext) {
    let r = note.frame
    let rect = CGRect(x: r.x, y: r.y, width: r.width, height: r.height)
    let path = CGPath(roundedRect: rect, cornerWidth: 3, cornerHeight: 3, transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: 2), blur: 6, color: CGColor(gray: 0, alpha: 0.22))
    c.setFillColor(color(note.color))
    c.addPath(path)
    c.fillPath()
    c.restoreGState()
    // The turned corner at the top right is what a tap folds the note by.
    let corner = 14.0
    c.setFillColor(color(note.color.darkened(0.2)))
    c.move(to: CGPoint(x: rect.maxX - corner, y: rect.minY))
    c.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + corner))
    c.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
    c.closePath()
    c.fillPath()
    // A hairline in a darker shade, so a pale paper keeps its edge on a white page.
    c.setStrokeColor(color(note.color.darkened(0.3), alpha: 0.35))
    c.setLineWidth(0.6)
    c.addPath(path)
    c.strokePath()
  }

  nonisolated static func drawFoldedNote(_ note: StickyNote, in c: CGContext) {
    let m = note.marker
    let rect = CGRect(x: m.x, y: m.y, width: m.width, height: m.height)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: 1), blur: 3, color: CGColor(gray: 0, alpha: 0.2))
    c.setFillColor(color(note.color))
    c.addPath(CGPath(roundedRect: rect, cornerWidth: 3, cornerHeight: 3, transform: nil))
    c.fillPath()
    c.restoreGState()
    // A turned corner at the bottom right and three lines of writing: what a folded pad looks like.
    let corner = rect.width * 0.32
    c.setFillColor(color(note.color.darkened(0.22)))
    c.move(to: CGPoint(x: rect.maxX - corner, y: rect.maxY))
    c.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - corner))
    c.addLine(to: CGPoint(x: rect.maxX - corner, y: rect.maxY - corner))
    c.closePath()
    c.fillPath()
    c.setStrokeColor(color(note.color.darkened(0.45), alpha: 0.6))
    c.setLineWidth(1.2)
    c.setLineCap(.round)
    for k in 0..<3 {
      let y = rect.minY + 10 + Double(k) * 7
      c.move(to: CGPoint(x: rect.minX + 8, y: y))
      c.addLine(to: CGPoint(x: rect.maxX - 8 - Double(k) * 4, y: y))
    }
    c.strokePath()
  }
}
