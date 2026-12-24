import Foundation
import NoteCraftCore

#if os(macOS)
  import AppKit
  private typealias BoxFont = NSFont
  private typealias BoxColor = NSColor
#else
  import UIKit
  private typealias BoxFont = UIFont
  private typealias BoxColor = UIColor
#endif

// The one place that turns a text box into styled text. The page renderer, tiles, thumbnails and the PDF
// use it, so they agree. Paragraph markers (bullet, number, check box) are drawn here; they are not part of
// `TextBox.text`.
nonisolated enum TextBoxText {
  static func attributed(_ box: TextBox) -> NSAttributedString {
    let ns = box.text as NSString
    let base = baseFont(box)
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment =
      box.alignment == "center" ? .center : box.alignment == "right" ? .right : .left
    let color = BoxColor(cgColor: PageRenderer.color(box.color)) ?? .black
    let kinds = Dictionary(uniqueKeysWithValues: (box.paragraphs ?? []).map { ($0.start, $0.kind) })
    let runs = box.runs ?? []
    let result = NSMutableAttributedString()
    var number = 0
    var start = 0
    let units = ns.length
    while true {
      let end = lineEnd(ns, from: start)
      let kind = kinds[start]
      number = kind == .number ? number + 1 : 0
      let line = NSMutableAttributedString(
        string: ns.substring(with: NSRange(location: start, length: end - start)),
        attributes: [.font: base, .foregroundColor: color, .paragraphStyle: paragraph])
      for run in runs {
        let lower = max(run.start, start)
        let upper = min(run.start + run.length, end)
        guard lower < upper else { continue }
        line.addAttributes(
          attributes(for: run.style, font: base, color: color),
          range: NSRange(location: lower - start, length: upper - lower))
      }
      let style = paragraph.mutableCopy() as! NSMutableParagraphStyle
      let row = NSMutableAttributedString()
      if let kind {
        // A list paragraph hangs its text after the marker, so wrapped lines line up with the first.
        let indent = box.size * 1.3
        style.firstLineHeadIndent = 0
        style.headIndent = indent
        style.tabStops = [NSTextTab(textAlignment: .left, location: indent)]
        row.append(
          NSAttributedString(
            string: marker(for: kind, number: number) + "\t",
            attributes: [.font: base, .foregroundColor: color]))
      }
      row.append(line)
      row.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: row.length))
      result.append(row)
      if end >= units { break }
      result.append(NSAttributedString(string: "\n", attributes: [.font: base, .paragraphStyle: paragraph]))
      start = end + 1
    }
    return result
  }

  // The marker of a list paragraph.
  static func marker(for kind: ParagraphKind, number: Int) -> String {
    switch kind {
    case .bullet: return "•"
    case .number: return "\(number)."
    case .checkOpen: return "☐"
    case .checkDone: return "☑"
    }
  }

  // Offset of the end of the paragraph that starts at `from` (its newline or the end of the text).
  private static func lineEnd(_ ns: NSString, from: Int) -> Int {
    var i = from
    while i < ns.length && ns.character(at: i) != 10 { i += 1 }
    return i
  }

  private static func baseFont(_ box: TextBox) -> BoxFont {
    #if os(macOS)
      return box.fontName.flatMap { NSFont(name: $0, size: box.size) } ?? NSFont.systemFont(ofSize: box.size)
    #else
      return box.fontName.flatMap { UIFont(name: $0, size: box.size) } ?? UIFont.systemFont(ofSize: box.size)
    #endif
  }

  private static func attributes(for style: TextStyle, font: BoxFont, color: BoxColor) -> [NSAttributedString.Key: Any] {
    var result: [NSAttributedString.Key: Any] = [.foregroundColor: color]
    if !style.isDisjoint(with: [.bold, .italic]) {
      result[.font] = variant(of: font, bold: style.contains(.bold), italic: style.contains(.italic))
    }
    if style.contains(.underline) {
      result[.underlineStyle] = NSUnderlineStyle.single.rawValue
    }
    if style.contains(.strikethrough) {
      result[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
    }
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
