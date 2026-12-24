import Foundation
import NoteCraftCore

#if os(macOS)
  import AppKit
  typealias BoxFont = NSFont
  typealias BoxColor = NSColor
#else
  import UIKit
  typealias BoxFont = UIFont
  typealias BoxColor = UIColor
#endif

// The one place that turns a text box into styled text. The page renderer, tiles, thumbnails and the PDF
// use it, so they agree. Paragraph markers (bullet, number, check box) are drawn here; they are not part of
// `TextBox.text`.
nonisolated enum TextBoxText {
  // One line of the box (up to its newline) and what stands in front of it.
  struct Row {
    var range: Range<Int>
    var kind: ParagraphKind?
    var number = 0
    var indent = 0.0
    var marker: String { kind?.marker(number: number) ?? "" }
  }
  static func rows(_ box: TextBox) -> [Row] {
    let ns = box.text as NSString
    let kinds = Dictionary((box.paragraphs ?? []).map { ($0.start, $0.kind) }, uniquingKeysWith: { a, _ in a })
    var rows: [Row] = []
    var start = 0
    while true {
      let end = lineEnd(ns, from: start)
      var row = Row(range: start..<end, kind: kinds[start])
      if row.kind != nil { row.indent = box.size * 1.3 }
      if row.kind == .number { row.number = rows.last?.kind == .number ? rows[rows.count - 1].number + 1 : 1 }
      rows.append(row)
      if end >= ns.length { break }
      start = end + 1
    }
    // The items of one numbered list line up, also from the tenth on.
    var digits = 0
    for i in rows.indices.reversed() {
      guard rows[i].kind == .number else { digits = 0; continue }
      digits = max(digits, String(rows[i].number).count)
      rows[i].indent = box.size * (1.3 + 0.65 * Double(digits - 1))
    }
    return rows
  }

  // `markers: false` gives the text an editor shows: the same indents, the markers are drawn beside it.
  static func attributed(_ box: TextBox, markers: Bool = true) -> NSAttributedString {
    let ns = box.text as NSString
    let runs = box.runs ?? []
    let result = NSMutableAttributedString()
    for row in rows(box) {
      let style = paragraphStyle(box, row: row, markers: markers)
      let plain = attributes(box, style: [], paragraph: style)
      if markers, row.kind != nil {
        var marked = plain
        marked[.font] = markerFont(box, row)
        result.append(NSAttributedString(string: row.marker, attributes: marked))
        result.append(NSAttributedString(string: "\t", attributes: plain))
      }
      let from = result.length
      // The newline belongs to its line: an empty item has nothing else that could carry the indent.
      let whole = NSRange(location: row.range.lowerBound, length: min(ns.length, row.range.upperBound + 1) - row.range.lowerBound)
      result.append(NSAttributedString(string: ns.substring(with: whole), attributes: plain))
      for run in runs {
        let lower = max(run.start, whole.location)
        let upper = min(run.start + run.length, whole.location + whole.length)
        guard lower < upper else { continue }
        result.addAttributes(
          attributes(box, style: run.style, paragraph: style),
          range: NSRange(location: from + lower - whole.location, length: upper - lower))
      }
    }
    return result
  }

  // What a character typed at `offset` looks like.
  static func typingAttributes(_ box: TextBox, at offset: Int, style: TextStyle) -> [NSAttributedString.Key: Any] {
    let row = rows(box).last { $0.range.lowerBound <= offset } ?? Row(range: 0..<0)
    return attributes(box, style: style, paragraph: paragraphStyle(box, row: row, markers: false))
  }

  // The system font only has the ticked box, so the empty one would come from another font, in another size. This
  // one has both.
  static func markerFont(_ box: TextBox, _ row: Row) -> BoxFont {
    guard row.kind == .checkOpen || row.kind == .checkDone else { return baseFont(box) }
    return BoxFont(name: "AppleSymbols", size: box.size * 1.2) ?? baseFont(box)
  }

  private static func paragraphStyle(_ box: TextBox, row: Row, markers: Bool) -> NSParagraphStyle {
    let style = NSMutableParagraphStyle()
    style.alignment = box.alignment == "center" ? .center : box.alignment == "right" ? .right : .left
    guard row.kind != nil else { return style }
    // Wrapped lines line up with the first one, behind the marker.
    style.firstLineHeadIndent = markers ? 0 : row.indent
    style.headIndent = row.indent
    style.tabStops = [NSTextTab(textAlignment: .left, location: row.indent)]
    // The check boxes come from another font; the line stays as high as the others.
    let font = baseFont(box)
    let height = font.ascender - font.descender + font.leading
    style.minimumLineHeight = height
    style.maximumLineHeight = height
    return style
  }

  // Offset of the end of the paragraph that starts at `from` (its newline or the end of the text).
  private static func lineEnd(_ ns: NSString, from: Int) -> Int {
    var i = from
    while i < ns.length && ns.character(at: i) != 10 { i += 1 }
    return i
  }

  static func baseFont(_ box: TextBox) -> BoxFont {
    #if os(macOS)
      return box.fontName.flatMap { NSFont(name: $0, size: box.size) } ?? NSFont.systemFont(ofSize: box.size)
    #else
      return box.fontName.flatMap { UIFont(name: $0, size: box.size) } ?? UIFont.systemFont(ofSize: box.size)
    #endif
  }

  private static func attributes(
    _ box: TextBox, style: TextStyle, paragraph: NSParagraphStyle
  ) -> [NSAttributedString.Key: Any] {
    let font = baseFont(box)
    var result: [NSAttributedString.Key: Any] = [
      .font: font, .foregroundColor: BoxColor(cgColor: PageRenderer.color(box.color)) ?? .black,
      .paragraphStyle: paragraph,
    ]
    if !style.isDisjoint(with: [.bold, .italic]) {
      result[.font] = variant(of: font, bold: style.contains(.bold), italic: style.contains(.italic))
    }
    if style.contains(.underline) { result[.underlineStyle] = NSUnderlineStyle.single.rawValue }
    if style.contains(.strikethrough) { result[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
    return result
  }

  // The font with bold and italic added to its own traits (a font without them keeps what it has).
  private static func variant(of font: BoxFont, bold: Bool, italic: Bool) -> BoxFont {
    #if os(macOS)
      var traits = font.fontDescriptor.symbolicTraits
      if bold { traits.insert(.bold) }
      if italic { traits.insert(.italic) }
      let descriptor = font.fontDescriptor.withSymbolicTraits(traits)
      return NSFont(descriptor: descriptor, size: font.pointSize) ?? font
    #else
      var traits = font.fontDescriptor.symbolicTraits
      if bold { traits.insert(.traitBold) }
      if italic { traits.insert(.traitItalic) }
      guard let descriptor = font.fontDescriptor.withSymbolicTraits(traits) else { return font }
      return UIFont(descriptor: descriptor, size: font.pointSize)
    #endif
  }
}
