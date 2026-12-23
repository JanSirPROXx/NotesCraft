import NoteCraftCore
import Testing
import UIKit

@testable import NoteCraft

// Writing on a page whose tiles are still being drawn, which is any full page right after a scroll or
// a pinch.
@MainActor @Suite(.serialized) struct PageTileInkTests {
  @MainActor private final class Sheet {
    let window = UIWindow(frame: UIScreen.main.bounds)
    let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 595, height: 842))
    let tiles = PageTileView(frame: CGRect(x: 0, y: 0, width: 595, height: 842))
    var page = Page()
    init(heavy: Bool) {
      tiles.content = { [unowned self] in .init(page: page, assets: [:]) }
      tiles.drawsOnScreenAtOnce = { !heavy }
      let host = UIViewController()
      window.rootViewController = host
      window.isHidden = false
      scroll.contentSize = tiles.frame.size
      host.view.addSubview(scroll)
      scroll.addSubview(tiles)
    }
    func show(density: CGFloat = 2) {
      tiles.configure(pageSize: CGSize(width: 595, height: 842), density: density)
      tiles.layoutIfNeeded()
    }
    func write(_ x: Double, _ y: Double) {
      let samples = (0...10).map { Sample(point: Point(x + Double($0) * 4, y)) }
      let stroke = Stroke(samples: samples, color: .ink, width: 6)
      page.strokes.append(stroke)
      tiles.append(stroke)
      tiles.layoutIfNeeded()
    }
    // Whether there is ink at a point of the page, as the layers show it.
    func hasInk(_ x: Double, _ y: Double) -> Bool {
      var pixel = [UInt8](repeating: 0, count: 4)
      let c = CGContext(
        data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
      c.translateBy(x: -x, y: -y)
      tiles.layer.render(in: c)
      return pixel[3] > 128 && Int(pixel[0]) + Int(pixel[1]) + Int(pixel[2]) < 380
    }
  }

  private func settle(_ sheet: Sheet) async throws {
    for _ in 0..<200 where !sheet.tiles.isCurrent { try await Task.sleep(for: .milliseconds(10)) }
  }

  @Test func inkIsSeenAtOnceWhileThePageIsStillBeingDrawn() async throws {
    let sheet = Sheet(heavy: true)
    sheet.show()
    #expect(!sheet.tiles.isCurrent)
    sheet.write(100, 200)
    #expect(sheet.hasInk(120, 200), "the stroke must not wait for its page")
    try await settle(sheet)
    #expect(sheet.tiles.isCurrent)
    #expect(sheet.hasInk(120, 200))
  }

  @Test func writingWithoutAPauseDoesNotKeepThePageFromArriving() async throws {
    let sheet = Sheet(heavy: true)
    // A page that takes a while to draw.
    for row in 0..<60 {
      for column in 0..<40 {
        let x = 20 + Double(column) * 14
        let y = 300 + Double(row) * 8
        let samples = (0...8).map { Sample(point: Point(x + Double($0), y + Double($0 % 3))) }
        sheet.page.strokes.append(Stroke(samples: samples, color: .ink, width: 1))
      }
    }
    sheet.show(density: 4)
    var arrived = false
    for i in 0..<60 where !arrived {
      sheet.write(60 + Double(i % 8) * 50, 40 + Double(i / 8) * 20)
      try await Task.sleep(for: .milliseconds(25))
      arrived = sheet.tiles.isCurrent
    }
    #expect(arrived, "a new stroke must not start the drawing of the page over")
    for i in 0..<8 where i < sheet.page.strokes.count - 2400 {
      #expect(sheet.hasInk(60 + Double(i) * 50 + 20, 40), "stroke \(i)")
    }
  }

  @Test func undoWhileThePageIsBeingDrawnTakesTheInkAway() async throws {
    let sheet = Sheet(heavy: true)
    sheet.show()
    sheet.write(100, 200)
    let undone = sheet.page.strokes.removeLast()
    let box = undone.bounds
    sheet.tiles.invalidate(
      inPageRect: CGRect(x: box.x - 8, y: box.y - 8, width: box.width + 16, height: box.height + 16))
    sheet.tiles.layoutIfNeeded()
    #expect(!sheet.hasInk(120, 200))
    try await settle(sheet)
    #expect(!sheet.hasInk(120, 200))
  }
}
