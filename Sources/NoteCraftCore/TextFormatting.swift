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
  // Positions from a damaged file must not lead to arithmetic that ends the app.
  static let positions = 0...100_000_000
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    start = min(max(try c.decode(Int.self, forKey: .start), Self.positions.lowerBound), Self.positions.upperBound)
    length = min(max(try c.decode(Int.self, forKey: .length), Self.positions.lowerBound), Self.positions.upperBound)
    style = try c.decode(TextStyle.self, forKey: .style)
  }
}

// What a paragraph is. A plain paragraph has no entry.
public enum ParagraphKind: String, Codable, Sendable, CaseIterable {
  case bullet, number, checkOpen, checkDone

  public func marker(number: Int) -> String {
    switch self {
    case .bullet: "•"
    case .number: "\(number)."
    case .checkOpen: "☐"
    case .checkDone: "☑"
    }
  }
}

// The kind of the paragraph (line) that starts at `start`.
public struct TextParagraph: Codable, Equatable, Sendable {
  public var start: Int
  public var kind: ParagraphKind
  public init(start: Int, kind: ParagraphKind) {
    self.start = start
    self.kind = kind
  }
  // A kind that a later version added shows as a plain bullet here; the notebook still opens.
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    start = min(max(try c.decode(Int.self, forKey: .start), 0), TextRun.positions.upperBound)
    kind = ParagraphKind(rawValue: try c.decode(String.self, forKey: .kind)) ?? .bullet
  }
}

extension TextBox {
  public var isFormatted: Bool { runs?.isEmpty == false || paragraphs?.isEmpty == false }

  // The marker in front of each line of `text`, nil for a plain line. Not part of the text.
  public func lineMarkers() -> [String?] {
    guard let paragraphs else { return text.split(separator: "\n", omittingEmptySubsequences: false).map { _ in nil } }
    let kinds = Dictionary(paragraphs.map { ($0.start, $0.kind) }, uniquingKeysWith: { a, _ in a })
    var start = 0
    var number = 0
    return text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
      let kind = kinds[start]
      start += line.utf16.count + 1
      number = kind == .number ? number + 1 : 0
      return kind.map { $0.marker(number: number) }
    }
  }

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
    // Typed over a selection, text looks like what it replaces; otherwise like the character before it.
    let inherit: TextStyle = a < b ? units[a] : a > 0 ? units[a - 1] : []
    units.replaceSubrange(a..<b, with: repeatElement(inherit, count: inserted.count))
    let newUnits = Array(old[0..<a]) + inserted + Array(old[b...])
    let delta = inserted.count - (b - a)
    // Whole lines are taken out: the line that moves up keeps its own kind, not that of the first one removed.
    let wholeLines = inserted.isEmpty && b > a && old[b - 1] == 10 && (a == 0 || old[a - 1] == 10)
    var moved: [TextParagraph] = []
    for paragraph in paragraphs ?? [] {
      var start = paragraph.start
      if start < a || (start == a && !wholeLines) {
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

  // What typing and pasting do: `string` replaces the range, and lines that begin inside a list continue it.
  // Returns where the new text is.
  @discardableResult
  public mutating func type(_ string: String, over range: Range<Int>) -> Range<Int> {
    let r = TextBox.characterRange(in: text, range)
    let kind = paragraphKind(containing: r.lowerBound)
    let first = paragraphStart(containing: r.lowerBound)
    replaceText(in: r, with: string)
    let units = Array(string.utf16)
    let inserted = r.lowerBound..<(r.lowerBound + units.count)
    guard let kind else { return inserted }
    let starts = units.indices.filter { units[$0] == 10 }.map { r.lowerBound + $0 + 1 }
    for start in starts { setParagraphKind(kind == .checkDone ? .checkOpen : kind, containing: start) }
    // Return in front of a ticked line makes room above it: the tick stays with its text.
    if kind == .checkDone, r.lowerBound == first, let last = starts.last {
      setParagraphKind(.checkOpen, containing: first)
      setParagraphKind(.checkDone, containing: last)
    }
    return inserted
  }

  // The text was changed somewhere that knows nothing of formatting (a plain text field, dictation, undo): the
  // stretch that differs is replaced, everything around it keeps its styles and lists.
  @discardableResult
  public mutating func changeText(to string: String) -> Range<Int> {
    let old = Array(text.utf16)
    let new = Array(string.utf16)
    var prefix = 0
    let shorter = min(old.count, new.count)
    while prefix < shorter && old[prefix] == new[prefix] { prefix += 1 }
    var suffix = 0
    while suffix < shorter - prefix && old[old.count - 1 - suffix] == new[new.count - 1 - suffix] { suffix += 1 }
    // Two emoji can share half of their units: the stretch ends between whole characters in both texts.
    let a = text as NSString
    let b = string as NSString
    while prefix > 0, !TextBox.isBoundary(prefix, in: a) || !TextBox.isBoundary(prefix, in: b) { prefix -= 1 }
    while suffix > 0,
      !TextBox.isBoundary(old.count - suffix, in: a) || !TextBox.isBoundary(new.count - suffix, in: b)
    { suffix -= 1 }
    return type(
      String(decoding: new[prefix..<(new.count - suffix)], as: UTF16.self), over: prefix..<(old.count - suffix))
  }

  private static func isBoundary(_ offset: Int, in text: NSString) -> Bool {
    offset <= 0 || offset >= text.length || text.rangeOfComposedCharacterSequence(at: offset).location == offset
  }

  // Return at `offset`: the next line, in a list the next item. Return on an empty item ends the list: the marker
  // goes and no line is added. Returns the offset where the caret goes.
  @discardableResult
  public mutating func pressReturn(at offset: Int) -> Int {
    if isEmptyListItem(at: offset) {
      setParagraphKind(nil, containing: offset)
      return offset
    }
    return type("\n", over: offset..<offset).upperBound
  }

  // Whether the line at `offset` is a list item without text.
  public func isEmptyListItem(at offset: Int) -> Bool {
    let units = Array(text.utf16)
    let start = paragraphStart(containing: offset)
    return paragraphKind(containing: offset) != nil && (start == units.count || units[start] == 10)
  }

  // Starts of the paragraphs that a selection touches.
  public func paragraphStarts(in range: Range<Int>) -> [Int] {
    let units = Array(text.utf16)
    let first = paragraphStart(containing: range.lowerBound)
    let upper = min(range.upperBound, units.count)
    guard first < upper else { return [first] }
    return [first] + (first..<upper).filter { units[$0] == 10 && $0 + 1 < upper }.map { $0 + 1 }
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

extension TextBox {
  // A check box ticks and unticks with a tap; any other paragraph is left alone.
  public mutating func toggleCheckBox(atParagraph start: Int) {
    switch paragraphKind(containing: start) {
    case .checkOpen: setParagraphKind(.checkDone, containing: start)
    case .checkDone: setParagraphKind(.checkOpen, containing: start)
    default: break
    }
  }
}
