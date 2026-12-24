import NoteCraftCore

#if os(macOS)
  import AppKit
#else
  import UIKit
#endif

// Finds the check box under a tap. The box is laid out as it is drawn (`PageRenderer.drawText`), so the place of
// the marker is the one that is seen.
enum CheckBoxTaps {
  // The start (in `box.text`) of the check list line whose box is at `point` (page units). `tolerance` is how far
  // beside it a finger may land; the text itself is not part of it, a tap there edits the text.
  static func paragraph(in box: TextBox, at point: Point, tolerance: Double) -> Int? {
    let isCheckBox = { (kind: ParagraphKind?) in kind == .checkOpen || kind == .checkDone }
    guard (box.rotation ?? 0) == 0, box.paragraphs?.contains(where: { isCheckBox($0.kind) }) == true else {
      return nil
    }
    let storage = NSTextStorage(attributedString: TextBoxText.attributed(box))
    let layout = NSLayoutManager()
    storage.addLayoutManager(layout)
    let bounds = box.layoutBounds
    let container = NSTextContainer(size: CGSize(width: bounds.width, height: .greatestFiniteMagnitude))
    container.lineFragmentPadding = 0
    layout.addTextContainer(container)
    layout.ensureLayout(for: container)
    let x = point.x - bounds.x
    let y = point.y - bounds.y
    var nearest: (start: Int, distance: Double)?
    var drawn = 0
    for row in TextBoxText.rows(box) {
      let place = drawn
      drawn += row.range.count + 1 + (row.kind == nil ? 0 : row.marker.utf16.count + 1)
      guard isCheckBox(row.kind), x >= -tolerance, x <= row.indent, place < storage.length else { continue }
      let line = layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: place), effectiveRange: nil)
      let distance = max(0, line.minY - y, y - line.maxY)
      if distance <= tolerance, distance < nearest?.distance ?? .infinity {
        nearest = (row.range.lowerBound, distance)
      }
    }
    return nearest?.start
  }
}
