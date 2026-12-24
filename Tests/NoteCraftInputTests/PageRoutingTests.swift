import NoteCraftCore
import SwiftUI
import Testing
import UIKit

@testable import NoteCraft

// Pencil that comes down on a page the notebook has not built yet.
@MainActor @Suite(.serialized) struct PageRoutingTests {
  @MainActor private final class Book {
    let window = UIWindow(frame: UIScreen.main.bounds)
    let controller = NotebookDocumentController()
    var pages = (0..<30).map { _ in Page() }
    var strokes: [Int: Int] = [:]

    func show(page: Int = 0) {
      window.rootViewController = controller
      window.isHidden = false
      controller.update(
        NotebookDocumentView(
          ids: pages.map(\.id), sizes: pages.map { _ in Point(600, 150) }, axis: .vertical, infinite: false,
          selectedIndex: page, trailingIndex: nil, canPull: false, onCurrentPage: { _ in },
          onZoom: { _ in }, onPull: { _ in }, onAppend: {}, onTrailingReached: {},
          content: { index, size in
            AnyView(NativeCanvas(configuration: self.canvas(index)).frame(width: size.width, height: size.height))
          },
          state: { index, size in
            PageViewState(
              canvas: self.canvas(index),
              overlays: .init(
                index: index, width: size.width, viewScale: 1, interactive: true, infinite: false,
                active: index == 0, documentZoom: 1, canPaste: false, popoverOpen: false))
          }))
      window.layoutIfNeeded()
      guard page == 0 else { return }
      // A jump of many pages, as after a fast scroll: only one of them is built at a time.
      scroll(in: controller.view)?.contentOffset.y = 1500
    }
    var offset: CGFloat { scroll(in: controller.view)?.contentOffset.y ?? -1 }
    private func scroll(in view: UIView) -> UIScrollView? {
      view as? UIScrollView ?? view.subviews.lazy.compactMap { self.scroll(in: $0) }.first
    }
    private func canvas(_ index: Int) -> CanvasConfiguration {
      CanvasConfiguration(
        page: pages[index], assets: [:], tool: .pen, color: .ink, width: 3, style: .ballpoint,
        pencilOnly: true, selection: [], onStroke: { _ in self.strokes[index, default: 0] += 1 },
        onGesture: { _ in }, onTap: { _ in }, holdToShape: false)
    }
    var observer: TouchObserver? {
      controller.view.gestureRecognizers?.lazy.compactMap { $0 as? TouchObserver }.first
    }
    // A place on the window whose view is no canvas although it lies on a page.
    func blankSheet() -> (CGPoint, UIView)? {
      for y in stride(from: window.bounds.maxY - 30, to: 0, by: -20) {
        let p = CGPoint(x: window.bounds.midX, y: y)
        guard let hit = window.hitTest(p, with: nil), !(hit is UIScrollView) else { continue }
        var view: UIView? = hit
        while let current = view, !(current is DrawingView) { view = current.superview }
        // Not the surface between the pages, which is all the scroll view holds.
        if view == nil, !(hit.superview is UIScrollView), hit.bounds.height > 60 { return (p, hit) }
      }
      return nil
    }
  }

  // It opened on the page after it: the place was measured on the page before.
  @Test func aNotebookOpensOnThePageItWasLeftOn() {
    let book = Book()
    book.show(page: 12)
    let layout = NotebookLayout(
      pageSizes: book.pages.map { _ in Point(600, 150) },
      viewport: Point(book.controller.view.bounds.width, book.controller.view.bounds.height),
      axis: .vertical, infinite: false, zoom: 1)
    #expect(abs(book.offset - layout.offset(toShow: 12)) < 1)
  }

  @Test func aStrokeOnAPageThatIsNotBuiltYetIsWrittenOnIt() throws {
    let book = Book()
    book.show()
    let (place, sheet) = try #require(book.blankSheet(), "the second page is still a blank sheet")
    let observer = try #require(book.observer)
    let before = InkLog.shared.tally
    let touch = PenTouch(place, at: 100, on: sheet)
    observer.touchesBegan([touch], with: UIEvent())
    for i in 1...10 {
      touch.place.x += 5
      touch.time = 100 + Double(i) / 240
      touch.now = .moved
      observer.touchesMoved([touch], with: UIEvent())
    }
    #expect(sheet.window != nil, "UIKit gives up a touch whose view is gone")
    touch.now = .ended
    observer.touchesEnded([touch], with: UIEvent())
    #expect(book.strokes.values.reduce(0, +) == 1)
    #expect(book.strokes[0] == nil, "it belongs to the page it was written on")
    #expect(InkLog.shared.tally.rerouted == before.rerouted + 1)
    #expect(InkLog.shared.tally.unexplained == before.unexplained)
    #expect(sheet.window == nil)
  }
}
