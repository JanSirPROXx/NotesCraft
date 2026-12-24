import CoreGraphics
import Foundation
import ImageIO
import NoteCraftCore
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

@Test func aPictureTurnedOnThePageIsPlacedAroundItsMiddle() {
  let word = HandwrittenWord(text: "a", bounds: Rect(x: 0, y: 0, width: 100, height: 100), sure: true)
  // A whole square picture turned by a quarter turn covers the same square, about its middle.
  var picture = PageAsset(filename: "a", frame: Rect(x: 0, y: 0, width: 200, height: 200))
  picture.rotation = .pi / 2
  let turned = PrintReader.placed(word, on: picture, pixels: 100, 100)
  #expect(abs(turned.bounds.x) < 1 && abs(turned.bounds.width - 200) < 1, "a square turned a quarter stays in its square")
  let straight = PrintReader.placed(
    word, on: PageAsset(filename: "a", frame: Rect(x: 0, y: 0, width: 200, height: 200)), pixels: 100, 100)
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
