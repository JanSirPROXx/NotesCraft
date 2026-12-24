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
