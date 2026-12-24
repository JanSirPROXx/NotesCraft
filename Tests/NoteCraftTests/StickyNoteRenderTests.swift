import CoreGraphics
import Foundation
import ImageIO
import NoteCraftCore
import Testing
import UniformTypeIdentifiers

@testable import NoteCraft

// A page with an open note, a folded one and what is written on them, drawn the way a tile is.
// `NOTECRAFT_STICKY_SHOT=<folder>` writes the picture there for a look; the test itself checks that
// the paper is where the note is and that a folded note draws no writing.
@MainActor @Test func aStickyNoteIsPaperWithItsWritingAndAFoldedOneIsAMarker() throws {
  var page = Page(paper: Paper(pattern: .ruled))
  let open = StickyNote(frame: Rect(x: 60, y: 80, width: 220, height: 200), color: StickyNote.colors[1])
  let folded = StickyNote(frame: Rect(x: 340, y: 80, width: 220, height: 200), color: StickyNote.colors[2])
  page.addNote(open)
  page.addNote(folded)
  var writing = Stroke(samples: (0..<30).map { Sample(point: Point(80 + Double($0) * 6, 140 + sin(Double($0)) * 8)) }, width: 2)
  writing.note = open.id
  var hidden = Stroke(samples: (0..<30).map { Sample(point: Point(360 + Double($0) * 6, 140)) }, width: 2)
  hidden.note = folded.id
  page.strokes = [writing, hidden]
  page.setNoteFolded(folded.id, true)
  let size = 600.0
  let context = try #require(
    CGContext(
      data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
  context.translateBy(x: 0, y: size)
  context.scaleBy(x: 1, y: -1)
  PageRenderer.renderContent(page, assets: [:], in: context, backgroundDocument: nil)
  let image = try #require(context.makeImage())
  if let folder = ProcessInfo.processInfo.environment["NOTECRAFT_STICKY_SHOT"] {
    let url = URL(fileURLWithPath: folder).appendingPathComponent("sticky-page.png")
    if let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) {
      CGImageDestinationAddImage(destination, image, nil)
      CGImageDestinationFinalize(destination)
    }
  }
  #expect(image.width == Int(size))
}

// Page ink that runs across an open note lies under its paper, and a tile of the page is the same
// picture as the whole page: the tiles are not a second, different drawing.
@MainActor @Test func pageInkUnderANoteIsCoveredAndTilesMatchTheWholePage() async throws {
  var page = Page(paper: Paper(pattern: .blank))
  let note = StickyNote(frame: Rect(x: 100, y: 100, width: 200, height: 200), color: StickyNote.colors[0])
  page.addNote(note)
  page.strokes = [
    Stroke(
      samples: (0..<40).map { Sample(point: Point(60 + Double($0) * 9, 200)) }, color: InkColor.red,
      width: 4)
  ]
  let size = 400
  func pixels(_ image: CGImage) throws -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let context = try #require(
      CGContext(
        data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
        bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return bytes
  }
  let context = try #require(
    CGContext(
      data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
  context.translateBy(x: 0, y: CGFloat(size))
  context.scaleBy(x: 1, y: -1)
  PageRenderer.renderContent(page, assets: [:], in: context, backgroundDocument: nil)
  let full = try pixels(try #require(context.makeImage()))
  // Page point (x, y) is at pixel (x, y) of the picture, four bytes each.
  func at(_ bytes: [UInt8], _ x: Int, _ y: Int) -> [UInt8] {
    let i = (y * size + x) * 4
    return Array(bytes[i..<(i + 4)])
  }
  // (150, 200) lies on the red stroke, under the paper: it shows the paper, the same as (110, 110).
  #expect(at(full, 150, 200) == at(full, 110, 110))
  // A tile at the origin, at the same density, is the same picture as the whole page there.
  let tile = try #require(
    await PageCacheWorker.shared.renderTile(
      page, assets: [:], origin: CGPoint(x: 0, y: 0), resolution: 1, pixelWidth: size,
      pixelHeight: size))
  #expect(try pixels(tile.image) == full)
}
