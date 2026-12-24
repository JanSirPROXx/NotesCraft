import CoreGraphics
import Foundation
import NoteCraftCore
import Vision

// Reads the ink of a page. Behind a protocol for the tests, and because Apple's own reader of strokes
// (`PKStrokeRecognizer`, iOS 27) can take the place of Vision once the app is built with that SDK.
protocol HandwritingRecognizing: Sendable {
  // Changes when the same ink may be read differently; older readings are then made again.
  var version: String { get }
  // The words of each line with their place on the page. Stops soon after its task is cancelled.
  func read(_ strokes: [Stroke]) async throws -> [[HandwrittenWord]]
  // Reads printed text in a picture (a scanned page, a photo) that is upright: the words with their place
  // in the picture's pixels, counted from its top left corner. Pixels, because a word is kept in whole points.
  func readPicture(_ image: CGImage) async throws -> [[HandwrittenWord]]
}

extension HandwritingRecognizing {
  func readPicture(_ image: CGImage) async throws -> [[HandwrittenWord]] { [] }
}

// Vision's text recognition, which runs on the device and needs no network. It looks at a picture, so the
// ink is drawn black on white without the paper, the highlighter and the colors.
//
// Every page is read twice, with and without the language correction. The correction finds more words, but
// it reports full confidence for all of them, also for those it guessed (measured: docs/HANDWRITING.md).
// A word counts as sure only when the plain reading says the same at the same place.
struct VisionHandwriting: HandwritingRecognizing {
  let languages: [String]

  init(preferred: [String] = Locale.preferredLanguages) {
    let supported = (try? VNRecognizeTextRequest().supportedRecognitionLanguages()) ?? []
    var languages: [String] = []
    // German and English are always read: notes mix them, whatever the device is set to.
    for wanted in preferred + ["de-DE", "en-US"] {
      let code = wanted.prefix { $0 != "-" }
      guard let match = supported.first(where: { $0 == wanted }) ?? supported.first(where: { $0.prefix { $0 != "-" } == code }),
        !languages.contains(match)
      else { continue }
      languages.append(match)
    }
    self.languages = languages
  }

  // The number at the end counts changes to this file that change what is read.
  var version: String { "vision\(VNRecognizeTextRequestRevision3) \(languages.joined(separator: ",")) 1" }

  // Pixels per point. Vision finds as much at 2 in writing of ordinary size, but less in small writing,
  // and takes no longer at 3.
  private static let density = 3.0
  // An endless whiteboard is read in pieces. They overlap, so a word at an edge is whole in one of them.
  static let tile = 1000.0
  static let overlap = 130.0

  func read(_ strokes: [Stroke]) async throws -> [[HandwrittenWord]] {
    let ink = strokes.filter(Handwriting.isWriting)
    var lines: [[HandwrittenWord]] = []
    for area in Self.areas(of: ink) {
      try Task.checkCancellation()
      let near = ink.filter { $0.bounds.intersects(area.picture) }
      guard !near.isEmpty else { continue }
      let job = Job(languages: languages)
      let words = try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { done in
          // Vision blocks its thread for the whole reading, which a thread of Swift's own small pool must
          // not do. `.utility`, not `.background`: the system holds that one back for half a minute.
          Self.queue.async { done.resume(with: Result { try job.run(near, area.picture) }) }
        }
      } onCancel: {
        job.cancel()
      }
      // A word belongs to the piece its middle is in, so none is found twice.
      lines += words.map { $0.filter { area.owns($0.bounds) } }.filter { !$0.isEmpty }
    }
    return lines
  }
  private static let queue = DispatchQueue(label: "handwriting", qos: .utility)

  func readPicture(_ image: CGImage) async throws -> [[HandwrittenWord]] {
    let job = Job(languages: languages)
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { done in
        Self.queue.async { done.resume(with: Result { try job.runPicture(image) }) }
      }
    } onCancel: {
      job.cancel()
    }
  }

  struct Area: Equatable {
    var picture: Rect
    var core: Rect
    func owns(_ word: Rect) -> Bool {
      let x = word.x + word.width / 2, y = word.y + word.height / 2
      return x >= core.x && x < core.x + core.width && y >= core.y && y < core.y + core.height
    }
  }
  static func areas(of ink: [Stroke]) -> [Area] {
    let bounds = ink.map(\.bounds)
    guard let left = bounds.map(\.x).min(), let top = bounds.map(\.y).min(),
      let right = bounds.map({ $0.x + $0.width }).max(), let bottom = bounds.map({ $0.y + $0.height }).max()
    else { return [] }
    // White around the ink: letters that touch the edge of a picture are read worse.
    let margin = 16.0
    let columns = pieces(from: left - margin, to: right + margin)
    let rows = pieces(from: top - margin, to: bottom + margin)
    let sideways = columns.count > 1 ? overlap : 0
    let upright = rows.count > 1 ? overlap : 0
    var areas: [Area] = []
    for row in rows {
      for column in columns {
        let core = Rect(
          x: column.lowerBound, y: row.lowerBound, width: column.upperBound - column.lowerBound,
          height: row.upperBound - row.lowerBound)
        let picture = Rect(
          x: core.x - sideways, y: core.y - upright, width: core.width + 2 * sideways,
          height: core.height + 2 * upright)
        areas.append(Area(picture: picture, core: core))
      }
    }
    return areas
  }
  private static func pieces(from: Double, to: Double) -> [Range<Double>] {
    let length = to - from
    guard length > tile + overlap else { return [from..<to] }
    let count = Int((length / tile).rounded(.up))
    let step = length / Double(count)
    return (0..<count).map { from + step * Double($0)..<from + step * Double($0 + 1) }
  }

  static func picture(_ strokes: [Stroke], _ area: Rect) -> CGImage? {
    let width = Int((area.width * density).rounded(.up)), height = Int((area.height * density).rounded(.up))
    guard width > 0, height > 0,
      let c = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
    else { return nil }
    c.setFillColor(CGColor(gray: 1, alpha: 1))
    c.fill(CGRect(x: 0, y: 0, width: width, height: height))
    c.translateBy(x: 0, y: Double(height))
    c.scaleBy(x: density, y: -density)
    c.translateBy(x: -area.x, y: -area.y)
    c.setStrokeColor(CGColor(gray: 0, alpha: 1))
    c.setLineCap(.round)
    c.setLineJoin(.round)
    for stroke in strokes {
      // A plain line of the pen's width: what the nib does to it says nothing about the letters, and
      // drawing it costs several times as much. A wide brush would close the letters.
      c.setLineWidth(min(3, max(0.8, stroke.width)))
      c.addLines(between: stroke.samples.map { CGPoint(x: $0.point.x, y: $0.point.y) })
      if stroke.samples.count == 1, let dot = stroke.samples.first {
        c.addLine(to: CGPoint(x: dot.point.x + 0.1, y: dot.point.y))
      }
      c.strokePath()
    }
    return c.makeImage()
  }

  // One picture being read. Vision's requests may be cancelled from any thread, but are not marked so.
  private final class Job: @unchecked Sendable {
    private let corrected = VNRecognizeTextRequest()
    private let plain = VNRecognizeTextRequest()
    private let lock = NSLock()
    private var cancelled = false

    init(languages: [String]) {
      for request in [corrected, plain] {
        request.revision = VNRecognizeTextRequestRevision3
        request.recognitionLevel = .accurate
        request.recognitionLanguages = languages
      }
      corrected.usesLanguageCorrection = true
      plain.usesLanguageCorrection = false
    }
    func cancel() {
      lock.withLock { cancelled = true }
      corrected.cancel()
      plain.cancel()
    }
    private func checkCancelled() throws {
      if lock.withLock({ cancelled }) { throw CancellationError() }
    }

    func run(_ strokes: [Stroke], _ area: Rect) throws -> [[HandwrittenWord]] {
      try autoreleasepool {
        try checkCancelled()
        guard let image = VisionHandwriting.picture(strokes, area) else { return [] }
        return try perform(image, area)
      }
    }
    func runPicture(_ image: CGImage) throws -> [[HandwrittenWord]] {
      try autoreleasepool {
        try checkCancelled()
        return try perform(image, Rect(x: 0, y: 0, width: Double(image.width), height: Double(image.height)))
      }
    }
    // The words of a picture that covers `area` of the page (for a picture of its own: its pixels).
    private func perform(_ image: CGImage, _ area: Rect) throws -> [[HandwrittenWord]] {
      do {
        try VNImageRequestHandler(cgImage: image).perform([corrected, plain])
      } catch {
        // A cancelled request fails with an error of Vision's own.
        try checkCancelled()
        throw error
      }
      try checkCancelled()
      let check = Self.words(plain, area).flatMap { $0 }
      return Self.words(corrected, area).map { line in
        line.map { word in
          let text = Handwriting.plain(word.text)
          let sure = check.contains {
            Handwriting.plain($0.text) == text && Self.samePlace($0.bounds, word.bounds)
          }
          return HandwrittenWord(text: word.text, bounds: word.bounds, sure: sure)
        }
      }
    }
    private static func samePlace(_ a: Rect, _ b: Rect) -> Bool {
      let width = min(a.x + a.width, b.x + b.width) - max(a.x, b.x)
      let height = min(a.y + a.height, b.y + b.height) - max(a.y, b.y)
      guard width > 0, height > 0 else { return false }
      return width * height > 0.3 * min(a.width * a.height, b.width * b.height)
    }
    private static func words(
      _ request: VNRecognizeTextRequest, _ area: Rect
    ) -> [[(text: String, bounds: Rect)]] {
      (request.results ?? []).compactMap { line in
        guard let best = line.topCandidates(1).first else { return nil }
        let text = best.string
        return text.split(whereSeparator: \.isWhitespace).compactMap { word in
          guard let box = try? best.boundingBox(for: word.startIndex..<word.endIndex)?.boundingBox else {
            return nil
          }
          // Vision counts from the bottom left, in parts of the picture.
          return (
            String(word),
            Rect(
              x: area.x + box.minX * area.width, y: area.y + (1 - box.maxY) * area.height,
              width: box.width * area.width, height: box.height * area.height)
          )
        }
      }
    }
  }
}

#if DEBUG
  // Gives every page with ink the same words, side by side over the ink. UI tests use it: they are about
  // finding a word, not about how well a simulator reads.
  struct FixedHandwriting: HandwritingRecognizing {
    // A word that ends in "?" was not read with certainty.
    let words: [String]
    var version: String { "fixed " + words.joined(separator: " ") }
    func read(_ strokes: [Stroke]) async throws -> [[HandwrittenWord]] {
      guard let area = VisionHandwriting.areas(of: strokes.filter(Handwriting.isWriting)).first?.core else { return [] }
      let width = area.width / Double(words.count)
      return [
        words.enumerated().map { index, word in
          HandwrittenWord(
            text: word.hasSuffix("?") ? String(word.dropLast()) : word,
            bounds: Rect(x: area.x + Double(index) * width, y: area.y, width: width * 0.9, height: area.height),
            sure: !word.hasSuffix("?"))
        }
      ]
    }
  }
#endif
