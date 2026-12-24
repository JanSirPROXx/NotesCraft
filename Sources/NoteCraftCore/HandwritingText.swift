import CryptoKit
import Foundation

// Turning what was read into text: the reading order of words, the text of a page with its typed text,
// the size and width a text box needs to sit where the writing was, and the Markdown of a notebook.
// The rule of `Handwriting` holds here too: a word that was not read with certainty is never shown as if
// it was. Plain text marks it as "[word?]", Markdown puts it in italics.

// The words of a selection or a page in reading order.
public enum ReadingOrder {
  // Lines from the top, words from the left. Two words are on one line when their middles are less than
  // half a height apart, so a line the reader cut in two is joined again and two lines it ran together
  // are told apart by their height.
  public static func lines(_ words: [HandwrittenWord]) -> [[HandwrittenWord]] {
    struct Group {
      var words: [HandwrittenWord]
      var middle: Double
      var height: Double
    }
    var groups: [Group] = []
    let ordered = words.filter { !$0.text.isEmpty }.sorted { $0.bounds.y + $0.bounds.height / 2 < $1.bounds.y + $1.bounds.height / 2 }
    for word in ordered {
      let middle = word.bounds.y + word.bounds.height / 2
      let height = max(1, word.bounds.height)
      if let last = groups.indices.last,
        abs(middle - groups[last].middle) < 0.5 * min(height, groups[last].height)
      {
        let count = Double(groups[last].words.count)
        groups[last].middle = (groups[last].middle * count + middle) / (count + 1)
        groups[last].height = (groups[last].height * count + height) / (count + 1)
        groups[last].words.append(word)
      } else {
        groups.append(Group(words: [word], middle: middle, height: height))
      }
    }
    return groups.map { group in
      group.words.sorted { $0.bounds.x < $1.bounds.x }
    }
  }
  // Lines of the reader in order: its own lines are kept where they are, each cut into lines again.
  public static func lines(of reading: [[HandwrittenWord]]) -> [[HandwrittenWord]] {
    lines(reading.flatMap { $0 })
  }
}

public enum HandwritingText {
  // The text of the lines, one line per line. Unsure words are marked when `marked` is on.
  public static func plain(_ lines: [[HandwrittenWord]], marked: Bool = false) -> String {
    lines.map { line in
      line.map { word in
        marked && !word.sure ? "[\(word.text)?]" : word.text
      }.joined(separator: " ")
    }.joined(separator: "\n")
  }

  // Markdown of one line: characters that Markdown would read as markup are escaped, and an unsure word
  // is in italics. The markers of typed lists become those of Markdown.
  public static func markdown(_ line: [HandwrittenWord]) -> String {
    let markers = ["•": "-", "☐": "- [ ]", "☑": "- [x]"]
    return line.enumerated().map { index, word in
      if index == 0, line.count > 1, let marker = markers[word.text] { return marker }
      return word.sure ? escape(word.text) : "*" + escape(word.text) + "*"
    }.joined(separator: " ")
  }
  static func escape(_ text: String) -> String {
    var out = ""
    for character in text {
      if "\\*_`[]<>#".contains(character) { out.append("\\") }
      out.append(character)
    }
    return out
  }

  // The words that are not under a strip of tape: what tape hides is not shown, found or converted. Judged
  // by the middle of each word.
  public static func uncovered(_ lines: [[HandwrittenWord]], under strokes: [Stroke]) -> [[HandwrittenWord]] {
    let covers = strokes.filter(\.isCover)
    guard !covers.isEmpty else { return lines }
    return lines.map { line in
      line.filter { word in
        let middle = Point(word.bounds.x + word.bounds.width / 2, word.bounds.y + word.bounds.height / 2)
        return !covers.contains { $0.tapeCovers(middle) }
      }
    }.filter { !$0.isEmpty }
  }

  // The lines of a page: the writing and the print that can be read (`reading`) and the typed text boxes,
  // without what a strip of tape hides, in order from the top.
  public static func pageLines(_ page: Page, reading: [[HandwrittenWord]]) -> [[HandwrittenWord]] {
    let covers = page.strokes.filter(\.isCover)
    let reading = uncovered(reading, under: page.strokes)
    var typed: [(top: Double, line: [HandwrittenWord])] = []
    for box in page.texts where !box.text.isEmpty {
      let size = box.size
      let center = Point(box.layoutBounds.x + box.layoutBounds.width / 2, box.layoutBounds.y + box.layoutBounds.height / 2)
      guard !covers.contains(where: { $0.tapeCovers(center) }) else { continue }
      let markers = box.lineMarkers()
      for (index, text) in box.text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { continue }
        if index < markers.count, let marker = markers[index] { words.insert(marker, at: 0) }
        let top = box.origin.y + Double(index) * size * 1.5
        let line = words.enumerated().map { offset, word in
          HandwrittenWord(
            text: word,
            bounds: Rect(x: box.origin.x + Double(offset) * size * 0.3, y: top, width: size * 0.3, height: size),
            sure: true)
        }
        typed.append((top, line))
      }
    }
    let written = reading.map { line -> (top: Double, line: [HandwrittenWord]) in
      (line.map(\.bounds.y).min() ?? 0, line)
    }
    return (written + typed).sorted { $0.top < $1.top }.map(\.line)
  }

  // How big and how wide a text box has to be to sit where the writing was. The text is the lines the
  // person kept (`text`, one string per line), the writing is what the reader read (`reading`) and gives
  // the size of the letters and the distance between lines.
  public struct Fit: Equatable, Sendable {
    public var size: Double
    public var width: Double
  }
  public static func fit(_ text: [String], reading: [[HandwrittenWord]], in box: Rect) -> Fit {
    let heights = reading.compactMap { line in line.map(\.bounds.height).max() }.sorted()
    let height = heights.isEmpty ? 20 : heights[heights.count / 2]
    let tops = reading.compactMap { line in line.map(\.bounds.y).min() }.sorted()
    var gaps: [Double] = []
    for (a, b) in zip(tops, tops.dropFirst()) where b - a > 0 { gaps.append(b - a) }
    gaps.sort()
    // The box of a word, from its tallest letter to its lowest, is about 0.85 of the font size.
    var size = height / 0.85
    if text.count > 1, !gaps.isEmpty {
      // Lines keep their distance, so that they do not run into each other (a text line is 1.2 sizes).
      size = min(size, gaps[gaps.count / 2] / 1.2)
    }
    size = min(max(size, 9), 96)
    let longest = Double(text.map(\.count).max() ?? 0)
    let needed = longest * size * 0.55
    if needed > box.width, needed > 0 {
      size = max(9, size * box.width / needed)
    }
    let width = max(box.width, longest * size * 0.55)
    return Fit(size: size, width: width)
  }

  // The colour of the writing: the first writing stroke's, else the default ink.
  public static func box(
    text: String, reading: [[HandwrittenWord]], in bounds: Rect, color: InkColor = .ink
  ) -> TextBox {
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    let fit = fit(lines, reading: reading, in: bounds)
    var box = TextBox(origin: Point(bounds.x, bounds.y), text: text)
    box.size = fit.size
    box.boxWidth = fit.width
    box.color = color
    return box
  }

  // Markdown of a whole notebook: a heading per page. Pages without anything written get only their heading.
  public static func markdownDocument(title: String, pages: [(number: Int, lines: [[HandwrittenWord]])]) -> String {
    var out = "# " + escape(title) + "\n\n"
    out += "> Read from the handwriting and typed text on this device. *Italic words* were read unsure: check them.\n"
    for page in pages {
      out += "\n## Page \(page.number)\n"
      let body = page.lines.map(markdown).filter { !$0.isEmpty }
      if !body.isEmpty { out += "\n" + body.joined(separator: "\n") + "\n" }
    }
    return out
  }
}

// Digests of stored files (pictures, PDFs): what a reading is keyed by, so that the same picture is read
// once, on whatever page it lies and whichever document it is in.
public enum ContentDigest {
  public static func of(_ data: Data) -> String {
    SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined()
  }
}
