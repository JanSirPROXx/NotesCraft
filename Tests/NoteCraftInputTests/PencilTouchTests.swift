import NoteCraftCore
import Testing
import UIKit

@testable import NoteCraft

// A touch of Pencil that the test makes up. The simulator only knows fingers.
final class PenTouch: UITouch {
  var place: CGPoint
  var time: TimeInterval
  var now: UITouch.Phase = .began
  var target: UIView?
  var kind = UITouch.TouchType.pencil
  init(_ place: CGPoint, at time: TimeInterval, on target: UIView? = nil) {
    self.place = place
    self.time = time
    self.target = target
    super.init()
  }
  override var type: UITouch.TouchType { kind }
  override var phase: UITouch.Phase { now }
  override var timestamp: TimeInterval { time }
  override var view: UIView? { target }
  override var window: UIWindow? { target?.window }
  override var force: CGFloat { 0 }
  override var maximumPossibleForce: CGFloat { 4 }
  override var altitudeAngle: CGFloat { .pi / 3 }
  override var estimatedPropertiesExpectingUpdates: UITouch.Properties { [] }
  override var estimationUpdateIndex: NSNumber? { nil }
  override func location(in view: UIView?) -> CGPoint {
    guard let view, let window = target?.window else { return place }
    return view.convert(place, from: window)
  }
  override func preciseLocation(in view: UIView?) -> CGPoint { location(in: view) }
}

@MainActor private final class Paper {
  let window = UIWindow(frame: UIScreen.main.bounds)
  let canvas = DrawingView(frame: CGRect(x: 0, y: 0, width: 595, height: 842))
  var strokes: [Stroke] = []
  private var clock = 100.0

  init(tool: InkTool = .pen) {
    canvas.configuration = CanvasConfiguration(
      page: Page(), assets: [:], tool: tool, color: .ink, width: 3, style: .ballpoint,
      pencilOnly: true, selection: [], onStroke: { [unowned self] in strokes.append($0) },
      onGesture: { _ in }, onTap: { _ in }, holdToShape: false)
    let host = UIViewController()
    window.rootViewController = host
    window.isHidden = false
    host.view.addSubview(canvas)
  }
  func down(_ x: Double, _ y: Double) -> PenTouch {
    let touch = PenTouch(CGPoint(x: x, y: y), at: clock, on: canvas)
    canvas.touchesBegan([touch], with: nil)
    return touch
  }
  func move(_ touch: PenTouch, _ x: Double, _ y: Double) {
    clock += 1.0 / 240
    touch.place = CGPoint(x: x, y: y)
    touch.time = clock
    touch.now = .moved
    canvas.touchesMoved([touch], with: nil)
  }
  func up(_ touch: PenTouch) {
    clock += 1.0 / 240
    touch.time = clock
    touch.now = .ended
    canvas.touchesEnded([touch], with: nil)
  }
  func takeAway(_ touch: PenTouch) {
    touch.now = .cancelled
    canvas.touchesCancelled([touch], with: nil)
  }
}

@MainActor @Suite(.serialized) struct PencilTouchTests {
  @Test func everyQuickStrokeArrives() {
    let paper = Paper()
    for i in 0..<200 {
      let x = 40 + Double(i % 20) * 24
      let y = 60 + Double(i / 20) * 40
      let touch = paper.down(x, y)
      paper.move(touch, x + 6, y + 9)
      paper.up(touch)
    }
    #expect(paper.strokes.count == 200)
  }

  @Test func aTapLeavesADot() throws {
    let paper = Paper()
    let touch = paper.down(100, 100)
    paper.up(touch)
    let dot = try #require(paper.strokes.first)
    #expect(paper.strokes.count == 1)
    #expect(dot.samples.allSatisfy { $0.point.distance(to: Point(100, 100)) < 0.5 })
  }

  @Test func aStrokeTheSystemTakesAwayStaysOnThePaper() {
    let paper = Paper()
    let touch = paper.down(100, 100)
    for i in 1...20 { paper.move(touch, 100 + Double(i) * 4, 100) }
    paper.takeAway(touch)
    #expect(paper.strokes.count == 1)
    // And the next one starts clean.
    let next = paper.down(300, 300)
    paper.move(next, 320, 300)
    paper.up(next)
    #expect(paper.strokes.count == 2)
    #expect(paper.strokes.last?.samples.first?.point == Point(300, 300))
  }

  @Test func aStrokeThatBeginsBeforeTheLastOneEndedLosesNeither() {
    let paper = Paper()
    let first = paper.down(100, 100)
    paper.move(first, 130, 110)
    let second = paper.down(200, 200)
    // The late end of the first stroke arrives in the middle of the second.
    paper.up(first)
    paper.move(second, 240, 220)
    paper.up(second)
    #expect(paper.strokes.count == 2)
    #expect(paper.strokes.last?.samples.last?.point.x ?? 0 > 230)
  }

  @Test func aLassoThatIsTakenAwaySelectsNothing() {
    let paper = Paper(tool: .lasso)
    var selected = false
    paper.canvas.configuration?.onGesture = { _ in selected = true }
    let touch = paper.down(100, 100)
    paper.move(touch, 200, 200)
    paper.takeAway(touch)
    #expect(!selected)
  }

  @Test func aStrokeSurvivesThePageLeavingTheScreen() async throws {
    let paper = Paper()
    let touch = paper.down(100, 100)
    for i in 1...10 { paper.move(touch, 100 + Double(i) * 4, 120) }
    paper.canvas.removeFromSuperview()
    try await Task.sleep(for: .milliseconds(50))
    #expect(paper.strokes.count == 1)
  }

  @Test func whilePencilWritesNoRecognizerMayBegin() {
    let paper = Paper()
    let swipe = UIPanGestureRecognizer()
    paper.window.addGestureRecognizer(swipe)
    #expect(paper.canvas.gestureRecognizerShouldBegin(swipe))
    let touch = paper.down(100, 100)
    #expect(!paper.canvas.gestureRecognizerShouldBegin(swipe))
    paper.up(touch)
    #expect(paper.canvas.gestureRecognizerShouldBegin(swipe))
  }

  @Test func theCanvasNeverTakesHandwritingAsText() {
    let paper = Paper()
    let interaction = UIScribbleInteraction(delegate: paper.canvas)
    #expect(!paper.canvas.scribbleInteraction(interaction, shouldBeginAt: CGPoint(x: 50, y: 50)))
  }
}
