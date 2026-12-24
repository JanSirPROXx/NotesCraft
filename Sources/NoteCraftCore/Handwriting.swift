import CryptoKit
import Foundation

// What was read from the ink of a page, and how a search looks through it. Reading itself is the app's
// (`HandwritingRecognizing`); this part knows words, places and how sure a word is.
//
// The rule everything here follows: a word that was not read with certainty is never shown as if it
// was. It can still lead to a page, but only as a possible match.

public struct HandwrittenWord: Equatable, Sendable {
  public var text: String
  // On the page, in whole points.
  public var bounds: Rect
  public var sure: Bool
  public init(text: String, bounds: Rect, sure: Bool) {
    self.text = text
    let x = bounds.x.rounded(.down), y = bounds.y.rounded(.down)
    self.bounds = Rect(
      x: x, y: y, width: (bounds.x + bounds.width).rounded(.up) - x,
      height: (bounds.y + bounds.height).rounded(.up) - y)
    self.sure = sure
  }
}

// A page holds some hundred words, so a word is stored as the flat array `[text, x, y, width, height,
// sure]`, like the samples of a stroke.
extension HandwrittenWord: Codable {
  public init(from decoder: Decoder) throws {
    var list = try decoder.unkeyedContainer()
    text = try list.decode(String.self)
    bounds = Rect(
      x: try list.decode(Double.self), y: try list.decode(Double.self),
      width: try list.decode(Double.self), height: try list.decode(Double.self))
    sure = try list.decode(Int.self) == 1
  }
  public func encode(to encoder: Encoder) throws {
    var list = encoder.unkeyedContainer()
    try list.encode(text)
    for value in [bounds.x, bounds.y, bounds.width, bounds.height] { try list.encode(value) }
    try list.encode(sure ? 1 : 0)
  }
}

public struct PageReading: Codable, Equatable, Sendable {
  // The ink that was read (`Handwriting.fingerprint`) and what read it: a reading holds only as long as
  // both are the same.
  public var ink: String
  public var reader: String
  // The words of each line, from left to right.
  public var lines: [[HandwrittenWord]]
  public init(ink: String, reader: String, lines: [[HandwrittenWord]]) {
    self.ink = ink
    self.reader = reader
    self.lines = lines
  }
}

public enum Handwriting {
  // Ink that can be writing: not the highlighter, tape, or shapes and stickers.
  public static func isWriting(_ stroke: Stroke) -> Bool {
    stroke.tool == .pen && !stroke.isTape && stroke.shape == nil && stroke.fillColor == nil
      && !stroke.samples.isEmpty
  }

  // The writing that can be seen: ink that a strip of tape hides is left out, so a conversion does not
  // reveal it. `strokes` is the whole page. Reading for the search takes all of it and leaves the covered
  // words out of what is found (`HandwritingText.uncovered`), so that peeling a strip needs no new reading.
  public static func visibleWriting(_ strokes: [Stroke]) -> [Stroke] {
    let covers = strokes.filter(\.isCover)
    return strokes.filter { stroke in
      isWriting(stroke) && (covers.isEmpty || !stroke.isHidden(under: covers))
    }
  }

  // Changes when a stroke is added, erased, moved or reshaped, and not when only its color or width
  // does: those do not change what it says. Empty for a page without writing.
  public static func fingerprint(_ strokes: [Stroke]) -> String {
    var hash = SHA256()
    var any = false
    var values: [Int32] = []
    for stroke in strokes where isWriting(stroke) {
      any = true
      values.removeAll(keepingCapacity: true)
      for sample in stroke.samples {
        values.append(Int32(clamping: Int((sample.point.x * 100).rounded())))
        values.append(Int32(clamping: Int((sample.point.y * 100).rounded())))
      }
      values.append(.min)
      values.withUnsafeBytes { hash.update(bufferPointer: $0) }
    }
    guard any else { return "" }
    return hash.finalize().prefix(12).map { String(format: "%02x", $0) }.joined()
  }

  // How words are compared: without case, accents and the punctuation around them, and with "ß" as
  // "ss", which is how it is written in Switzerland.
  public static func plain(_ word: String) -> String {
    word.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
      .replacingOccurrences(of: "ß", with: "ss")
      .trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.symbols).union(.whitespaces))
  }
}

public struct HandwritingQuery: Sendable {
  // The words with one space between them, and without any.
  let text: String
  let joined: [UInt8]
  // Nothing to look for in handwriting: a single letter is on every page.
  public init?(_ query: String) {
    let words = query.split(whereSeparator: \.isWhitespace).map { Handwriting.plain(String($0)) }
      .filter { !$0.isEmpty }
    text = words.joined(separator: " ")
    joined = Array(words.joined().utf8)
    guard words.joined().count >= 2 else { return nil }
  }
}

public struct HandwritingMatch: Equatable, Sendable {
  // Every word that belongs to the match.
  public var words: [Rect]
  // The line it is in. Words of the line that were not read with certainty are left out ("…").
  public var snippet: String
  public var sure: Bool
}

// A reading made ready for searching: folding the words of a page costs more than looking through them,
// so it is done once, away from the main thread, and not for every letter that is typed.
public struct SearchablePage: Sendable {
  public let reading: PageReading
  private struct Line: Sendable {
    var text: String
    // Where each word starts in `text` and which word of the reading it is.
    var starts: [Int]
    var words: [Int]
    var plain: [[UInt8]]
  }
  private let lines: [Line]

  public init(_ reading: PageReading) {
    self.reading = reading
    lines = reading.lines.map { words in
      var line = Line(text: "", starts: [], words: [], plain: [])
      for (index, word) in words.enumerated() {
        let plain = Handwriting.plain(word.text)
        guard !plain.isEmpty else { continue }
        if !line.text.isEmpty { line.text += " " }
        line.starts.append(line.text.utf8.count)
        line.words.append(index)
        line.plain.append(Array(plain.utf8))
        line.text += plain
      }
      return line
    }
  }

  // What the page says about the query. A word is found by any part of it, as typed text is.
  public func matches(_ query: HandwritingQuery) -> [HandwritingMatch] {
    var found: [HandwritingMatch] = []
    for (number, line) in lines.enumerated() {
      var taken = Set<Int>()
      var from = line.text.startIndex
      while let range = line.text.range(of: query.text, options: .literal, range: from..<line.text.endIndex) {
        let start = line.text.utf8.distance(from: line.text.startIndex, to: range.lowerBound)
        let end = line.text.utf8.distance(from: line.text.startIndex, to: range.upperBound)
        let hit = line.starts.indices.filter {
          line.starts[$0] < end && line.starts[$0] + line.plain[$0].count > start
        }
        found.append(match(number, hit.map { line.words[$0] }, possible: false))
        taken.formUnion(hit)
        from = range.upperBound
      }
      for hit in Self.nearly(query.joined, in: line.plain) where taken.isDisjoint(with: hit) {
        found.append(match(number, hit.map { line.words[$0] }, possible: true))
      }
    }
    return found
  }

  private func match(_ line: Int, _ words: [Int], possible: Bool) -> HandwritingMatch {
    let all = reading.lines[line]
    var snippet: [String] = []
    for (index, word) in all.enumerated() {
      if word.sure || words.contains(index) {
        snippet.append(word.text)
      } else if snippet.last != "…" {
        snippet.append("…")
      }
    }
    return HandwritingMatch(
      words: words.map { all[$0].bounds }, snippet: snippet.joined(separator: " "),
      sure: !possible && words.allSatisfy { all[$0].sure })
  }

  // Words that are the query but for one letter, and a query that was read as two or three words because
  // of a gap in the writing. Good enough to look at, never good enough to be called a match. Short words
  // are left out: one letter apart, they are simply other words.
  static let shortestNearly = 5
  private static func nearly(_ query: [UInt8], in words: [[UInt8]]) -> [Set<Int>] {
    guard query.count >= shortestNearly else { return [] }
    var found: [Set<Int>] = []
    for start in words.indices {
      if oneLetterApart(words[start], query) {
        found.append([start])
        continue
      }
      var joined = words[start]
      for end in (start + 1)..<(start + 3) where end < words.count && joined.count < query.count {
        joined += words[end]
        if joined == query { found.append(Set(start...end)) }
      }
    }
    return found
  }
  // One letter changed, missing or too many.
  static func oneLetterApart(_ a: [UInt8], _ b: [UInt8]) -> Bool {
    guard abs(a.count - b.count) <= 1, a != b else { return false }
    let (short, long) = a.count <= b.count ? (a, b) : (b, a)
    var head = 0
    while head < short.count, short[head] == long[head] { head += 1 }
    var tail = 0
    while tail < short.count - head, short[short.count - 1 - tail] == long[long.count - 1 - tail] { tail += 1 }
    return long.count - head - tail <= 1
  }
}
