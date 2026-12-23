import CoreGraphics
import CoreText
import Foundation
import NoteCraftCore

// Writes text on a page the way a pen would: every letter is the centre line of a handwriting-like font's
// letter, bent, slanted, moved and scaled at random each time it is written, so no two are alike. It is
// drawn handwriting, not a person's, and good only for telling whether a change makes reading better or
// worse. What it says about somebody's own handwriting is for them to judge.
struct HandwritingWriter {
  struct Word {
    var text: String
    var bounds: Rect
  }
  // The generator of the calculator's tests, repeated because the test targets share no code.
  struct Generator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
      state &+= 0x9E37_79B9_7F4A_7C15
      var z = state
      z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
      z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
      return z ^ (z >> 31)
    }
  }

  var rng: Generator
  let font: CTFont
  // The size of the letters in points and how far they are bent (0 is the font's own letter).
  let size: Double
  let strength: Double
  var width = 1.4
  private(set) var strokes: [Stroke] = []
  private(set) var words: [Word] = []
  private var letters: [Character: Letter] = [:]

  struct Letter {
    // In units of the font size, y down from the baseline.
    var lines: [[Point]]
    var advance: Double
  }

  init(font name: String, size: Double, strength: Double = 1, seed: UInt64 = 1) {
    rng = Generator(state: seed)
    font = CTFontCreateWithName(name as CFString, Self.em, nil)
    self.size = size
    self.strength = strength
  }

  // Writes the words from `left` on, breaking lines at `right`; returns the baseline after the last line.
  @discardableResult
  mutating func write(
    _ text: String, left: Double = 40, right: Double = 560, baseline: Double, spacing: Double = 24,
    bottom: Double = 830
  ) -> Double {
    var x = left
    var y = baseline
    for word in text.split(whereSeparator: \.isWhitespace).map(String.init) {
      let length = word.reduce(0) { $0 + letter($1).advance * size }
      if x > left, x + length > right {
        x = left + Double.random(in: 0...6, using: &rng)
        y += spacing
      }
      if y > bottom { return y }
      x = write(word: word, x: x, baseline: y) + size * Double.random(in: 0.32...0.5, using: &rng)
    }
    return y + spacing
  }

  private mutating func write(word: String, x start: Double, baseline: Double) -> Double {
    var x = start
    let first = strokes.count
    let slant = Double.random(in: -0.08...0.16, using: &rng) * strength
    let lift = Double.random(in: -0.05...0.05, using: &rng) * strength
    for character in word {
      let letter = letter(character)
      let grown = 1 + Double.random(in: -0.09...0.09, using: &rng) * strength
      let dy = (lift + Double.random(in: -0.035...0.035, using: &rng) * strength) * size
      let phase = (0..<4).map { _ in Double.random(in: 0...(2 * .pi), using: &rng) }
      let bend = 0.022 * strength
      for line in letter.lines {
        strokes.append(
          Stroke(
            samples: line.map { p in
              let bent = Point(
                p.x + bend * sin(p.y * 7 + phase[0]) + bend * sin(p.x * 9 + phase[1]),
                p.y + bend * sin(p.x * 8 + phase[2]) + bend * sin(p.y * 10 + phase[3]))
              return Sample(
                point: Point(
                  x + (bent.x - bent.y * slant) * size * grown, baseline + dy + bent.y * size * grown))
            }, width: width))
      }
      x += letter.advance * size * (1 + Double.random(in: -0.05...0.05, using: &rng) * strength)
    }
    let boxes = strokes[first...].map(\.bounds)
    if let left = boxes.map(\.x).min(), let top = boxes.map(\.y).min(),
      let right = boxes.map({ $0.x + $0.width }).max(), let bottom = boxes.map({ $0.y + $0.height }).max()
    {
      words.append(Word(text: word, bounds: Rect(x: left, y: top, width: right - left, height: bottom - top)))
    }
    return x
  }

  func page() -> Page {
    var page = Page()
    page.strokes = strokes
    return page
  }

  // MARK: letters

  private static let em = 72.0

  private mutating func letter(_ character: Character) -> Letter {
    if let known = letters[character] { return known }
    let made = Self.trace(character, font: font)
    letters[character] = made
    return made
  }

  // Draws the letter, thins it to a line one pixel wide and follows that line.
  private static func trace(_ character: Character, font: CTFont) -> Letter {
    let line = CTLineCreateWithAttributedString(
      NSAttributedString(
        string: String(character), attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
    let advance = CTLineGetTypographicBounds(line, nil, nil, nil)
    let width = Int(em * 3), height = Int(em * 3)
    let origin = CGPoint(x: em, y: em)
    var pixels = [UInt8](repeating: 0, count: width * height)
    pixels.withUnsafeMutableBytes { raw in
      guard
        let c = CGContext(
          data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
      else { return }
      c.setFillColor(CGColor(gray: 1, alpha: 1))
      c.setAllowsFontSmoothing(false)
      c.textPosition = origin
      // The run's own colour is black on black; the white fill has to be asked for.
      c.setTextDrawingMode(.fill)
      for run in CTLineGetGlyphRuns(line) as! [CTRun] {
        let count = CTRunGetGlyphCount(run)
        var glyphs = [CGGlyph](repeating: 0, count: count)
        var places = [CGPoint](repeating: .zero, count: count)
        CTRunGetGlyphs(run, CFRange(), &glyphs)
        CTRunGetPositions(run, CFRange(), &places)
        let attributes = CTRunGetAttributes(run) as NSDictionary
        let used = attributes[kCTFontAttributeName as String] as! CTFont
        CTFontDrawGlyphs(used, glyphs, places.map { CGPoint(x: $0.x + origin.x, y: $0.y + origin.y) }, count, c)
      }
    }
    var ink = pixels.map { $0 > 110 }
    thin(&ink, width: width, height: height)
    let lines = follow(ink, width: width, height: height).map { path in
      smoothed(path).map { p in
        // Rows count from the top, the baseline is `em` from the bottom.
        Point((p.x - origin.x) / em, (p.y - (Double(height) - origin.y)) / em)
      }
    }
    return Letter(lines: lines, advance: advance / em)
  }

  // Zhang and Suen's thinning.
  private static func thin(_ ink: inout [Bool], width: Int, height: Int) {
    var changed = true
    while changed {
      changed = false
      for step in 0..<2 {
        var gone: [Int] = []
        for y in 1..<(height - 1) {
          for x in 1..<(width - 1) where ink[y * width + x] {
            let i = y * width + x
            let p = [
              ink[i - width], ink[i - width + 1], ink[i + 1], ink[i + width + 1], ink[i + width],
              ink[i + width - 1], ink[i - 1], ink[i - width - 1],
            ]
            let count = p.filter { $0 }.count
            guard (2...6).contains(count) else { continue }
            guard (0..<8).filter({ !p[$0] && p[($0 + 1) % 8] }).count == 1 else { continue }
            if step == 0 {
              if (p[0] && p[2] && p[4]) || (p[2] && p[4] && p[6]) { continue }
            } else {
              if (p[0] && p[2] && p[6]) || (p[0] && p[4] && p[6]) { continue }
            }
            gone.append(i)
          }
        }
        for i in gone { ink[i] = false }
        if !gone.isEmpty { changed = true }
      }
    }
  }

  // The thin lines as paths: each starts at an end of a line where there is one and goes straight on
  // where lines cross.
  private static func follow(_ ink: [Bool], width: Int, height: Int) -> [[Point]] {
    var left = Set(ink.indices.filter { ink[$0] })
    let around = [-width, 1, width, -1, -width + 1, width + 1, width - 1, -width - 1]
    var paths: [[Point]] = []
    func point(_ i: Int) -> Point { Point(Double(i % width), Double(i / width)) }
    while !left.isEmpty {
      let ends = left.filter { i in around.filter { left.contains(i + $0) }.count <= 1 }
      let start = (ends.isEmpty ? left : ends).min()!
      var path = [start]
      left.remove(start)
      while let next = around.map({ path.last! + $0 }).filter({ left.contains($0) }).min(by: { a, b in
        turn(path, to: a, width: width) < turn(path, to: b, width: width)
      }) {
        path.append(next)
        left.remove(next)
      }
      // A few pixels beside a line are what thinning left of a thick spot, not something written; a few
      // on their own are a dot.
      let alone = !path.contains { i in around.contains { ink[i + $0] && !path.contains(i + $0) } }
      if path.count > 6 || alone { paths.append(path.map(point)) }
    }
    return paths
  }
  private static func turn(_ path: [Int], to next: Int, width: Int) -> Double {
    let last = path.last!
    let back = path[max(0, path.count - 6)]
    let ax = Double(last % width - back % width), ay = Double(last / width - back / width)
    let bx = Double(next % width - last % width), by = Double(next / width - last / width)
    guard ax != 0 || ay != 0 else { return hypot(bx, by) }
    return 1 - (ax * bx + ay * by) / (hypot(ax, ay) * hypot(bx, by))
  }
  private static func smoothed(_ path: [Point]) -> [Point] {
    guard path.count > 4 else {
      let p = path[0]
      return path.count > 1 ? path : [p, Point(p.x + 0.8, p.y + 0.8)]
    }
    let soft = path.indices.map { i -> Point in
      let near = path[max(0, i - 2)...min(path.count - 1, i + 2)]
      return Point(
        near.map(\.x).reduce(0, +) / Double(near.count), near.map(\.y).reduce(0, +) / Double(near.count))
    }
    return soft.enumerated().filter { $0.offset % 2 == 0 || $0.offset == soft.count - 1 }.map(\.element)
  }
}
