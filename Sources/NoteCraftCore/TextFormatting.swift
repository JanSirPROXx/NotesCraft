import Foundation

// Formatting of a text box. `TextBox.text` stays the plain text (search, older builds and
// conversion read it); `runs` and `paragraphs` are optional and only written when something is
// formatted, so a plain box encodes exactly as before. Positions are UTF-16 offsets into `text`,
// the units NSString and UITextView use. See docs/FORMAT.md.

public struct TextStyle: OptionSet, Codable, Sendable, Hashable {
  public let rawValue: UInt8
  public init(rawValue: UInt8) { self.rawValue = rawValue }
  public static let bold = TextStyle(rawValue: 1)
  public static let italic = TextStyle(rawValue: 2)
  public static let underline = TextStyle(rawValue: 4)
  public static let strikethrough = TextStyle(rawValue: 8)
}

// A stretch of text in one style. Runs never overlap, are never empty and never touch with the same style.
public struct TextRun: Codable, Equatable, Sendable {
  public var start: Int
  public var length: Int
  public var style: TextStyle
  public init(start: Int, length: Int, style: TextStyle) {
    self.start = start
    self.length = length
    self.style = style
  }
}

// What a paragraph is. A plain paragraph has no entry.
public enum ParagraphKind: String, Codable, Sendable, CaseIterable {
  case bullet, number, checkOpen, checkDone
}

// The kind of the paragraph (line) that starts at `start`.
public struct TextParagraph: Codable, Equatable, Sendable {
  public var start: Int
  public var kind: ParagraphKind
  public init(start: Int, kind: ParagraphKind) {
    self.start = start
    self.kind = kind
  }
}

extension TextBox {
  // The style of every UTF-16 unit of `text`.
  public func styleUnits() -> [TextStyle] {
    let count = text.utf16.count
    var units = [TextStyle](repeating: [], count: count)
    for run in runs ?? [] {
      let lower = max(0, run.start)
      let upper = min(count, run.start + run.length)
      if lower < upper {
        for i in lower..<upper { units[i].formUnion(run.style) }
      }
    }
    return units
  }

  // Style at a UTF-16 offset (the style of the unit before it, at the very start the unit after).
  public func style(at offset: Int) -> TextStyle {
    let units = styleUnits()
    if offset > 0, offset <= units.count { return units[offset - 1] }
    return units.first ?? []
  }

  // Start of the paragraph that contains `offset`.
  public func paragraphStart(containing offset: Int) -> Int {
    let units = Array(text.utf16)
    var i = min(max(0, offset), units.count)
    while i > 0 && units[i - 1] != 10 { i -= 1 }
    return i
  }

  // Kind of the paragraph that contains `offset`; nil for a plain paragraph.
  public func paragraphKind(containing offset: Int) -> ParagraphKind? {
    let start = paragraphStart(containing: offset)
    return paragraphs?.first { $0.start == start }?.kind
  }

  // Sets or clears (`nil`) the kind of the paragraph that contains `offset`.
  public mutating func setParagraphKind(_ kind: ParagraphKind?, containing offset: Int) {
    let start = paragraphStart(containing: offset)
    var list = (paragraphs ?? []).filter { $0.start != start }
    if let kind { list.append(TextParagraph(start: start, kind: kind)) }
    list.sort { $0.start < $1.start }
    paragraphs = list.isEmpty ? nil : list
  }

  // Adds or removes `style` on a range. The range grows to whole characters (emoji, combined marks).
  public mutating func setStyle(_ style: TextStyle, on enabled: Bool, in range: Range<Int>) {
    let r = TextBox.characterRange(in: text, range)
    guard !r.isEmpty else { return }
    var units = styleUnits()
    for i in r {
      if enabled { units[i].insert(style) } else { units[i].remove(style) }
    }
    runs = TextBox.runs(from: units)
  }

  // Replaces a range of the plain text and keeps the formatting right: inserted text takes the style of
  // the character before it, a removed paragraph start loses its kind, and kinds after the change move with
  // their paragraph. The range grows to whole characters first.
  public mutating func replaceText(in range: Range<Int>, with string: String) {
    let old = Array(text.utf16)
    let r = TextBox.characterRange(in: text, range)
    let a = r.lowerBound
    let b = r.upperBound
    let inserted = Array(string.utf16)
    var units = styleUnits()
    let inherit: TextStyle = a > 0 ? units[a - 1] : []
    units.replaceSubrange(a..<b, with: repeatElement(inherit, count: inserted.count))
    let newUnits = Array(old[0..<a]) + inserted + Array(old[b...])
    let delta = inserted.count - (b - a)
    var moved: [TextParagraph] = []
    for paragraph in paragraphs ?? [] {
      var start = paragraph.start
      if start <= a {
        // stays
      } else if start >= b {
        start += delta
      } else {
        continue
      }
      // A paragraph only exists where a line begins.
      guard start == 0 || (start <= newUnits.count && newUnits[start - 1] == 10) else { continue }
      moved.append(TextParagraph(start: start, kind: paragraph.kind))
    }
    text = String(decoding: newUnits, as: UTF16.self)
    runs = TextBox.runs(from: units)
    moved.sort { $0.start < $1.start }
    paragraphs = moved.isEmpty ? nil : moved
  }

  // Return at `offset`. In a list paragraph with text the next item starts (same kind; numbers count on by
  // themselves). Return on an empty list item ends the list: the marker goes and no line is added.
  // Returns the offset where the caret goes.
  @discardableResult
  public mutating func pressReturn(at offset: Int) -> Int {
    let start = paragraphStart(containing: offset)
    guard let kind = paragraphKind(containing: offset) else {
      replaceText(in: offset..<offset, with: "\n")
      return offset + 1
    }
    let end = (text as NSString).range(of: "\n", options: [], range: NSRange(location: start, length: text.utf16.count - start)).location
    let lineEnd = end == NSNotFound ? text.utf16.count : end
    if lineEnd == start {
      setParagraphKind(nil, containing: start)
      return offset
    }
    replaceText(in: offset..<offset, with: "\n")
    setParagraphKind(kind, containing: offset + 1)
    return offset + 1
  }

  // Compresses one style per unit into runs (nil when nothing is styled).
  static func runs(from units: [TextStyle]) -> [TextRun]? {
    var result: [TextRun] = []
    var index = 0
    while index < units.count {
      let style = units[index]
      var end = index + 1
      while end < units.count && units[end] == style { end += 1 }
      if !style.isEmpty {
        result.append(TextRun(start: index, length: end - index, style: style))
      }
      index = end
    }
    return result.isEmpty ? nil : result
  }

  // The UTF-16 range clamped to the text and widened to whole characters.
  static func characterRange(in text: String, _ range: Range<Int>) -> Range<Int> {
    let count = text.utf16.count
    let lower = min(max(0, range.lowerBound), count)
    let upper = min(max(lower, range.upperBound), count)
    let ns = text as NSString
    if lower == upper {
      let position = lower < count ? ns.rangeOfComposedCharacterSequence(at: lower).location : lower
      return position..<position
    }
    let start = ns.rangeOfComposedCharacterSequence(at: lower).location
    let last = ns.rangeOfComposedCharacterSequence(at: upper - 1)
    return start..<max(start, last.location + last.length)
  }
}
