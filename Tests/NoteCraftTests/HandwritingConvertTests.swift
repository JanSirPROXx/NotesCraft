import CoreGraphics
import Foundation
import ImageIO
import NoteCraftCore
import PDFKit
import os
import Testing

@testable import NoteCraft

// Reads a stroke of n samples as the n-th word of the list; a picture as one line of two words. A word that
// ends in "?" was not read with certainty.
private final class StubReader: HandwritingRecognizing {
  let words: [String]
  let version = "stub 1"
  struct State {
    var pictures = 0
    var strokes = 0
  }
  let state = OSAllocatedUnfairLock(initialState: State())
  var pictures: Int { state.withLock { $0.pictures } }

  init(_ words: [String]) { self.words = words }

  func read(_ strokes: [Stroke]) async throws -> [[HandwrittenWord]] {
    state.withLock { $0.strokes += strokes.count }
    return strokes.map {
      let word = words[min($0.samples.count, words.count - 1)]
      return [HandwrittenWord(text: word.hasSuffix("?") ? String(word.dropLast()) : word, bounds: $0.bounds, sure: !word.hasSuffix("?"))]
    }
  }
  func readPicture(_ image: CGImage) async throws -> [[HandwrittenWord]] {
    state.withLock { $0.pictures += 1 }
    // Pixels: the top left corner of the picture is the origin.
    let w = Double(image.width), h = Double(image.height)
    return [[
      HandwrittenWord(text: "Garantie", bounds: Rect(x: w * 0.1, y: h * 0.2, width: w * 0.3, height: h * 0.05), sure: true),
      HandwrittenWord(text: "Termin", bounds: Rect(x: w * 0.5, y: h * 0.2, width: w * 0.3, height: h * 0.05), sure: false),
    ]]
  }
}

private func png(width: Int = 400, height: Int = 200) -> Data {
  let context = CGContext(
    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
  context.fill(CGRect(x: 0, y: 0, width: width, height: height))
  let image = context.makeImage()!
  let data = NSMutableData()
  let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
  CGImageDestinationAddImage(destination, image, nil)
  CGImageDestinationFinalize(destination)
  return data as Data
}

private func ink(_ words: Int, at y: Double = 100) -> Stroke {
  Stroke(samples: (0..<words).map { Sample(point: Point(50 + Double($0) * 10, y)) })
}

// A picture on a page is read once for its file: on the next page that shows it, the reading is kept.
@Test func aPictureIsReadOnceForItsFileWhateverPageItIsOn() async throws {
  let data = png()
  let digest = ContentDigest.of(data)
  var first = Page()
  first.images = [PageAsset(filename: "a.png", frame: Rect(x: 100, y: 100, width: 200, height: 100))]
  var second = Page()
  second.images = [PageAsset(filename: "a.png", frame: Rect(x: 300, y: 400, width: 100, height: 50))]
  let assets = ["a.png": data]
  let digests = ["a.png": digest]
  let reader = StubReader(["x"])

  let one = try await PrintReader.read(
    first, assets: assets, digests: digests, pictures: [:], reader: reader, version: reader.version)
  #expect(reader.pictures == 1)
  #expect(one.pictures[digest]?.width == 400)
  let two = try await PrintReader.read(
    second, assets: assets, digests: digests, pictures: one.pictures, reader: reader, version: reader.version)
  #expect(reader.pictures == 1, "the second page takes the reading of the first")
  #expect(two.pictures.isEmpty)

  // The words sit in the frame of each page: 10 % of the width, 20 % of the height from its top left corner.
  let garantie = try #require(one.lines.first?.first)
  #expect(abs(garantie.bounds.x - (100 + 0.1 * 200)) < 1 && abs(garantie.bounds.y - (100 + 0.2 * 100)) < 1)
  let moved = try #require(two.lines.first?.first)
  #expect(abs(moved.bounds.x - (300 + 0.1 * 100)) < 1 && abs(moved.bounds.y - (400 + 0.2 * 50)) < 1)
  #expect(one.lines.first?.last?.sure == false, "an unsure word is still unsure on the page")
}

// What a crop cuts away is not on the page: not for the search, a copy as text or an exported PDF.
@Test func wordsOutsideTheCropOfAPictureAreGoneAndTheOthersStayInPlace() throws {
  var picture = PageAsset(filename: "a", frame: Rect(x: 100, y: 100, width: 200, height: 100))
  let left = HandwrittenWord(text: "secret", bounds: Rect(x: 10, y: 40, width: 30, height: 20), sure: true)
  let right = HandwrittenWord(text: "public", bounds: Rect(x: 60, y: 40, width: 30, height: 20), sure: true)
  let half = HandwrittenWord(text: "half", bounds: Rect(x: 40, y: 40, width: 20, height: 20), sure: true)
  let before = try #require(PrintReader.placed(right, on: picture, pixels: 100, 100)).bounds
  func key() -> String {
    var page = Page()
    page.images = [picture]
    return PrintReader.key(of: page, digests: ["a": "d"])
  }
  let uncropped = key()
  for turn in [0, Double.pi / 6] {
    picture.resetCrop()
    picture.rotation = turn
    let whole = try #require(PrintReader.placed(right, on: picture, pixels: 100, 100)).bounds
    picture.crop(to: Rect(x: 0.5, y: 0, width: 0.5, height: 1))
    let cropped = try #require(PrintReader.placed(right, on: picture, pixels: 100, 100)).bounds
    #expect(abs(cropped.x - whole.x) < 1e-6 && abs(cropped.y - whole.y) < 1e-6)
    #expect(abs(cropped.width - whole.width) < 1e-6 && abs(cropped.height - whole.height) < 1e-6)
    #expect(PrintReader.placed(left, on: picture, pixels: 100, 100) == nil)
    #expect(PrintReader.placed(half, on: picture, pixels: 100, 100) == nil, "half a word is not that word")
  }
  #expect(before.x == 220 && before.width == 60)
  #expect(key() != uncropped, "a crop is read again")
}

@Test func aPictureTurnedOnThePageIsPlacedAroundItsMiddle() throws {
  let word = HandwrittenWord(text: "a", bounds: Rect(x: 0, y: 0, width: 100, height: 100), sure: true)
  // A whole square picture turned by a quarter turn covers the same square, about its middle.
  var picture = PageAsset(filename: "a", frame: Rect(x: 0, y: 0, width: 200, height: 200))
  picture.rotation = .pi / 2
  let turned = try #require(PrintReader.placed(word, on: picture, pixels: 100, 100))
  #expect(abs(turned.bounds.x) < 1 && abs(turned.bounds.width - 200) < 1, "a square turned a quarter stays in its square")
  let straight = try #require(
    PrintReader.placed(
      word, on: PageAsset(filename: "a", frame: Rect(x: 0, y: 0, width: 200, height: 200)), pixels: 100, 100))
  #expect(abs(straight.bounds.width - 200) < 1 && abs(straight.bounds.x) < 1)
}

@Test func aScannedPageAndAPictureOfAPageKeyOnTheirFiles() {
  var page = Page()
  page.backgroundPDF = "scan.pdf"
  page.backgroundPage = 2
  #expect(PrintReader.key(of: page, digests: [:]).isEmpty, "not read before the file is known")
  let key = PrintReader.key(of: page, digests: ["scan.pdf": "ab"])
  #expect(key == "pdf:ab#2")
}

// Convert to text reads what is selected and visible, and nothing that tape hides.
@Test func convertReadsTheSelectionThatIsVisible() async throws {
  let shown = ink(3, at: 100)
  let other = ink(2, at: 300)
  var strip = Stroke(samples: [Sample(point: Point(0, 200)), Sample(point: Point(200, 200))], width: 60)
  strip.tape = Tape(pattern: .plain, revealed: false)
  let hidden = ink(4, at: 200)
  let page = [shown, other, strip, hidden]
  let reader = StubReader(["Milch", "Brot", "Eier"])
  let outcome = try await HandwritingConverter.read(
    page: page, selection: [shown.id, hidden.id], reader: reader)
  #expect(outcome.ink == [shown.id], "the covered stroke is not read, the other is not selected")
  #expect(outcome.lines.flatMap { $0 }.map(\.text) == ["Eier"], "a stroke of three samples is the third word")
  #expect(outcome.text == "Eier")
  #expect(outcome.bounds != nil && outcome.color == shown.color)
  let nothing = try await HandwritingConverter.read(page: page, selection: [], reader: reader)
  #expect(nothing.isEmpty && nothing.ink.isEmpty)
}

// Copy and Markdown: the typed text and the handwriting of a page, in reading order, with a page per heading.
@Test func theNotebookIsWrittenAsTextPageByPage() async throws {
  var notebook = Notebook(title: "Sitzung", pages: [Page(), Page(), Page()])
  notebook.pages[0].texts = [TextBox(origin: Point(20, 40), text: "Hallo Welt")]
  notebook.pages[1].strokes = [ink(4, at: 80)]
  let package = NotebookPackage(notebook: notebook)
  let request = TranscriptExport.Request(
    scope: .notebook, title: "Sitzung", package: package, folder: nil, storage: nil, path: nil)
  let reader = StubReader(["Budget", "Garantie?", "Termin", "Protokoll"])
  let pages = try await TranscriptExport.pages(request, reader: reader, kept: nil) { _, _ in }
  #expect(pages.map(\.number) == [1, 2, 3])
  #expect(pages[0].lines.map { $0.map(\.text) } == [["Hallo", "Welt"]])
  #expect(pages[1].lines.map { $0.map(\.text) } == [["Protokoll"]], "a stroke of four samples")
  #expect(pages[2].lines.isEmpty)
  let markdown = HandwritingText.markdownDocument(title: "Sitzung", pages: pages)
  #expect(markdown.contains("## Page 1\n\nHallo Welt\n"))
  #expect(markdown.contains("## Page 3\n"))
  let plain = TranscriptExport.plain(pages)
  #expect(plain.contains("Hallo Welt"))
}

@Test func onePageIsCopiedAsItsOwnText() async throws {
  var notebook = Notebook(title: "Notiz", pages: [Page(), Page()])
  notebook.pages[1].texts = [TextBox(origin: Point(20, 40), text: "Zwei")]
  let request = TranscriptExport.Request(
    scope: .page(1), title: "Notiz", package: NotebookPackage(notebook: notebook), folder: nil, storage: nil,
    path: nil)
  let pages = try await TranscriptExport.pages(request, reader: StubReader(["x"]), kept: nil) { _, _ in }
  #expect(pages.map(\.number) == [2])
  #expect(TranscriptExport.plain(pages) == "Zwei")
}

// A Markdown file goes next to the notebook under a name that is not taken: an existing file is never written over.
@Test func aMarkdownFileIsNeverWrittenOverAnExistingOne() async throws {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent("md-" + UUID().uuidString)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  let files = VaultFiles()
  let first = await files.availableURL(in: folder, title: "Sitzung", extension: "md")
  _ = try await files.write(Data("eins".utf8), to: first, expected: nil, createOnly: true)
  let second = await files.availableURL(in: folder, title: "Sitzung", extension: "md")
  #expect(second.lastPathComponent == "Sitzung 2.md")
  _ = try await files.write(Data("zwei".utf8), to: second, expected: nil, createOnly: true)
  // Writing to a name that is taken now fails rather than replacing the file.
  await #expect(throws: Error.self) {
    _ = try await files.write(Data("drei".utf8), to: first, expected: nil, createOnly: true)
  }
  #expect(try String(contentsOf: first, encoding: .utf8) == "eins")
}

// A PDF page of its own size with text on it, turned by `rotation` degrees.
private func pdf(_ words: [(text: String, at: CGPoint)], rotation: Int = 0) throws -> Data {
  let data = NSMutableData()
  var box = CGRect(x: 0, y: 0, width: 400, height: 300)
  let context = try #require(CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil))
  context.beginPDFPage(nil)
  for word in words {
    let line = CTLineCreateWithAttributedString(
      NSAttributedString(
        string: word.text,
        attributes: [.init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 20, nil)]))
    context.textPosition = word.at
    CTLineDraw(line, context)
  }
  context.endPDFPage()
  context.closePDF()
  guard rotation != 0 else { return data as Data }
  let document = try #require(PDFDocument(data: data as Data))
  document.page(at: 0)?.rotation = rotation
  return try #require(document.dataRepresentation())
}

// The text of a PDF belongs to the page: it is copied with it, except where tape hides it, and the search
// does not give away what is under the tape either.
@MainActor @Test func theTextOfAPDFPageIsCopiedAndTapeHidesIt() async throws {
  wakePDFKit()
  let data = try pdf([("Question", CGPoint(x: 40, y: 250)), ("Answer", CGPoint(x: 40, y: 150))])
  var page = try #require(try PageRenderer.importPDF(data).first)
  page.backgroundPDF = "slides.pdf"
  var package = NotebookPackage(notebook: Notebook(title: "Slides", pages: [page]))
  package.assets["slides.pdf"] = data
  func copied() async throws -> String {
    let request = TranscriptExport.Request(
      scope: .notebook, title: "Slides", package: package, folder: nil, storage: nil, path: nil)
    return TranscriptExport.plain(
      try await TranscriptExport.pages(request, reader: StubReader(["x"]), kept: nil) { _, _ in })
  }
  #expect(try await copied() == "Question\nAnswer")
  #expect(DocumentSearch.find(package, query: "answer").count == 1)
  // "Answer" is written 150 points from the bottom of a page of 300.
  var strip = Stroke(samples: [Sample(point: Point(30, 143)), Sample(point: Point(200, 143))], width: 40)
  strip.tape = Tape(pattern: .plain, revealed: false)
  package.notebook.pages[0].strokes = [strip]
  #expect(try await copied() == "Question")
  #expect(DocumentSearch.find(package, query: "answer").isEmpty)
  #expect(DocumentSearch.find(package, query: "question").first?.snippet == "Question")
  package.notebook.pages[0].strokes[0].tape?.revealed = true
  #expect(DocumentSearch.find(package, query: "answer").count == 1)
}

// Scanners often write the sheet sideways with a rotation beside it: the reader gets it upright, as it is shown.
@MainActor @Test func aTurnedScanIsReadTheWayItIsShown() throws {
  wakePDFKit()
  let data = try pdf([("Upright", CGPoint(x: 40, y: 250))], rotation: 90)
  let page = try #require(try PageRenderer.importPDF(data).first)
  #expect(page.dimensions == Point(300, 400))
  let source = try #require(PDFDocument(data: data)?.page(at: 0))
  let image = try #require(PrintReader.render(source, size: page.dimensions))
  #expect(image.width * 4 == image.height * 3, "portrait, like the page")
  // The word is dark on white; its place has to be the one the text layer has on the page.
  var turned = page
  turned.backgroundPDF = "scan.pdf"
  let word = try #require(PrintReader.textLines(turned, in: PDFDocument(data: data)).first?.first)
  #expect(word.text == "Upright" && word.bounds.height > word.bounds.width, "the word runs downwards")
  let scale = Double(image.width) / page.dimensions.x
  let bytes = try #require(image.dataProvider?.data as Data?)
  var dark = 0, inside = 0
  var seen = CGRect.null
  for y in stride(from: 0, to: image.height, by: 3) {
    for x in stride(from: 0, to: image.width, by: 3) where bytes[y * image.bytesPerRow + x] < 100 {
      dark += 1
      let point = Point(Double(x) / scale, Double(y) / scale)
      let b = word.bounds
      seen = seen.union(CGRect(x: point.x, y: point.y, width: 1, height: 1))
      if point.x > b.x - 2, point.x < b.x + b.width + 2, point.y > b.y - 2, point.y < b.y + b.height + 2 { inside += 1 }
    }
  }
  #expect(dark > 50 && inside == dark, "\(inside) of \(dark) dark pixels lie where the word is: \(seen), not \(word.bounds)")
}

// A deck of slides with a text layer has nothing to read: it is settled in one look, and a strip that is put
// down or peeled needs no new reading of the page.
@MainActor @Test func slidesWithTheirOwnTextAreNotReadAndTapeNeedsNoNewReading() throws {
  wakePDFKit()
  let data = try pdf([("Slide", CGPoint(x: 40, y: 250))])
  var page = try #require(try PageRenderer.importPDF(data).first)
  page.backgroundPDF = "slides.pdf"
  var layers = PrintReader.TextLayers(assets: ["slides.pdf": data])
  let slide = layers.has(page), blank = layers.has(Page())
  #expect(slide && !blank)
  let written = ink(5, at: 100)
  var strip = Stroke(samples: [Sample(point: Point(0, 100)), Sample(point: Point(300, 100))], width: 60)
  strip.tape = Tape(pattern: .plain, revealed: false)
  #expect(Handwriting.fingerprint([written]) == Handwriting.fingerprint([written, strip]))
  let word = HandwrittenWord(text: "Geheim", bounds: Rect(x: 20, y: 90, width: 60, height: 20), sure: true)
  let parts = HandwritingIndex.Parts(handwriting: PageReading(ink: "a", reader: "b", lines: [[word]]))
  #expect(HandwritingIndex.ReadPage.make(strokes: [written, strip], parts: parts).page.reading.lines.isEmpty)
  strip.tape?.revealed = true
  #expect(HandwritingIndex.ReadPage.make(strokes: [written, strip], parts: parts).page.reading.lines == [[word]])
}

// What was cropped away must not leave the notebook in a PDF somebody else gets.
@MainActor @Test(arguments: [false, true]) func aPDFHoldsOnlyTheShownPartOfACroppedPicture(flattened: Bool) throws {
  let context = try #require(
    CGContext(
      data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
  let data = NSMutableData()
  let file = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
  CGImageDestinationAddImage(file, try #require(context.makeImage()), nil)
  #expect(CGImageDestinationFinalize(file))
  var picture = PageAsset(filename: "a.image", frame: Rect(x: 100, y: 100, width: 400, height: 200))
  picture.crop(to: Rect(x: 0.75, y: 0, width: 0.25, height: 1))
  var page = Page(paper: Paper(pattern: .blank))
  page.images = [picture]
  let package = NotebookPackage(notebook: Notebook(pages: [page]), assets: ["a.image": data as Data])
  let pdf = try PDFEditor.export(package, flattened: flattened)
  let document = try #require(CGDataProvider(data: pdf as CFData).flatMap { CGPDFDocument($0) })
  var widths: [Int] = []
  func collect(_ resources: CGPDFDictionaryRef, depth: Int = 0) {
    var objects: CGPDFDictionaryRef?
    guard depth < 4, CGPDFDictionaryGetDictionary(resources, "XObject", &objects), let objects else { return }
    var streams: [CGPDFStreamRef] = []
    CGPDFDictionaryApplyBlock(objects, { _, object, _ in
      var stream: CGPDFStreamRef?
      if CGPDFObjectGetValue(object, .stream, &stream), let stream { streams.append(stream) }
      return true
    }, nil)
    for stream in streams {
      guard let dictionary = CGPDFStreamGetDictionary(stream) else { continue }
      var width: CGPDFInteger = 0
      var inner: CGPDFDictionaryRef?
      if CGPDFDictionaryGetInteger(dictionary, "Width", &width) { widths.append(width) }
      if CGPDFDictionaryGetDictionary(dictionary, "Resources", &inner), let inner { collect(inner, depth: depth + 1) }
    }
  }
  let sheet = try #require(document.page(at: 1)?.dictionary)
  var resources: CGPDFDictionaryRef?
  if CGPDFDictionaryGetDictionary(sheet, "Resources", &resources), let resources { collect(resources) }
  #expect(widths == [100], "a quarter of 400 pixels: \(widths)")
}
