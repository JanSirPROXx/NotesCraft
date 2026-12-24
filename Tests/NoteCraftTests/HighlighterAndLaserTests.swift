import CoreGraphics
import Foundation
import NoteCraftCore
import Testing

@testable import NoteCraft

// The highlighter is steadied like the pen, and a stroke that crosses itself is one stroke: the
// overlap is not darker, because the whole stroke is one path under one transparency layer.

@MainActor private func blankPicture(of page: Page) -> (Int, Int) -> (r: Int, g: Int, b: Int) {
  let width = 300
  let height = 200
  var bytes = [UInt8](repeating: 0, count: width * height * 4)
  bytes.withUnsafeMutableBytes { raw in
    let c = CGContext(
      data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.translateBy(x: 0, y: Double(height))
    c.scaleBy(x: 1, y: -1)
    PageRenderer.render(page, assets: [:], in: c)
  }
  return { x, y in
    let at = (y * width + x) * 4
    return (Int(bytes[at]), Int(bytes[at + 1]), Int(bytes[at + 2]))
  }
}

@MainActor @Test func aHighlighterStrokeThatCrossesItselfIsNotDarkerWhereItDoes() {
  let samples = [Point(40, 100), Point(160, 100), Point(110, 100), Point(240, 100)]
    .map { Sample(point: $0) }
  var page = Page(paper: Paper(size: .a4, pattern: .blank))
  page.strokes = [
    Stroke(
      samples: samples, color: InkColor(red: 0, green: 0, blue: 1), width: 20, tool: .highlighter)
  ]
  let picture = blankPicture(of: page)
  let once = picture(70, 100)
  let twice = picture(130, 100)
  #expect(once == twice, "one pass \(once), crossing \(twice)")
}

@Test func theHighlighterPathStartsAndEndsWhereThePenLiftedAndBendsBetween() {
  let points = [Point(0, 0), Point(10, 10), Point(20, 0), Point(30, 10)]
  let path = PageRenderer.smoothedPath(points)
  var elements: [CGPoint] = []
  path.applyWithBlock { element in
    elements.append(element.pointee.points[0])
  }
  #expect(elements.first == CGPoint(x: 0, y: 0))
  #expect(elements.contains(CGPoint(x: 30, y: 10)))
  // Midpoints between the samples are on the path, so the line is not a polyline through them.
  #expect(elements.contains(CGPoint(x: 5, y: 5)))
}

@Test func onlyThePenAndTheHighlighterAreSteadied() {
  #expect(InkTool.pen.isSteadied)
  #expect(InkTool.highlighter.isSteadied)
  #expect(!InkTool.laser.isSteadied)
  #expect(!InkTool.eraser.isSteadied)
}

@Test func aBarSavedWithTheLaserPointerKeepsItAndOlderBarsStillOpen() {
  let layout = ToolbarLayout(storedOrder: "laser,pen", storedHidden: "laser")
  #expect(layout.order.first == .laser)
  #expect(layout.hidden == [.laser])
  let older = ToolbarLayout(storedOrder: "pen,eraser,flubber", storedHidden: "")
  #expect(older.order.contains(.laser), "a tool missing from the saved bar is added at the end")
}
