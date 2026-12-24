import CoreGraphics
import Foundation
import ImageIO
import NoteCraftCore
import PDFKit

// The print of pages: printed text in a PDF page without a text layer (a scan) and in the pictures on a
// page (a photo, a scanned sheet). It is read like handwriting, in the background (`HandwritingIndex`), and
// the words are found by search with their place on the page. A PDF page that has a text layer is not read
// (search finds its text already), and a picture is read once for its file, whatever page it is on.
//
// Memory: one page or one picture is drawn at a time, at most `longestSide` pixels on its longest side, and
// is let go before the next one. A 300-page scan never holds more than one of them.
enum PrintReader {
  static let longestSide = 2200.0

  // Digests of the files a page prints from, which are not yet known. Hashing a file is done once.
  static func files(of page: Page) -> [String] {
    var names = page.images.map(\.filename)
    if let pdf = page.backgroundPDF { names.append(pdf) }
    return names
  }

  // What the print of a page was read from; "" when the page has no print to read. A PDF page is keyed by
  // the file and its page number, a picture by its file and its place and turn on the page.
  static func key(of page: Page, digests: [String: String]) -> String {
    var parts: [String] = []
    if let pdf = page.backgroundPDF, let digest = digests[pdf] {
      parts.append("pdf:\(digest)#\(page.backgroundPage ?? 0)")
    }
    for image in page.images {
      guard let digest = digests[image.filename] else { continue }
      let f = image.frame
      // The crop alone changes what is shown when the frame happens to stay the same.
      let crop = image.crop.map { ",\($0.x),\($0.y),\($0.width),\($0.height)" } ?? ""
      parts.append(
        "pic:\(digest)@\(f.x.rounded()),\(f.y.rounded()),\(f.width.rounded()),\(f.height.rounded()),\(image.rotation)\(crop)")
    }
    return parts.joined(separator: "|")
  }

  // Whether PDF pages have a text layer, with each document opened once.
  struct TextLayers {
    let assets: [String: Data]
    private var open: [String: PDFDocument] = [:]
    init(assets: [String: Data]) { self.assets = assets }
    mutating func has(_ page: Page) -> Bool {
      guard let name = page.backgroundPDF else { return false }
      if open[name] == nil { open[name] = assets[name].flatMap(PDFDocument.init(data:)) }
      return autoreleasepool { PrintReader.hasText(open[name]?.page(at: page.backgroundPage ?? 0)) }
    }
  }
  static func hasText(_ page: PDFPage?) -> Bool {
    !(page?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  struct Result: Sendable {
    // In the coordinates of the page.
    var lines: [[HandwrittenWord]]
    // Pictures read now, by their digest.
    var pictures: [String: PictureReading]
  }

  // Reads the print of one page. `pictures` are the readings that are kept already: a picture is only read
  // when it is not among them.
  static func read(
    _ page: Page, assets: [String: Data], digests: [String: String], pictures: [String: PictureReading],
    reader: any HandwritingRecognizing, version: String
  ) async throws -> Result {
    var lines: [[HandwrittenWord]] = []
    var fresh: [String: PictureReading] = [:]
    if let pdf = page.backgroundPDF, let data = assets[pdf] {
      lines += try await pdfLines(data, index: page.backgroundPage ?? 0, size: page.dimensions, reader: reader)
    }
    for image in page.images {
      guard let digest = digests[image.filename] else { continue }
      var known = pictures[digest] ?? fresh[digest]
      if known?.reader != version {
        try Task.checkCancellation()
        guard let data = assets[image.filename], let picture = pictureImage(data) else { continue }
        let words = try await reader.readPicture(picture)
        known = PictureReading(reader: version, width: Double(picture.width), height: Double(picture.height), lines: words)
        fresh[digest] = known
      }
      guard let known else { continue }
      // Read once for the whole picture; what a crop hides is not found, copied or exported.
      lines += known.lines.map { line in line.compactMap { placed($0, on: image, pixels: known.width, known.height) } }
        .filter { !$0.isEmpty }
    }
    return Result(lines: lines, pictures: fresh)
  }

  // The text layer of a PDF page is searched as it is; only a page without one is read. The page is drawn
  // and let go before the reader runs, so no document is held while waiting.
  static func pdfLines(_ data: Data, index: Int, size: Point, reader: any HandwritingRecognizing) async throws
    -> [[HandwrittenWord]]
  {
    let image: CGImage? = autoreleasepool {
      guard let document = PDFDocument(data: data), let page = document.page(at: index) else { return nil }
      if hasText(page) { return nil }
      return render(page, size: size)
    }
    guard let image else { return [] }
    let words = try await reader.readPicture(image)
    // The picture is the page: its pixels are scaled to the size of the page.
    let sx = size.x / Double(image.width), sy = size.y / Double(image.height)
    return words.map { line in
      line.map { word in
        HandwrittenWord(
          text: word.text,
          bounds: Rect(
            x: word.bounds.x * sx, y: word.bounds.y * sy, width: word.bounds.width * sx,
            height: word.bounds.height * sy), sure: word.sure)
      }
    }
  }

  // The page in gray as it lies on the page of the notebook: `size` in points, turned the way the file says
  // (scanners often write the sheet sideways and a rotation beside it), `longestSide` pixels long.
  static func render(_ page: PDFPage, size: Point) -> CGImage? {
    guard size.x > 0, size.y > 0, let reference = page.pageRef else { return nil }
    let scale = longestSide / max(size.x, size.y)
    let width = Int((size.x * scale).rounded(.up)), height = Int((size.y * scale).rounded(.up))
    guard
      let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
    else { return nil }
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.scaleBy(x: scale, y: scale)
    context.concatenate(placement(of: reference, in: size))
    PageRenderer.drawWithAnnotations(page, in: context)
    return context.makeImage()
  }
  // Where the renderer puts the PDF page on the page of the notebook, counted from the bottom.
  static func placement(of page: CGPDFPage, in size: Point) -> CGAffineTransform {
    page.getDrawingTransform(
      .mediaBox, rect: CGRect(x: 0, y: 0, width: size.x, height: size.y), rotate: 0, preserveAspectRatio: true)
  }

  // The text of a PDF page that has its own, line by line in the order of the file.
  static func textLines(_ page: Page, in document: PDFDocument?) -> [[HandwrittenWord]] {
    guard let source = document?.page(at: page.backgroundPage ?? 0), hasText(source),
      let reference = source.pageRef,
      let all = source.selection(for: NSRange(location: 0, length: source.numberOfCharacters))
    else { return [] }
    let size = page.dimensions
    let transform = placement(of: reference, in: size)
    return all.selectionsByLine().compactMap { line in
      let text = (line.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      guard !text.isEmpty else { return nil }
      let r = line.bounds(for: source).applying(transform)
      return [
        HandwrittenWord(
          text: text, bounds: Rect(x: r.minX, y: size.y - r.maxY, width: r.width, height: r.height), sure: true)
      ]
    }
  }

  // A picture as an upright image of at most `longestSide` pixels, as it is turned on the page.
  static func pictureImage(_ data: Data) -> CGImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: longestSide,
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
  }

  // Words of a picture (its pixels, from the top left corner) in the coordinates of the page: the picture's
  // frame, turned about its middle as it is shown. Nil for a word that a crop of the picture cuts away.
  static func placed(_ word: HandwrittenWord, on image: PageAsset, pixels width: Double, _ height: Double)
    -> HandwrittenWord?
  {
    let f = image.frame
    let crop = image.crop ?? Rect(x: 0, y: 0, width: 1, height: 1)
    let cx = f.x + f.width / 2, cy = f.y + f.height / 2
    let c = cos(image.rotation), s = sin(image.rotation)
    // As fractions of the part that is shown.
    func across(_ x: Double) -> Double { (x / max(width, 1) - crop.x) / max(crop.width, 1e-6) }
    func down(_ y: Double) -> Double { (y / max(height, 1) - crop.y) / max(crop.height, 1e-6) }
    var u0 = across(word.bounds.x), u1 = across(word.bounds.x + word.bounds.width)
    var v0 = down(word.bounds.y), v1 = down(word.bounds.y + word.bounds.height)
    if image.crop != nil {
      let whole = (u1 - u0) * (v1 - v0)
      (u0, u1, v0, v1) = (max(0, u0), min(1, u1), max(0, v0), min(1, v1))
      guard u1 > u0, v1 > v0, (u1 - u0) * (v1 - v0) >= whole * 0.75 else { return nil }
    }
    let corners = [(u0, v0), (u1, v0), (u0, v1), (u1, v1)].map { corner -> Point in
      let x = f.x + corner.0 * f.width - cx, y = f.y + corner.1 * f.height - cy
      return Point(cx + x * c - y * s, cy + x * s + y * c)
    }
    let xs = corners.map(\.x), ys = corners.map(\.y)
    let minX = xs.min() ?? 0, minY = ys.min() ?? 0
    return HandwrittenWord(
      text: word.text,
      bounds: Rect(x: minX, y: minY, width: (xs.max() ?? 0) - minX, height: (ys.max() ?? 0) - minY),
      sure: word.sure)
  }
}
