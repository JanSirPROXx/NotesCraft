import Foundation
import NoteCraftCore
import Testing

@testable import NoteCraft

// The notebook view leaves a page alone when its configuration is the same as the one it was drawn
// with. A property that `sameState` does not compare would leave pages showing an old state, so
// these tests fail as soon as one is added without being compared.

@MainActor private func configuration() -> CanvasConfiguration {
  CanvasConfiguration(
    page: Page(), assets: [:], tool: .pen, color: .ink, width: 2, style: .ballpoint,
    pencilOnly: false, selection: [], onStroke: { _ in }, onGesture: { _ in }, onTap: { _ in })
}

@MainActor @Test func everyPropertyOfTheCanvasConfigurationIsListedAsCompared() {
  let names = Set(Mirror(reflecting: configuration()).children.compactMap(\.label))
  #expect(
    names == CanvasConfiguration.comparedProperties,
    "not listed: \(names.subtracting(CanvasConfiguration.comparedProperties).sorted()), listed but gone: \(CanvasConfiguration.comparedProperties.subtracting(names).sorted())"
  )
}

@MainActor @Test func aChangeOfAnyComparedPropertyMakesThePageDrawAgain() {
  let base = configuration()
  #expect(base.sameState(as: base))
  var fresh = configuration()
  fresh.page = base.page
  #expect(base.sameState(as: fresh), "fresh callbacks made from the same state change nothing")
  let changes: [(String, (inout CanvasConfiguration) -> Void)] = [
    ("page", { $0.page.strokes.append(Stroke(samples: [Sample(point: Point(1, 1))])) }),
    ("assets", { $0.assets["a.png"] = Data([1]) }),
    ("tool", { $0.tool = .eraser }),
    ("color", { $0.color = .red }),
    ("width", { $0.width = 3 }),
    ("style", { $0.style = .fountain }),
    ("pencilOnly", { $0.pencilOnly = true }),
    ("selection", { $0.selection = [UUID()] }),
    ("viewport", { $0.viewport = ViewTransform(scale: 2, offset: Point(0, 0)) }),
    ("horizontalPages", { $0.horizontalPages = true }),
    ("holdToShape", { $0.holdToShape = false }),
    ("scribblePreview", { $0.scribblePreview = true }),
    ("gpuInk", { $0.gpuInk = false }),
    ("eraserMode", { $0.eraserMode = .precision }),
    ("highlighterOnly", { $0.highlighterOnly = true }),
    ("searchHighlights", { $0.searchHighlights = [Rect(x: 0, y: 0, width: 1, height: 1)] }),
    ("tip", { $0.tip = PenTip(sharpness: 0.9) }),
    ("stabilization", { $0.stabilization = 0.5 }),
    ("shapePreset", { $0.shapePreset = ShapeChoice(kind: .rectangle, equalSides: true) }),
    ("fillShapes", { $0.fillShapes = true }),
    ("shapeFillOpacity", { $0.shapeFillOpacity = 0.7 }),
    ("snapShapes", { $0.snapShapes = false }),
    ("straightHighlight", { $0.straightHighlight = true }),
    ("calculator", { $0.calculator = true }),
    ("tapePattern", { $0.tapePattern = .dots }),
    ("straightTape", { $0.straightTape = false }),
    ("laserColor", { $0.laserColor = .blue }),
    ("onViewportChange", { $0.onViewportChange = { _ in } }),
    ("onTranslateSelection", { $0.onTranslateSelection = { _ in } }),
    ("onTransformSelection", { $0.onTransformSelection = { _ in } }),
    ("onSelectionMenu", { $0.onSelectionMenu = { _ in } }),
    ("onLongPress", { $0.onLongPress = { _ in true } }),
    ("onLoopHold", { $0.onLoopHold = { _ in true } }),
    ("onSelectObject", { $0.onSelectObject = { _ in } }),
    ("onTouchDown", { $0.onTouchDown = {} }),
    ("onPencilDetected", { $0.onPencilDetected = {} }),
    ("onPencilAction", { $0.onPencilAction = { _ in } }),
    ("onAppendPage", { $0.onAppendPage = {} }),
    ("onPagePull", { $0.onPagePull = { _ in } }),
    ("onScrollActivity", { $0.onScrollActivity = {} }),
  ]
  for (name, change) in changes {
    var other = base
    change(&other)
    #expect(!base.sameState(as: other), "\(name) changed, the page has to be drawn again")
  }
  // An activity can only be made from what the calculator pen gathered; the list is compared like
  // the other lists.
  let exercised = Set(changes.map(\.0)).union(["onStroke", "onGesture", "onTap", "calculatorActivities"])
  #expect(exercised == CanvasConfiguration.comparedProperties, "every compared property is tried")
}

@MainActor @Test func aPageWithAnOpenPopoverIsAlwaysDrawnAgain() {
  let overlays = PageViewState.Overlays(
    index: 0, width: 600, viewScale: 1, interactive: true, infinite: false, active: true,
    documentZoom: 1, pasteSpot: nil, canPaste: false, inlineText: nil, popoverOpen: false)
  let closed = PageViewState(canvas: configuration(), overlays: overlays)
  #expect(closed.isSame(as: closed))
  var open = closed
  open.overlays.popoverOpen = true
  #expect(!open.isSame(as: open), "its popover shows state the page does not list")
  var moved = closed
  moved.overlays.index = 1
  #expect(!moved.isSame(as: closed), "callbacks made for another index act on another page")
}
