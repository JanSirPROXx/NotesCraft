import NoteCraftCore
import SwiftUI

@MainActor struct CanvasConfiguration {
  var page: Page
  var assets: [String: Data]
  var tool: InkTool
  var color: InkColor
  var width: Double
  var style: PenStyle
  var pencilOnly: Bool
  var selection: Set<UUID>
  var onStroke: (Stroke) -> Void
  var onGesture: ([Point]) -> Void
  var onTap: (Point) -> Void
  var viewport: ViewTransform? = nil
  var onViewportChange: ((ViewTransform) -> Void)? = nil
  var onTranslateSelection: ((Point) -> Void)? = nil
  var onTransformSelection: ((SelectionTransform) -> Void)? = nil
  var onSelectionMenu: (() -> Void)? = nil
  // A long finger press on empty paper (document point), e.g. to offer "Paste" there.
  // True when the owner showed something for the hold (the paste bar); only then does a finger that
  // was inking give up its stroke.
  var onLongPress: ((Point) -> Bool)? = nil
  // The pen was held still where it came down (document point). True when that was a press on a
  // loop that has just become a selection, so the touch must not leave a dot behind.
  var onLoopHold: ((Point) -> Bool)? = nil
  // With the text tool, a touch came down on a text box that was not selected: select it.
  var onSelectObject: ((UUID) -> Void)? = nil
  var onTouchDown: (() -> Void)? = nil
  var onPencilDetected: (() -> Void)? = nil
  var onPencilAction: ((PencilAction) -> Void)? = nil
  var onAppendPage: (() -> Void)? = nil
  var onPagePull: ((Double) -> Void)? = nil
  var horizontalPages = false
  var onScrollActivity: (() -> Void)? = nil
  var holdToShape = true
  // Marks the ink a scribble would take away while it is still being drawn.
  var scribblePreview = false
  // Draws the live pen stroke on the GPU (iOS); off falls back to CoreGraphics.
  var gpuInk = true
  var eraserMode: EraserMode = .stroke
  var highlighterOnly = false
  var searchHighlights: [Rect] = []
  var tip: PenTip = .standard
  var stabilization = 0.0
  // With the shapes tool: the shape inserted by tapping or dragging; nil keeps freehand recognition.
  var shapePreset: ShapeChoice? = nil
  var fillShapes = false
  var shapeFillOpacity = 0.2
  var snapShapes = true
  var straightHighlight = false
  // The pen is the calculator pen: ordinary pen ink, marked so a calculation is read from it alone.
  var calculator = false
  // Calculations being worked out on this page: they light up and show waiting dots.
  var calculatorActivities: [CalculatorActivity] = []
  // With the tape tool: the pattern of a new strip, and whether a drag lays it straight.
  var tapePattern: TapePattern = .stripes
  var straightTape = true
  // The laser pointer's colour: a light on the paper, never stored.
  var laserColor = InkColor.red
}
extension CanvasConfiguration {
  // Drawing by hand runs along the ruler; a shape that is dragged open has no line to lay on it.
  var followsRuler: Bool { tool.isSteadied || (tool == .shapes && shapePreset == nil) }
  // Whether two configurations draw and behave alike: every value is equal and the same optional
  // callbacks are there. The callbacks themselves cannot be compared; the owner makes them from the
  // same state, which these values describe. The notebook view does not update a page whose
  // configuration is the same (a stroke on one page would otherwise redo every page on screen).
  func sameState(as other: CanvasConfiguration) -> Bool {
    page == other.page && DrawingView.sameAssets(assets, other.assets) && tool == other.tool
      && color == other.color && width == other.width && style == other.style
      && pencilOnly == other.pencilOnly && selection == other.selection
      && viewport == other.viewport && horizontalPages == other.horizontalPages
      && holdToShape == other.holdToShape && scribblePreview == other.scribblePreview
      && gpuInk == other.gpuInk && eraserMode == other.eraserMode
      && highlighterOnly == other.highlighterOnly && searchHighlights == other.searchHighlights
      && tip == other.tip && stabilization == other.stabilization && shapePreset == other.shapePreset
      && fillShapes == other.fillShapes && shapeFillOpacity == other.shapeFillOpacity
      && snapShapes == other.snapShapes
      && straightHighlight == other.straightHighlight
      && calculator == other.calculator && calculatorActivities == other.calculatorActivities
      && tapePattern == other.tapePattern && straightTape == other.straightTape
      && laserColor == other.laserColor && callbacks == other.callbacks
  }
  // Which optional callbacks are set.
  private var callbacks: [Bool] {
    [
      onViewportChange != nil, onTranslateSelection != nil, onTransformSelection != nil,
      onSelectionMenu != nil, onLongPress != nil, onLoopHold != nil, onSelectObject != nil,
      onTouchDown != nil, onPencilDetected != nil, onPencilAction != nil, onAppendPage != nil,
      onPagePull != nil, onScrollActivity != nil,
    ]
  }
  // Every stored property, for the test that keeps `sameState` complete: a new property has to be
  // compared there and listed here.
  static let comparedProperties: Set<String> = [
    "page", "assets", "tool", "color", "width", "style", "pencilOnly", "selection", "viewport",
    "horizontalPages", "holdToShape", "scribblePreview", "gpuInk", "eraserMode", "highlighterOnly",
    "searchHighlights", "tip", "stabilization", "shapePreset", "fillShapes", "shapeFillOpacity", "snapShapes",
    "straightHighlight", "calculator", "calculatorActivities",
    "tapePattern", "straightTape", "laserColor", "onViewportChange", "onTranslateSelection",
    "onTransformSelection", "onSelectionMenu", "onLongPress", "onLoopHold", "onSelectObject",
    "onTouchDown", "onPencilDetected", "onPencilAction", "onAppendPage", "onPagePull",
    "onScrollActivity",
    // Always set, so there is nothing to compare.
    "onStroke", "onGesture", "onTap",
  ]
  // What the canvas tells accessibility and UI tests; the calculations are named only when there are some.
  static func accessibilitySummary(of page: Page) -> String {
    // Asked for every page on screen at every update: one pass, nothing copied.
    let answers = page.texts.reduce(0) { $0 + ($1.calculation != nil ? 1 : 0) }
    var tapes = 0
    var covered = 0
    for stroke in page.strokes where stroke.isTape {
      tapes += 1
      if stroke.isCover { covered += 1 }
    }
    return "\(page.strokes.count - tapes) strokes"
      + (answers > 0 ? ", \(answers) calculations" : "")
      + (tapes == 0 ? "" : ", \(tapes) tapes, \(covered) covered")
  }
  var accessibilitySummary: String { Self.accessibilitySummary(of: page) }
  // Pens whose width follows the pen through a model; nil for the others.
  var widthModel: WidthModel? { tool == .pen ? WidthModel(style: style, tip: tip) : nil }
  // The strip of tape a drag along `samples` lays down, as it is previewed and as it is committed.
  func tapeStrip(along samples: [Sample]) -> Stroke? {
    Stroke.tape(
      along: samples.map(\.point), color: color, width: width, pattern: tapePattern,
      straight: straightTape)
  }
}
// What a Pencil double tap or squeeze should do, as chosen in Settings > Apple Pencil.
enum PencilAction {
  case switchEraser, switchPrevious, showPalette
}
#if os(macOS)
  struct NativeCanvas: NSViewRepresentable {
    var configuration: CanvasConfiguration
    func makeNSView(context: Context) -> DrawingView { DrawingView() }
    func updateNSView(_ view: DrawingView, context: Context) {
      view.configuration = configuration
      view.setAccessibilityElement(true)
      view.setAccessibilityLabel("Drawing canvas")
      view.setAccessibilityIdentifier("drawingCanvas")
      view.setAccessibilityValue(configuration.accessibilitySummary)
    }
  }
  @MainActor final class DrawingView: NSView {
    var configuration: CanvasConfiguration? {
      didSet {
        _ = updatePageCache(from: oldValue, to: configuration)
        if Self.affectsPixels(oldValue, configuration) { needsDisplay = true }
      }
    }
    // Dropping the cache also retires any background rebuild still in flight, and keeps the
    // dropped layer to show until the new one is ready.
    var cachedPage: CGLayer? {
      didSet {
        guard cachedPage == nil else { return }
        input.cacheGeneration += 1
        if let oldValue { input.staleCache = oldValue }
      }
    }
    var cachedResolution = 0.0
    var cachedViewport: ViewTransform?
    let input = CanvasInputState()
    var samples: [Sample] = []
    var predictedSamples: [Sample] = []
    // The live stroke is drawn straight into the view on macOS.
    var drawsInkInOverlay: Bool { false }
    var drawsInkOnGPU: Bool { false }
    func clearGPUInk() {}
    func metalInkClearNow() {}
    func invalidateOverlay(_ rect: CGRect? = nil) {}
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
      guard let c = NSGraphicsContext.current?.cgContext, let configuration else { return }
      paint(configuration, c, dirty: dirtyRect)
    }
    override func mouseDown(with event: NSEvent) {
      window?.makeFirstResponder(self)
      resetInput()
      append(event)
      needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
      append(event)
      invalidateInk()
    }
    override func mouseUp(with event: NSEvent) {
      append(event)
      finish()
      needsDisplay = true
    }
    private var pullDistance = 0.0
    private var pullStarted: TimeInterval?
    private var pullTriggered = false
    override func scrollWheel(with event: NSEvent) {
      if configuration?.onAppendPage != nil, let scroll = enclosingScrollView,
        let content = scroll.documentView
      {
        if event.phase == .began {
          pullDistance = 0
          pullStarted = nil
          pullTriggered = false
        }
        let horizontal = configuration?.horizontalPages == true
        let bottom =
          horizontal
          ? scroll.contentView.bounds.maxX >= content.bounds.maxX - 2
          : scroll.contentView.bounds.maxY >= content.bounds.maxY - 2
        let delta = horizontal ? event.scrollingDeltaX : event.scrollingDeltaY
        if bottom && delta < 0 && !pullTriggered && event.momentumPhase.isEmpty {
          pullDistance -= delta
          let now = ProcessInfo.processInfo.systemUptime
          if pullStarted == nil { pullStarted = now }
          let progress = min(1, min(pullDistance / 100, (now - (pullStarted ?? now)) / 0.45))
          configuration?.onPagePull?(progress)
          if progress >= 1 {
            pullTriggered = true
            configuration?.onAppendPage?()
          }
        } else if !bottom || delta > 0 {
          pullDistance = 0
          pullStarted = nil
          configuration?.onPagePull?(0)
        }
        if event.phase == .ended || event.phase == .cancelled { configuration?.onPagePull?(0) }
      }
      guard var viewport = configuration?.viewport else {
        super.scrollWheel(with: event)
        return
      }
      viewport.offset.x += event.scrollingDeltaX
      viewport.offset.y += event.scrollingDeltaY
      configuration?.onViewportChange?(viewport)
    }
    override func magnify(with event: NSEvent) {
      guard let viewport = configuration?.viewport else {
        super.magnify(with: event)
        return
      }
      let p = convert(event.locationInWindow, from: nil)
      let anchor = Point(p.x, p.y)
      let world = viewport.documentPoint(anchor)
      let scale = min(12, max(0.1, viewport.scale * (1 + event.magnification)))
      configuration?.onViewportChange?(
        ViewTransform(
          scale: scale, offset: Point(anchor.x - world.x * scale, anchor.y - world.y * scale)))
    }
    func append(_ event: NSEvent) {
      guard let configuration else { return }
      let p = convert(event.locationInWindow, from: nil)
      let scale = bounds.width / configuration.page.dimensions.x
      accept(
        Sample(
          point: configuration.viewport?.documentPoint(Point(p.x, p.y))
            ?? Point(p.x / scale, p.y / scale),
          pressure: event.pressure > 0 ? Double(event.pressure) : 1),
        time: event.timestamp, allowsShapeMove: true)
    }
    var screenPointsPerViewPoint: Double { 1 }
  }
#else
  // The pixel densities a canvas is drawn at, which the document view works out from the zoom.
  // The page itself is drawn in tiles at the full density it is seen at. The views as large as the
  // page that go on top of it (the ink being written, the selection) have a backing store that
  // grows with the square of the zoom, far past what is needed, so their density is capped.
  struct CanvasDensity: Equatable {
    var overlay: CGFloat
    var tiles: CGFloat
  }
  private struct CanvasDensityKey: EnvironmentKey {
    static let defaultValue: CanvasDensity? = nil
  }
  extension EnvironmentValues {
    var canvasDensity: CanvasDensity? {
      get { self[CanvasDensityKey.self] }
      set { self[CanvasDensityKey.self] = newValue }
    }
  }
  struct NativeCanvas: UIViewRepresentable {
    var configuration: CanvasConfiguration
    func makeUIView(context: Context) -> DrawingView {
      let view = DrawingView()
      view.isMultipleTouchEnabled = true
      view.backgroundColor = .white
      view.isOpaque = true
      view.clearsContextBeforeDrawing = false
      // Opaque and never drawn shows black. After the app returns from the background the view
      // can be laid out at a new size without UIKit asking for a redraw, so ask for it always.
      view.contentMode = .redraw
      view.contentScaleFactor = UIScreen.main.scale
      let pencil = UIPencilInteraction()
      pencil.delegate = view
      view.addInteraction(pencil)
      // iPadOS turns handwriting into text wherever Pencil writes near a text field, and holds back
      // or takes quick strokes to find out whether they are for it. On paper every stroke is ink.
      view.addInteraction(UIScribbleInteraction(delegate: view))
      view.addGestureRecognizer(
        UIHoverGestureRecognizer(target: view, action: #selector(DrawingView.hover(_:))))
      return view
    }
    func updateUIView(_ view: DrawingView, context: Context) {
      view.configuration = configuration
      if let density = context.environment.canvasDensity {
        view.setTiling(density: density.tiles, overlayScale: density.overlay)
      }
      view.isAccessibilityElement = true
      view.accessibilityLabel = "Drawing canvas"
      view.accessibilityIdentifier = "drawingCanvas"
      view.accessibilityValue = configuration.accessibilitySummary
      view.accessibilityTraits = .allowsDirectInteraction
      view.configureScrolling()
    }
  }
  @MainActor
  final class DrawingView: UIView, UIPencilInteractionDelegate, UIGestureRecognizerDelegate,
    UIScribbleInteractionDelegate
  {
    var configuration: CanvasConfiguration? {
      didSet {
        // A pen stroke that was only appended changes the pixels inside its own box: repainting
        // the whole page for it would re-blit the full cache after every stroke of a word.
        let appended = updatePageCache(from: oldValue, to: configuration)
        if Self.affectsPixels(oldValue, configuration, ignoringPage: appended != nil) {
          setNeedsDisplay()
        } else if let appended {
          setNeedsDisplay(appended)
        }
        #if os(iOS)
          if oldValue?.pencilOnly == true && configuration?.pencilOnly == false {
            pencilSeen = false
          }
          if oldValue?.calculatorActivities != configuration?.calculatorActivities {
            syncCalculatorEffects()
          }
          if let oldValue, let configuration {
            fadeToggledTape(from: oldValue.page, to: configuration.page)
          }
        #endif
      }
    }
    // Dropping the cache also retires any background rebuild still in flight, and keeps the
    // dropped layer to show until the new one is ready.
    var cachedPage: CGLayer? {
      didSet {
        guard cachedPage == nil else { return }
        input.cacheGeneration += 1
        if let oldValue { input.staleCache = oldValue }
      }
    }
    var cachedResolution = 0.0
    var cachedViewport: ViewTransform?
    let input = CanvasInputState()
    var samples: [Sample] = []
    var predictedSamples: [Sample] = []
    override func draw(_ rect: CGRect) {
      // A page in tiles is drawn by its tile views; this one only has to be there.
      guard !tiled, let c = UIGraphicsGetCurrentContext(), let configuration else { return }
      paint(configuration, c, dirty: rect)
    }
    // The page drawn in tiles (see `PageTileView`), under everything else, while this view paints
    // only what is not the page. Used where the page is shown by the document view.
    private(set) var tileView: PageTileView?
    // The density of the views above the tiles, and of the tiles themselves.
    private var overlayScale: CGFloat = UIScreen.main.scale
    private var tileDensity: CGFloat = UIScreen.main.scale
    // Turns tiling on, and sets the densities the page and the overlay views are drawn at.
    func setTiling(density: CGFloat, overlayScale scale: CGFloat) {
      guard let page = configuration?.page, configuration?.viewport == nil else { return }
      if tileView == nil {
        let tiles = PageTileView(frame: bounds)
        tiles.content = { [weak self] in self?.tileContent() }
        tiles.drawsOnScreenAtOnce = { [weak self] in
          guard let self, let configuration = self.configuration else { return true }
          return !self.isHeavy(configuration.page)
        }
        insertSubview(tiles, at: 0)
        tileView = tiles
        // The view itself has nothing to draw: one pixel per point and no redraws on resize.
        contentMode = .scaleToFill
        isOpaque = false
        super.contentScaleFactor = 1
        cachedPage = nil
        overlayScale = scale
        syncOverlayScale()
        setNeedsDisplay()
      } else if abs(overlayScale - scale) > 0.001 {
        overlayScale = scale
        syncOverlayScale()
        setNeedsDisplay()
      }
      tileDensity = density
      tileView?.configure(
        pageSize: CGSize(width: page.dimensions.x, height: page.dimensions.y), density: density)
    }
    private func syncOverlayScale() {
      let scale = tiled ? overlayScale : contentScaleFactor
      inkOverlay?.contentScaleFactor = scale
      calculatorEffects?.setLayerScale(scale)
      // On a page in tiles the GPU view is placed for each stroke (`placeGPUInkWindow`).
      if !tiled { metalInk?.contentScaleFactor = scale }
    }
    // On a page in tiles the GPU ink covers only the part of the page that is on screen, at the
    // density the page is seen at: a drawable as large as a page at 6x zoom would not fit in
    // memory, and one that is capped to fit is soft. The screen is the same size of bitmap at any
    // zoom. It is placed when a stroke starts and stays there until the next one: the page does
    // not scroll under a Pencil that is down.
    private func placeGPUInkWindow() {
      guard let metalInk else { return }
      guard tiled, let window = tileView?.visibleRect, !window.isNull, !window.isEmpty else {
        metalInk.frame = bounds
        metalInk.contentScaleFactor = tiled ? overlayScale : contentScaleFactor
        return
      }
      let density = tileDensity
      let origin = CGPoint(x: floor(window.minX * density) / density, y: floor(window.minY * density) / density)
      let size = CGSize(
        width: (window.maxX - origin.x) + 1 / density, height: (window.maxY - origin.y) + 1 / density)
      metalInk.frame = CGRect(origin: origin, size: size).intersection(bounds)
      metalInk.contentScaleFactor = density
    }
    // The page as the tiles should show it: without what is being moved, and with what the eraser
    // has taken away so far, both of which are drawn or left out by the views above.
    func tileContent() -> PageTileView.Content? {
      guard let configuration else { return nil }
      var page = configuration.page
      if configuration.tool == .eraser, !samples.isEmpty, let session = input.eraseSession {
        page.strokes = session.strokes
      }
      if input.moveStart != nil {
        page.strokes.removeAll { configuration.selection.contains($0.id) }
        page.images.removeAll { configuration.selection.contains($0.id) }
        page.texts.removeAll { configuration.selection.contains($0.id) }
      }
      return .init(page: page, assets: configuration.assets)
    }
    // A strip of tape that was peeled back or covered again does not jump: what the tiles showed
    // fades into what they show now. The tiles are only drawn again at the next layout, so right
    // after the page changed they still hold the old picture, which is copied into a layer of its
    // own above them. A page that is one bitmap (a whiteboard) changes at once.
    private func fadeToggledTape(from old: Page, to new: Page) {
      guard let tileView, window != nil, old.strokes.count == new.strokes.count else { return }
      var toggled: [Stroke] = []
      for (before, after) in zip(old.strokes, new.strokes)
      where after.isTape && before.id == after.id && before.tape?.revealed != after.tape?.revealed {
        toggled.append(after)
      }
      // Reveal all on a page full of tape is a change of the whole page, not a place to look at.
      guard !toggled.isEmpty, toggled.count <= 24 else { return }
      let scale = bounds.width / new.dimensions.x
      let format = UIGraphicsImageRendererFormat()
      format.scale = min(8, tileDensity)
      format.opaque = true
      for strip in toggled {
        let box = strip.bounds
        let rect = CGRect(
          x: box.x * scale, y: box.y * scale, width: box.width * scale, height: box.height * scale
        ).integral.intersection(bounds)
        guard rect.width > 0, rect.height > 0 else { continue }
        let picture = UIGraphicsImageRenderer(size: rect.size, format: format).image { context in
          context.cgContext.translateBy(x: -rect.minX, y: -rect.minY)
          tileView.layer.render(in: context.cgContext)
        }
        let ghost = CALayer()
        ghost.frame = rect
        ghost.contents = picture.cgImage
        ghost.zPosition = 1
        ghost.opacity = 0
        tileView.layer.addSublayer(ghost)
        CATransaction.begin()
        CATransaction.setCompletionBlock { ghost.removeFromSuperlayer() }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = 0.22
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ghost.add(fade, forKey: "fade")
        CATransaction.commit()
      }
    }
    override func setNeedsDisplay() {
      if tiled { inkOverlay?.setNeedsDisplay() } else { super.setNeedsDisplay() }
    }
    override func setNeedsDisplay(_ rect: CGRect) {
      if tiled { inkOverlay?.setNeedsDisplay(rect) } else { super.setNeedsDisplay(rect) }
    }
    // The stroke being written lives on its own transparent view. Each new sample then repaints
    // only a sliver of ink instead of re-blitting the cached page beneath it, and the compositor
    // blends the two on the GPU. The page view is only touched again when the pen lifts.
    private(set) var inkOverlay: InkOverlayView?
    private var calculatorEffects: CalculatorEffectsView?
    var drawsInkInOverlay: Bool { inkOverlay != nil }
    func syncCalculatorEffects() {
      guard let calculatorEffects, let configuration, bounds.width > 0 else { return }
      let zoom = configuration.viewport?.scale ?? bounds.width / configuration.page.dimensions.x
      calculatorEffects.apply(
        configuration.calculatorActivities, map: { [unowned self] in viewPoint($0) }, zoom: zoom)
    }
    private(set) var metalInk: MetalInkView?
    var drawsInkOnGPU: Bool { metalInk != nil && configuration?.gpuInk == true }
    override var contentScaleFactor: CGFloat {
      didSet { if !tiled { syncOverlayScale() } }
    }
    override func layoutSubviews() {
      super.layoutSubviews()
      tileView?.frame = bounds
      inkOverlay?.frame = bounds
      calculatorEffects?.frame = bounds
      if !tiled { metalInk?.frame = bounds }
    }
    private func installInkOverlay() {
      guard inkOverlay == nil else { return }
      let overlay = InkOverlayView(frame: bounds)
      overlay.owner = self
      overlay.isOpaque = false
      overlay.backgroundColor = .clear
      overlay.isUserInteractionEnabled = false
      overlay.clearsContextBeforeDrawing = true
      addSubview(overlay)
      inkOverlay = overlay
      let effects = CalculatorEffectsView(frame: bounds)
      addSubview(effects)
      calculatorEffects = effects
      // Above the overlay: the live stroke is the topmost thing on the page.
      if let gpu = MetalInkView.make(frame: bounds) {
        addSubview(gpu)
        metalInk = gpu
      }
      syncOverlayScale()
    }
    func invalidateOverlay(_ rect: CGRect? = nil) {
      guard let inkOverlay else { return }
      if let rect { inkOverlay.setNeedsDisplay(rect) } else { inkOverlay.setNeedsDisplay() }
    }
    // Draws what the pen laid down since the last frame. Samples arrive many times per frame; the
    // work is done once per display frame (and mid-frame while low-latency dispatch is on), and
    // only the new segments plus the unstable tail are handed to the GPU.
    func renderLiveInkIfNeeded() {
      guard input.gpuInkDirty, let metalInk, let configuration, configuration.gpuInk,
        configuration.tool == .pen, input.held == nil, input.moveStart == nil,
        input.resizeStart == nil, !samples.isEmpty, bounds.width > 0
      else { return }
      input.gpuInkDirty = false
      if !input.gpuWindowPlaced {
        input.gpuWindowPlaced = true
        placeGPUInkWindow()
      }
      let lost = metalInk.fitDrawable()
      if lost { input.bakedThrough = 0 }
      let pixelScale = metalInk.pixelScale
      let docScale = configuration.viewport?.scale ?? bounds.width / configuration.page.dimensions.x
      var offset = configuration.viewport?.offset ?? Point(0, 0)
      if tiled {
        // The drawable starts where the window starts.
        offset = Point(-Double(metalInk.frame.minX), -Double(metalInk.frame.minY))
      }
      let count = samples.count
      let pencil = configuration.style == .pencil
      let uniforms = InkUniforms(
        color: SIMD4(
          Float(configuration.color.red), Float(configuration.color.green),
          Float(configuration.color.blue), pencil ? Float(PageRenderer.pencilOpacity) : 1),
        offset: SIMD2(Float(offset.x * pixelScale), Float(offset.y * pixelScale)),
        viewport: SIMD2(Float(metalInk.surface.width), Float(metalInk.surface.height)),
        scale: Float(docScale * pixelScale), grain: pencil ? 1 : 0)
      let model = input.inkWidths.widths.count == count ? configuration.widthModel : nil
      let widths = model == nil ? nil : input.inkWidths.widths
      let plan = LiveInkPlan(
        count: count, bakedThrough: input.bakedThrough, firstPending: input.estimates.earliest)
      var bake: [InkCone] = []
      if !plan.bake.isEmpty {
        bake = InkTessellator.cones(
          samples, range: plan.bake, width: configuration.width,
          style: configuration.style, widths: widths, finish: false,
          pixelScale: docScale * pixelScale)
      }
      input.bakedThrough = plan.bakedThrough
      let tailSamples = Array(samples[plan.tailStart...]) + predictedSamples
      var tailWidths: [Double]?
      if let model {
        var state = input.inkWidths.state
        tailWidths =
          Array(input.inkWidths.widths[plan.tailStart...])
          + predictedSamples.map { model.advance(&state, sample: $0, base: configuration.width) }
      }
      var tail = InkTessellator.cones(
        tailSamples, range: plan.tailFirstSegment..<tailSamples.count,
        width: configuration.width, style: configuration.style, widths: tailWidths, finish: true,
        pixelScale: docScale * pixelScale)
      if count == 1, predictedSamples.isEmpty {
        tail = [InkTessellator.dot(at: samples[0], width: configuration.width)]
      }
      metalInk.draw(bake: bake, tail: tail, uniforms: uniforms, reset: lost)
    }
    func metalInkClearNow() { metalInk?.clear() }
    // The page cache gets the committed stroke on the next draw, so the GPU copy stays up a
    // moment (two frames of identical ink) and is only removed once nothing can show through.
    // A stroke that starts first takes over the surface at once.
    func clearGPUInk() {
      guard let metalInk, metalInk.surface.hasContent else { return }
      input.gpuInkDirty = false
      if samples.isEmpty {
        metalInk.clear()
        return
      }
      let generation = input.gpuClearGeneration
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
        guard let self, self.input.gpuClearGeneration == generation else { return }
        self.metalInk?.clear()
      }
    }
    // The touch that writes, and the rules for what becomes of its stroke.
    private var activeTouch: UITouch?
    private var capture = StrokeCapture<ObjectIdentifier>()
    private var pencilSeen = false
    private var pullStarted: TimeInterval?
    private var pullTriggered = false
    private weak var observedScroll: UIScrollView?
    // Pencil hover and pointers show the eraser's reach before anything is touched.
    @objc func hover(_ recognizer: UIHoverGestureRecognizer) {
      if configuration?.tool == .laser {
        guard activeTouch == nil else { return }
        switch recognizer.state {
        case .began, .changed:
          laserHover(at: convert(recognizer.location(in: self), to: nil))
        default:
          laserHover(at: nil)
        }
        return
      }
      guard configuration?.tool == .eraser, activeTouch == nil else { return }
      switch recognizer.state {
      case .began, .changed:
        let p = recognizer.location(in: self)
        let scale = configuration?.viewport?.scale
          ?? bounds.width / (configuration?.page.dimensions.x ?? 1)
        input.cursor = configuration?.viewport?.documentPoint(Point(p.x, p.y))
          ?? Point(p.x / scale, p.y / scale)
      default:
        input.cursor = nil
      }
      invalidateEraser()
    }
    // The system settings decide what a tap or squeeze means; "Off" must really do nothing.
    private func perform(_ preferred: UIPencilPreferredAction) {
      switch preferred {
      case .switchEraser: configuration?.onPencilAction?(.switchEraser)
      case .switchPrevious: configuration?.onPencilAction?(.switchPrevious)
      case .showColorPalette, .showInkAttributes, .showContextualPalette:
        configuration?.onPencilAction?(.showPalette)
      default: break
      }
    }
    // Before iOS 17.5 only the plain tap callback exists; from 17.5 on the system calls the
    // variants below instead.
    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
      perform(UIPencilInteraction.preferredTapAction)
    }
    @available(iOS 17.5, *)
    func pencilInteraction(
      _ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap
    ) {
      perform(UIPencilInteraction.preferredTapAction)
    }
    // The squeeze of Apple Pencil Pro fires when it is released, not while it is pressed.
    @available(iOS 17.5, *)
    func pencilInteraction(
      _ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze
    ) {
      guard squeeze.phase == .ended else { return }
      perform(UIPencilInteraction.preferredSqueezeAction)
    }
    // A finger on the iPhone or iPad and a click of the mouse or trackpad on the Mac ink, tap and hold
    // the same way; only Apple Pencil is told apart.
    static func isFingerLike(_ touch: UITouch) -> Bool {
      touch.type == .direct || (Device.isMac && touch.type == .indirectPointer)
    }
    static var fingerTouchTypes: [NSNumber] {
      var types = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
      if Device.isMac { types.append(NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)) }
      return types
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
      // A contact whose end this view never heard of (it went to another view) must not count.
      fingersDown = fingersDown.filter { $0.phase != .ended && $0.phase != .cancelled }
      for touch in touches where Self.isFingerLike(touch) { fingersDown.insert(touch) }
      if let pencil = touches.first(where: { $0.type == .pencil }) {
        penBegan(pencil, with: event)
        return
      }
      guard let configuration else { return }
      // The hand that rests on the glass is not a touch on the page: it must not dismiss anything.
      if touches.contains(where: { !PalmGuard.shared.isHand($0) }) { configuration.onTouchDown?() }
      // A finger never inks while Pencil-only is on, but it must still operate objects:
      // tapping images/text/elements and dragging an existing lasso selection.
      guard activeTouch == nil,
        let touch = touches.first(where: {
          Self.isFingerLike($0) && !PalmGuard.shared.isHand($0)
            && RulerController.of(window)?.covers(windowPoint: $0.location(in: nil)) != true
        })
      else { return }
      let operatesObjects =
        [.readOnly, .image, .text, .elements].contains(configuration.tool)
        || (Self.manipulatingTools.contains(configuration.tool)
          && !configuration.selection.isEmpty
          && selectionHit(at: sample(touch).point, configuration,
            allowsShapeMove: canMoveShape(with: touch, configuration)) != nil)
      guard operatesObjects || (!pencilSeen && !configuration.pencilOnly) else { return }
      start(touch, pencil: false)
    }
    // Pencil came down on this page. Also called for a touch the page never got itself, see
    // `TouchObserver.route`.
    // False when the page cannot take it, so that a lost stroke is not counted as a saved one.
    @discardableResult func penBegan(_ pencil: UITouch, with event: UIEvent?) -> Bool {
      guard let configuration else { return false }
      configuration.onTouchDown?()
      if !pencilSeen {
        pencilSeen = true
        configuration.onPencilDetected?()
      }
      start(pencil, pencil: true)
      configureScrolling()
      return true
    }
    private func start(_ touch: UITouch, pencil: Bool) {
      let open = capture.begin(
        ObjectIdentifier(touch), pencil: pencil, fromCorner: pencil && Self.isInSystemCorner(touch),
        at: touch.timestamp)
      if open == .keep {
        // The end of the stroke before this one has not been reported yet (both can arrive together
        // when the main thread was busy): it is finished first, not wiped.
        InkLog.shared.tally.keptAfterOverlap += 1
        finishStroke()
      } else {
        resetInput()
      }
      activeTouch = touch
      InkActivity.shared.began()
      if let configuration, configuration.followsRuler {
        input.snapLine = rulerEdge(beside: touch)
      }
      append(touch)
      guard let configuration else { return }
      if configuration.tool == .laser {
        laserBegan(touch, configuration)
        return
      }
      if configuration.tool == .pen { invalidateInk() }
      // A finger that grabbed a selection handle must move it instead of scrolling the page.
      if input.moveStart != nil, !pencil { configureScrolling() }
      updateDisplayLink()
      // Plain pen ink lives on the GPU/overlay layer: repainting the page at the moment the first
      // ink should appear would only delay it.
      if !(configuration.tool == .pen && input.moveStart == nil) { setNeedsDisplay() }
    }
    private static func isInSystemCorner(_ touch: UITouch) -> Bool {
      guard let window = touch.window else { return false }
      let screen = window.screen.coordinateSpace
      let p = window.convert(touch.location(in: window), to: screen)
      return StrokeCapture<ObjectIdentifier>.isSystemCorner(
        Point(p.x, p.y), screen: Point(screen.bounds.width, screen.bounds.height))
    }
    // A touch whose end was never reported must not keep the fingers off the paper for good.
    private var pencilIsWriting: Bool {
      guard capture.pencilIsWriting, let phase = activeTouch?.phase else { return false }
      return phase != .ended && phase != .cancelled
    }
    // The canvas takes every stroke of Pencil as ink; it is never a place to write text.
    func scribbleInteraction(
      _ interaction: UIScribbleInteraction, shouldBeginAt location: CGPoint
    ) -> Bool { false }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
      guard let touch = activeTouch, touches.contains(touch) else { return }
      // A finger that spreads into the heel of a hand was the hand all along.
      if touch.type != .pencil, PalmGuard.shared.isHand(touch) {
        cancelActiveTouch()
        return
      }
      if configuration?.tool == .laser {
        laserMoved(touch, with: event)
        return
      }
      appendAll(of: touch, with: event)
      predictedSamples =
        input.held == nil && input.moveStart == nil
        ? smoothedPrediction(from: event?.predictedTouches(for: touch) ?? []) : []
      invalidateInk()
    }
    // Force and tilt of the newest samples are estimates until the Pencil's own reading arrives, a
    // few milliseconds later. The width of the live ink follows the measured values as they come
    // in, and the baked part of the stroke only advances over samples that have them.
    override func touchesEstimatedPropertiesUpdated(_ touches: Set<UITouch>) {
      guard !input.estimates.isEmpty, configuration?.tool == .pen else { return }
      var earliest: Int?
      for touch in touches {
        guard let key = touch.estimationUpdateIndex?.intValue,
          let index = input.estimates.receive(
            updateIndex: key, complete: touch.estimatedPropertiesExpectingUpdates.isEmpty),
          index < samples.count
        else { continue }
        let measured = measurement(touch)
        samples[index].pressure = measured.pressure
        samples[index].altitude = measured.altitude
        earliest = min(earliest ?? index, index)
      }
      guard let earliest, let configuration else { return }
      if let model = configuration.widthModel {
        input.inkWidths.revise(
          from: earliest, samples: samples, base: configuration.width, model: model)
      }
      input.gpuInkDirty = true
      invalidateInk()
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
      fingersDown.subtract(touches)
      guard let touch = activeTouch, touches.contains(touch), capture.end(ObjectIdentifier(touch))
      else { return }
      // A quick tick can be over within one frame: what lies between its two ends then comes with
      // the last event.
      appendAll(of: touch, with: event)
      if configuration?.tool == .laser { laserMoved(touch, with: event) }
      if touch.type == .pencil { InkLog.shared.tally.finished += 1 }
      finishStroke()
      configureScrolling()
    }
    // Every sample the system collected since the last event, not only the newest.
    private func appendAll(of touch: UITouch, with event: UIEvent?) {
      let collected = event?.coalescedTouches(for: touch) ?? []
      for sample in collected { append(sample) }
      if collected.last.map({ $0.timestamp < touch.timestamp }) ?? true { append(touch) }
    }
    // Commits what is on the paper and leaves the canvas ready for the next touch.
    private func finishStroke() {
      InkActivity.shared.ended()
      if configuration?.tool == .laser {
        // The laser leaves nothing on the paper, so there is nothing to repaint.
        finish()
        endLaser()
        activeTouch = nil
        return
      }
      // Measured before `finish` empties the samples. The committed stroke is drawn into the page
      // cache by the model update, which repaints the same box; this covers the moment before.
      var inkRect: CGRect?
      if let configuration, configuration.tool == .pen, input.held == nil,
        input.moveStart == nil, input.resizeStart == nil, input.selectionTransform == nil
      {
        inkRect = viewRect(of: samples, width: configuration.width, in: configuration)
      }
      finish()
      if activeTouch?.type == .pencil { keepWarm() }
      activeTouch = nil
      if let inkRect { setNeedsDisplay(inkRect) } else { setNeedsDisplay() }
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
      fingersDown.subtract(touches)
      guard let touch = activeTouch, touches.contains(touch) else { return }
      // The system took the touch away (a multi-finger gesture it saw in the resting hand, a
      // notification, a recognizer of another view). The ink that is on the paper stays.
      guard let outcome = capture.cancel(ObjectIdentifier(touch), at: touch.timestamp) else { return }
      let keeps = outcome == .keep && laysInk
      if touch.type == .pencil {
        if keeps {
          InkLog.shared.tally.keptAfterCancel += 1
        } else {
          InkLog.shared.tally.systemGestures += 1
        }
      }
      if keeps {
        finishStroke()
        configureScrolling()
      } else {
        dropStroke()
      }
    }
    // A finger's touch is given up: it was the hand all along.
    private func cancelActiveTouch() {
      if let activeTouch { _ = capture.cancel(ObjectIdentifier(activeTouch)) }
      dropStroke()
    }
    // Whether the stroke under way puts something on the page, rather than selecting or moving.
    private var laysInk: Bool {
      guard let tool = configuration?.tool, input.moveStart == nil else { return false }
      return [.pen, .highlighter, .shapes, .tape, .eraser].contains(tool)
    }
    private func dropStroke() {
      InkActivity.shared.ended()
      if configuration?.tool == .laser {
        resetInput()
        endLaser()
        activeTouch = nil
        return
      }
      // What the eraser already wiped from the screen has to stay gone; dropping the gesture would
      // bring the ink back as soon as the page is redrawn.
      if configuration?.tool == .eraser, input.moveStart == nil, !samples.isEmpty {
        finish()
      } else {
        resetInput()
      }
      activeTouch = nil
      configureScrolling()
      updateDisplayLink()
      setNeedsDisplay()
    }
    func checkPagePull() {
      guard let scroll = observedScroll, configuration?.onAppendPage != nil,
        !pullTriggered, scroll.isDragging, activeTouch?.type != .pencil
      else { return }
      let horizontal = configuration?.horizontalPages == true
      let end =
        horizontal
        ? max(
          -scroll.adjustedContentInset.left,
          scroll.contentSize.width - scroll.bounds.width + scroll.adjustedContentInset.right)
        : max(
          -scroll.adjustedContentInset.top,
          scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
      let overshoot = (horizontal ? scroll.contentOffset.x : scroll.contentOffset.y) - end
      guard overshoot > 60 else {
        pullStarted = nil
        configuration?.onPagePull?(0)
        return
      }
      let now = ProcessInfo.processInfo.systemUptime
      if pullStarted == nil { pullStarted = now }
      let progress = min(1, (now - (pullStarted ?? now)) / 0.2)
      configuration?.onPagePull?(progress)
      if progress >= 1 {
        pullTriggered = true
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        configuration?.onAppendPage?()
        configuration?.onPagePull?(0)
      }
    }
    @objc private func scrollGesture(_ gesture: UIPanGestureRecognizer) {
      updateDisplayLink()
      if gesture.state == .began {
        pullStarted = nil
        pullTriggered = false
      }
      if gesture.state == .ended || gesture.state == .cancelled {
        pullStarted = nil
        configuration?.onPagePull?(0)
      }
      if gesture.state == .changed,
        abs(gesture.velocity(in: self).x) + abs(gesture.velocity(in: self).y) > 250
      {
        configuration?.onScrollActivity?()
      }
      checkPagePull()
    }
    // A finger tap on the page selects the object under it while the lasso tool is active; a
    // finger cannot draw a lasso without also fighting the page scroll.
    private lazy var fingerTap = UITapGestureRecognizer(
      target: self, action: #selector(fingerTapped(_:)))
    @objc private func fingerTapped(_ gesture: UITapGestureRecognizer) {
      guard gesture.state == .ended, let configuration, activeTouch == nil, isFingertip(alone: false),
        configuration.tool == .lasso || configuration.calculator
          || (configuration.tool == .shapes && (configuration.pencilOnly || pencilSeen))
          // A finger that inks reaches the tape through `finish`; peeling twice would cover it again.
          || (configuration.tool == .tape && (configuration.pencilOnly || pencilSeen))
      else { return }
      let p = gesture.location(in: self)
      let scale = bounds.width / configuration.page.dimensions.x
      let point = configuration.viewport?.documentPoint(Point(p.x, p.y)) ?? Point(p.x / scale, p.y / scale)
      if configuration.tool == .shapes,
        selectionHit(at: point, configuration, allowsShapeMove: true) != nil
      { return }
      configuration.onTap(point)
    }
    private lazy var fingerHold = UILongPressGestureRecognizer(
      target: self, action: #selector(fingerHeld(_:)))
    // The contacts of fingers (and of a hand) on this page right now, and the one the finger tap
    // or hold follows.
    private var fingersDown: Set<UITouch> = []
    private weak var gestureTouch: UITouch?
    // Larger than a fingertip pressed firmly, smaller than the heel or edge of a hand.
    static let fingertipRadius: CGFloat = 32
    // A hand resting on the glass between two lines is a still contact, which is all a long press
    // is. Taken for one, it put the paste bar right above the hand, where the pen comes down next,
    // and the first touch of the pen went to the bar instead of the paper. A tap or a hold is a
    // fingertip: a broad contact is a hand, and so is more than one contact for a hold.
    private func isFingertip(alone: Bool) -> Bool {
      guard let touch = gestureTouch, touch.majorRadius <= Self.fingertipRadius else { return false }
      return !alone || fingersDown.count <= 1
    }
    @objc private func fingerHeld(_ gesture: UILongPressGestureRecognizer) {
      guard gesture.state == .began, let configuration, let onLongPress = configuration.onLongPress,
        isFingertip(alone: true)
      else { return }
      let p = gesture.location(in: self)
      let scale = bounds.width / configuration.page.dimensions.x
      let point =
        configuration.viewport?.documentPoint(Point(p.x, p.y)) ?? Point(p.x / scale, p.y / scale)
      // Holding on a selection is the start of dragging it, not a request for a menu.
      if Self.manipulatingTools.contains(configuration.tool), !configuration.selection.isEmpty,
        selectionHit(at: point, configuration, allowsShapeMove: configuration.pencilOnly || pencilSeen) != nil
      {
        return
      }
      guard onLongPress(point) else { return }
      // A finger that is allowed to ink would otherwise leave a dot behind the menu.
      if let touch = activeTouch, Self.isFingerLike(touch) {
        _ = capture.cancel(ObjectIdentifier(touch))
        InkActivity.shared.ended()
        resetInput()
        activeTouch = nil
        updateDisplayLink()
        setNeedsDisplay()
      }
    }
    private lazy var boardPan = UIPanGestureRecognizer(
      target: self, action: #selector(panBoard(_:)))
    private lazy var boardPinch = UIPinchGestureRecognizer(
      target: self, action: #selector(pinchBoard(_:)))
    private var panBase: ViewTransform?
    private var pinchBase: ViewTransform?
    func gestureRecognizer(
      _ gestureRecognizer: UIGestureRecognizer,
      shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
      (gestureRecognizer === boardPan && otherGestureRecognizer === boardPinch)
        || (gestureRecognizer === boardPinch && otherGestureRecognizer === boardPan)
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch)
      -> Bool
    {
      let accepted =
        Self.isFingerLike(touch) && activeTouch?.type != .pencil && !PalmGuard.shared.isHand(touch)
      if accepted, gestureRecognizer === fingerHold || gestureRecognizer === fingerTap {
        gestureTouch = touch
      }
      return accepted
    }
    // Nothing the finger does here starts while the writing hand or Pencil is on the glass. UIKit
    // asks the touched view about the recognizers of the views around it too, so while Pencil writes
    // no recognizer of the app or of a system container can begin and take the stroke away.
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
      if pencilIsWriting { return false }
      if gestureRecognizer === boardPan || gestureRecognizer === boardPinch
        || gestureRecognizer === fingerTap || gestureRecognizer === fingerHold,
        !PalmGuard.shared.allowsGesture()
      {
        return false
      }
      return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
    func configureScrolling() {
      let board = configuration?.viewport != nil
      if boardPan.view == nil {
        boardPan.minimumNumberOfTouches = 2
        boardPan.allowedTouchTypes = Self.fingerTouchTypes
        boardPinch.allowedTouchTypes = Self.fingerTouchTypes
        boardPan.delegate = self
        boardPinch.delegate = self
        addGestureRecognizer(boardPan)
        addGestureRecognizer(boardPinch)
        // A whiteboard is not inside the notebook view, which watches the hand for its pages.
        if board { addGestureRecognizer(TouchObserver()) }
        fingerTap.allowedTouchTypes = Self.fingerTouchTypes
        fingerTap.cancelsTouchesInView = false
        fingerTap.delegate = self
        addGestureRecognizer(fingerTap)
        fingerHold.allowedTouchTypes = Self.fingerTouchTypes
        fingerHold.minimumPressDuration = 0.6
        fingerHold.allowableMovement = 12
        fingerHold.cancelsTouchesInView = false
        fingerHold.delegate = self
        addGestureRecognizer(fingerHold)
      }
      // Properties are only written when they change: a write while a finger is scrolling restarts
      // the gesture, and this runs on every SwiftUI update.
      let fingerTouches = configuration?.pencilOnly == true || pencilSeen ? 1 : 2
      if boardPan.minimumNumberOfTouches != fingerTouches {
        boardPan.minimumNumberOfTouches = fingerTouches
      }
      let pencilActive = activeTouch?.type == .pencil || input.moveStart != nil
      if boardPan.isEnabled != (board && !pencilActive) { boardPan.isEnabled = board && !pencilActive }
      if boardPinch.isEnabled != (board && !pencilActive) {
        boardPinch.isEnabled = board && !pencilActive
      }
      let finger = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
      var ancestor = superview
      var paperIsZooming = false
      while let view = ancestor {
        if let scroll = view as? UIScrollView {
          let surface = scroll as? ZoomingSurface
          // Scroll recognizers must never consume Pencil events or cancel an active Pencil stroke.
          if scroll.delaysContentTouches { scroll.delaysContentTouches = false }
          // The zoom surfaces set their own touch types.
          if surface == nil, scroll.panGestureRecognizer.allowedTouchTypes != finger {
            scroll.panGestureRecognizer.allowedTouchTypes = finger
          }
          let touches =
            configuration?.tool == .readOnly || configuration?.pencilOnly == true || pencilSeen
            ? 1 : 2
          if scroll.panGestureRecognizer.minimumNumberOfTouches != touches {
            scroll.panGestureRecognizer.minimumNumberOfTouches = touches
          }
          if let surface { paperIsZooming = surface.isZooming }
          let panEnabled = !pencilActive && (surface != nil || !paperIsZooming)
          if scroll.panGestureRecognizer.isEnabled != panEnabled {
            scroll.panGestureRecognizer.isEnabled = panEnabled
          }
          if let surface {
            let pinchEnabled = surface.allowsZoom && !pencilActive
            if surface.pinchGestureRecognizer?.isEnabled != pinchEnabled {
              surface.pinchGestureRecognizer?.isEnabled = pinchEnabled
            }
          } else {
            // A page swipe should settle quickly onto the target page rather than glide, and a
            // mostly vertical drag must not slide the notebook sideways.
            scroll.isDirectionalLockEnabled = true
            scroll.decelerationRate = .fast
            scroll.alwaysBounceVertical = configuration?.horizontalPages != true
            scroll.alwaysBounceHorizontal = configuration?.horizontalPages == true
            if observedScroll !== scroll {
              observedScroll?.panGestureRecognizer.removeTarget(
                self, action: #selector(scrollGesture(_:)))
              observedScroll = scroll
              scroll.panGestureRecognizer.addTarget(self, action: #selector(scrollGesture(_:)))
            }
          }
        }
        ancestor = view.superview
      }
      updateDisplayLink()
    }
    @objc private func panBoard(_ gesture: UIPanGestureRecognizer) {
      if gesture.state == .began { panBase = configuration?.viewport }
      guard boardPinch.state != .began && boardPinch.state != .changed,
        let base = panBase
      else { return }
      let delta = gesture.translation(in: self)
      configuration?.onViewportChange?(
        ViewTransform(
          scale: base.scale, offset: Point(base.offset.x + delta.x, base.offset.y + delta.y)))
      if gesture.state == .ended || gesture.state == .cancelled { panBase = nil }
    }
    @objc private func pinchBoard(_ gesture: UIPinchGestureRecognizer) {
      if gesture.state == .began { pinchBase = configuration?.viewport }
      guard let base = pinchBase else { return }
      let center = gesture.location(in: self)
      let anchor = Point(center.x, center.y)
      let world = base.documentPoint(anchor)
      let scale = min(12, max(0.1, base.scale * gesture.scale))
      configuration?.onViewportChange?(
        ViewTransform(
          scale: scale, offset: Point(anchor.x - world.x * scale, anchor.y - world.y * scale)))
      if gesture.state == .ended || gesture.state == .cancelled {
        pinchBase = nil
        panBase = configuration?.viewport
        boardPan.setTranslation(.zero, in: self)
      }
    }
    private var displayLink: CADisplayLink?
    private var displayTarget: CanvasDisplayTarget?
    // iOS 18's UIUpdateLink can deliver Pencil events in the middle of a frame instead of at its
    // start, which leaves the draw twice as long to reach the display. It is only requested while
    // ink is actually being laid down: the eraser and shape hold do heavier work per event, and an
    // opted-in app that overruns its half frame drops frames. Older systems keep the CADisplayLink.
    private var updateLink: AnyObject?
    // The live ink is drawn by the update link's action while it runs. The display link must then
    // leave it alone: a second draw in the same frame (after a late force estimate, say) finds
    // both drawables taken and blocks the main thread in `nextDrawable` until the next vsync.
    private(set) var drawsInkFromUpdateLink = false
    // Between the strokes of a word the link keeps running: started anew for each of them, the first
    // ink of every stroke would wait for it.
    private var warmUntil: TimeInterval = 0
    private var coolDown: Task<Void, Never>?
    private static let warmth = 1.0
    private func keepWarm() {
      warmUntil = ProcessInfo.processInfo.systemUptime + Self.warmth
      guard coolDown == nil else { return }
      coolDown = Task { @MainActor [weak self] in
        while let self, !Task.isCancelled {
          let left = self.warmUntil - ProcessInfo.processInfo.systemUptime
          if left <= 0 { break }
          try? await Task.sleep(for: .seconds(left))
        }
        guard let self, !Task.isCancelled else { return }
        self.coolDown = nil
        self.updateDisplayLink()
      }
    }
    private func updateLowLatencyDispatch() {
      // UIUpdateLink does not exist in Mac Catalyst, where there is no Pencil to dispatch early.
      #if !targetEnvironment(macCatalyst)
        guard #available(iOS 18.0, *), let link = updateLink as? UIUpdateLink else { return }
        let writes = [.pen, .highlighter].contains(configuration?.tool)
        let down = activeTouch?.type == .pencil && input.moveStart == nil
        let inking = writes && (down || ProcessInfo.processInfo.systemUptime < warmUntil)
        guard link.isEnabled != inking else { return }
        link.wantsLowLatencyEventDispatch = inking
        link.requiresContinuousUpdates = inking
        link.isEnabled = inking
        drawsInkFromUpdateLink = inking
      #endif
    }
    private func updateDisplayLink() {
      displayLink?.isPaused =
        activeTouch == nil
        && !(configuration?.onAppendPage != nil && observedScroll?.isDragging == true)
      updateLowLatencyDispatch()
    }
    override func didMoveToWindow() {
      super.didMoveToWindow()
      displayLink?.invalidate()
      displayLink = nil
      displayTarget = nil
      #if !targetEnvironment(macCatalyst)
        if #available(iOS 18.0, *), let link = updateLink as? UIUpdateLink { link.isEnabled = false }
      #endif
      updateLink = nil
      drawsInkFromUpdateLink = false
      guard window != nil else {
        coolDown?.cancel()
        coolDown = nil
        rescueStroke()
        if activeTouch != nil { InkActivity.shared.ended() }
        activeTouch = nil
        capture = StrokeCapture()
        resetInput()
        cachedPage = nil
        observedScroll?.panGestureRecognizer.removeTarget(
          self, action: #selector(scrollGesture(_:)))
        observedScroll = nil
        return
      }
      configureScrolling()
      installInkOverlay()
      // The cache was dropped when the view left its window; repaint instead of waiting for
      // a configuration change that may never come.
      setNeedsDisplay()
      let target = CanvasDisplayTarget()
      target.view = self
      displayTarget = target
      let link = CADisplayLink(target: target, selector: #selector(CanvasDisplayTarget.update))
      link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
      link.add(to: .main, forMode: .common)
      displayLink = link
      #if !targetEnvironment(macCatalyst)
        if #available(iOS 18.0, *) {
          let update = UIUpdateLink(view: self)
          // Low-latency dispatch hands the freshest Pencil samples to this action in the middle of
          // the frame; drawing here is what gets them on screen a frame earlier.
          update.addAction { [weak self] _, _ in
            MainActor.assumeIsolated { self?.renderLiveInkIfNeeded() }
          }
          updateLink = update
        }
      #endif
      updateDisplayLink()
    }
    // The page left the screen under the pen (the window was closed, the notebook laid out anew).
    // The owner is told a moment later: this can run in the middle of an update of its views.
    private func rescueStroke() {
      guard capture.pencilIsWriting, let configuration,
        [.pen, .highlighter].contains(configuration.tool),
        input.held == nil, input.moveStart == nil, let first = samples.first
      else { return }
      InkLog.shared.tally.keptAfterCancel += 1
      var stroke = rawInk(configuration)
      if configuration.tool == .highlighter, configuration.straightHighlight,
        let last = stroke.samples.last
      {
        stroke.samples = [first, last]
      }
      stroke.calculator = configuration.calculator && configuration.tool == .pen
      DispatchQueue.main.async { configuration.onStroke(stroke) }
    }
    // Apple Pencil (USB-C) has no pressure sensor and reports a force of 0: read as a measured 0
    // that would draw every stroke at its thinnest. Until a Pencil has reported force, its
    // pressure is "no reading" (1), as for a finger.
    private static var pencilSensesForce = false
    func measurement(_ touch: UITouch) -> (pressure: Double, altitude: Double) {
      guard touch.type == .pencil else { return (1, Double(touch.altitudeAngle)) }
      // A force estimate still on its way is patched in `touchesEstimatedPropertiesUpdated`,
      // by then with the flag set.
      if !Self.pencilSensesForce, touch.force > 0 { Self.pencilSensesForce = true }
      let pressure =
        Self.pencilSensesForce
        ? min(1, Double(touch.force / max(0.01, touch.maximumPossibleForce))) : 1
      return (pressure, Double(touch.altitudeAngle))
    }
    func sample(_ touch: UITouch) -> Sample {
      let p = touch.type == .pencil ? touch.preciseLocation(in: self) : touch.location(in: self)
      let scale = bounds.width / (configuration?.page.dimensions.x ?? 595)
      let measured = measurement(touch)
      return Sample(
        point: configuration?.viewport?.documentPoint(Point(p.x, p.y))
          ?? Point(p.x / scale, p.y / scale),
        pressure: measured.pressure, altitude: measured.altitude)
    }
    func append(_ touch: UITouch) {
      guard let configuration else { return }
      let before = samples.count
      accept(sample(touch), time: touch.timestamp,
        allowsShapeMove: canMoveShape(with: touch, configuration))
      guard samples.count > before else { return }
      // Ballpoint ink ignores force and tilt, so nothing about it has to wait for the measured
      // values.
      guard configuration.tool == .pen, configuration.style != .ballpoint, touch.type == .pencil,
        let key = touch.estimationUpdateIndex?.intValue,
        !touch.estimatedPropertiesExpectingUpdates.isDisjoint(with: [.force, .altitude])
      else { return }
      input.estimates.expect(updateIndex: key, forSample: samples.count - 1)
      input.estimates.expire(newest: samples.count - 1)
    }
    private func canMoveShape(with touch: UITouch, _ configuration: CanvasConfiguration) -> Bool {
      touch.type == .indirectPointer
        || (touch.type == .direct && (configuration.pencilOnly || pencilSeen))
    }
    // The system's prediction of where the tip is heading, passed through a copy of the live filter
    // so it continues the filtered line instead of starting from the raw tip.
    private func smoothedPrediction(from touches: [UITouch]) -> [Sample] {
      var filter = configuration?.tool.isSteadied == true ? input.smoother : nil
      return touches.map { touch in
        var predicted = sample(touch)
        if filter != nil {
          predicted.point = filter?.advance(predicted.point, at: touch.timestamp) ?? predicted.point
        }
        if let edge = input.snapLine { predicted.point = edge.project(predicted.point) }
        return predicted
      }
    }
    // Where the view is on screen, so the smoother's speeds are those of the fingertip, not of the
    // zoomed paper underneath it.
    var screenPointsPerViewPoint: Double {
      guard window != nil else { return 1 }
      let origin = convert(CGPoint.zero, to: nil)
      let unit = convert(CGPoint(x: 1, y: 0), to: nil)
      return max(0.0001, hypot(unit.x - origin.x, unit.y - origin.y))
    }
  }
  @MainActor private final class CanvasDisplayTarget: NSObject {
    weak var view: DrawingView?
    @objc func update() {
      guard let view else { return }
      view.checkPagePull()
      if !view.drawsInkFromUpdateLink { view.renderLiveInkIfNeeded() }
    }
  }
#endif

#if os(iOS)
  final class InkOverlayView: UIView {
    weak var owner: DrawingView?
    override func draw(_ rect: CGRect) {
      guard let c = UIGraphicsGetCurrentContext() else { return }
      owner?.paintOverlay(c)
    }
  }
#endif

@MainActor final class CanvasInputState {
  var liveLayer: CGLayer?
  var liveRect = CGRect.zero
  var liveResolution = 0.0
  var bakedThrough = 0
  var renderedSegments = 0
  var pendingStroke: Stroke?
  var holdTask: Task<Void, Never>?
  var holdDeadline: ContinuousClock.Instant?
  var holdPoint: Point?
  var held: Stroke?
  // The touch turned a loop into a selection; whatever else it does is ignored until it lifts.
  var consumed = false
  // The touch took hold of a text box that was not selected, so lifting without a drag leaves it
  // selected instead of opening it for editing.
  var grabbedText = false
  // The held shape after the pen dragged it to a new size; this is what lifts off the screen.
  var heldResized: Stroke?
  var resizeStart: Point?
  var shapeScale = 1.0
  var shapeExtent = 0.0
  var shapeSnap: ShapeSnap?
  var guidedPreview: Stroke?
  var moveStart: Point?
  var moveDelta = Point(0, 0)
  var selectionHandle: SelectionHandle = .move
  var selectionTransform: SelectionTransform?
  var frame: InkGestures.ObjectFrame?
  var invalidatedSamples = 0
  var lastInkRect = CGRect.null
  var inkWidths = WidthTrack()
  // The pen path is steadied as it arrives, so the live ink and the stored stroke are the same line.
  var smoother: InkSmoother?
  // Samples whose force and tilt are still estimates; see `PendingEstimates`.
  var estimates = PendingEstimates()
  var lastRaw: Point?
  // The ruler's long edge a stroke runs along, in document points; set when the stroke starts beside it.
  var snapLine: RulerEdge?
  // The page with the eraser path applied so far; each new sample only erases incrementally.
  var eraseSession: EraseSession?
  var eraseDirty = CGRect.null
  var cursor: Point?
  var cursorRect = CGRect.null
  var cacheRect = CGRect.zero
  // The page cache of a heavy page is rebuilt on a worker (`DrawingView.startCacheBuild`). The
  // generation moves on whenever the cache is dropped, so a late result can tell it is outdated.
  var cacheGeneration = 0
  var cacheBuilding = false
  // Pages lighter than this many samples are rebuilt in place: the hop to a worker would cost
  // more than it saves. About 12 000 is half a page of handwriting; a photo or a PDF page counts
  // as a lot, since decoding and drawing them takes longer than their size suggests.
  var backgroundCacheThreshold = 12_000
  var readyCache: ReadyCache?
  var staleCache: CGLayer?
  // Whether the ink overlay currently shows a stroke, so only then does it need clearing.
  var overlayInked = false
  // Ink the running scribble would erase, and when it is next worth asking again.
  var scratchPreview: [Stroke] = []
  var nextScratchCheck: ContinuousClock.Instant?
  // A background pass is in flight; the generation lets its late result notice that the stroke
  // it was asked about is gone.
  var scratchRunning = false
  var scratchGeneration = 0
  // New samples the GPU has not drawn yet, and a counter that lets a late clear notice that
  // another stroke has started in the meantime.
  var gpuInkDirty = false
  var gpuClearGeneration = 0
  // The GPU view has been placed for the stroke being written (see `placeGPUInkWindow`).
  var gpuWindowPlaced = false
}
struct ReadyCache {
  let image: CGImage
  let rect: CGRect
  let resolution: Double
  let viewport: ViewTransform?
  let generation: Int
}
enum SelectionHandle: Equatable {
  case move, resize, rotate
  // Frame handles of a single object, as signs in the object's own axes: a corner scales
  // proportionally about the opposite corner, an edge stretches along one axis.
  case corner(Double, Double)
  case edge(Double, Double)
  case lineEnd(Double)
}

extension DrawingView {
  // SwiftUI re-applies the configuration on every state change, including a color tap.
  // Data equality is a full memcmp, so identical backing storage is checked first to keep
  // those updates from rescanning megabytes of PDF background per visible page.
  static func sameAssets(_ a: [String: Data], _ b: [String: Data]) -> Bool {
    guard a.count == b.count else { return false }
    for (key, left) in a {
      guard let right = b[key], left.count == right.count else { return false }
      let shared = left.withUnsafeBytes { l in
        right.withUnsafeBytes { r in l.baseAddress == r.baseAddress }
      }
      if !shared && left != right { return false }
    }
    return true
  }
  // Color, pen style and width only matter to the next stroke, so they must not repaint.
  static func affectsPixels(
    _ old: CanvasConfiguration?, _ new: CanvasConfiguration?, ignoringPage: Bool = false
  ) -> Bool {
    guard let old, let new else { return true }
    if old.tool != new.tool || old.selection != new.selection || old.viewport != new.viewport
      || old.searchHighlights != new.searchHighlights || (!ignoringPage && old.page != new.page)
      || !sameAssets(old.assets, new.assets)
    {
      return true
    }
    return new.tool == .eraser
      && (old.width != new.width || old.eraserMode != new.eraserMode
        || old.highlighterOnly != new.highlighterOnly)
  }
  // Returns the area of the view the stroke covers when it went straight into the cache.
  @discardableResult
  func updatePageCache(from old: CanvasConfiguration?, to new: CanvasConfiguration?) -> CGRect? {
    guard old?.page != new?.page
      || !Self.sameAssets(old?.assets ?? [:], new?.assets ?? [:])
    else { return nil }
    defer { input.pendingStroke = nil }
    #if os(iOS)
      if let tileView { return updateTiles(tileView, from: old, to: new) }
    #endif
    if let old, let new, let pending = input.pendingStroke,
      pending.tool == .pen || pending.tool == .shapes, Self.sameAssets(old.assets, new.assets),
      old.viewport == new.viewport, input.moveStart == nil,
      new.page.strokes.last == pending, !Self.goesUnderTape(pending, on: new.page),
      let context = cachedPage?.context
    {
      if new.page.addsOneStroke(to: old.page) {
        PageRenderer.stroke(pending, in: context)
        // Shapes bring handles and fills of their own; only plain ink has a tight box.
        guard pending.tool == .pen, pending.shape == nil else { return nil }
        return viewRect(of: pending.samples, width: pending.width, in: new)
      }
    }
    cachedPage = nil
    return nil
  }
  #if os(iOS)
    // The page changed: the tiles it touches are redrawn, and a stroke that was only added goes
    // into them without redrawing. Returns the part of the view the new stroke covers.
    private func updateTiles(
      _ tiles: PageTileView, from old: CanvasConfiguration?, to new: CanvasConfiguration?
    ) -> CGRect? {
      guard let old, let new, Self.sameAssets(old.assets, new.assets) else {
        tiles.invalidate()
        return nil
      }
      if let pending = input.pendingStroke, pending.tool == .pen || pending.tool == .shapes,
        input.moveStart == nil, new.page.strokes.last == pending
      {
        if new.page.addsOneStroke(to: old.page) {
          tiles.append(pending)
          // On top for a moment, so the ink does not blink away, then the tiles are drawn again
          // with the tape over it.
          if Self.goesUnderTape(pending, on: new.page) {
            let box = pending.bounds
            tiles.invalidate(
              inPageRect: CGRect(x: box.x, y: box.y, width: box.width, height: box.height)
                .insetBy(dx: -pending.width * 2 - 2, dy: -pending.width * 2 - 2))
          }
          guard pending.tool == .pen, pending.shape == nil else { return nil }
          return viewRect(of: pending.samples, width: pending.width, in: new)
        }
      }
      switch PageDiff.change(from: old.page, to: new.page) {
      case .none: break
      case .area(let area):
        tiles.invalidate(inPageRect: CGRect(x: area.x, y: area.y, width: area.width, height: area.height))
      case .everything: tiles.invalidate()
      }
      return nil
    }
    // What moving or releasing the selection changes on the page: where the selected objects are.
    private func selectionArea() -> CGRect? {
      guard let configuration, !configuration.selection.isEmpty,
        let box = InkGestures.selectionBounds(page: configuration.page, ids: configuration.selection)
      else { return nil }
      let pad = 12.0
      return CGRect(
        x: box.x - pad, y: box.y - pad, width: box.width + 2 * pad, height: box.height + 2 * pad)
    }
  #endif
  // Tape is the top of the page: ink that was just written across a strip cannot simply be drawn
  // onto the cached page, it has to end up under the strip. A sticky note is paper over the page
  // and holds its own ink, so ink that meets a note is drawn again with the tiles for the same reason.
  static func goesUnderTape(_ stroke: Stroke, on page: Page) -> Bool {
    !stroke.isTape
      && (page.hasTape(over: stroke.bounds)
        || (page.notes ?? []).contains { $0.shown.intersects(stroke.bounds) })
  }
  // The cached page is out of date. A page in tiles redraws the tiles at `area` (page units), or
  // all of them.
  func dropPageCache(area: CGRect? = nil) {
    cachedPage = nil
    #if os(iOS)
      tileView?.invalidate(inPageRect: area)
    #endif
  }
  // The view area ink laid down along `samples` can touch. Brush tilt and pressure can widen a
  // segment to roughly 3.4x the nominal width.
  func viewRect(of samples: [Sample], width: Double, in configuration: CanvasConfiguration) -> CGRect?
  {
    guard !samples.isEmpty else { return nil }
    let scale = configuration.viewport?.scale ?? bounds.width / configuration.page.dimensions.x
    var rect = CGRect.null
    for sample in samples {
      let p = viewPoint(sample.point)
      rect = rect.union(CGRect(x: p.x, y: p.y, width: 0, height: 0))
    }
    let pad = max(8, width * scale * 4 + 4)
    return rect.insetBy(dx: -pad, dy: -pad).intersection(bounds)
  }
  func invalidateCanvas() {
    #if os(macOS)
      needsDisplay = true
    #else
      setNeedsDisplay()
    #endif
  }
  func viewPoint(_ point: Point) -> CGPoint {
    guard let configuration else { return .zero }
    if let viewport = configuration.viewport {
      return CGPoint(
        x: point.x * viewport.scale + viewport.offset.x,
        y: point.y * viewport.scale + viewport.offset.y)
    }
    let scale = bounds.width / configuration.page.dimensions.x
    return CGPoint(x: point.x * scale, y: point.y * scale)
  }
  // Pen and highlighter strokes only change near the newest samples, so repaint just that
  // neighbourhood plus the previous provisional/predicted tail. Other tools (eraser,
  // lasso, held shapes) change pixels anywhere and keep the full invalidation.
  // The eraser changes a small area at a time: redraw just that area of the cached page instead
  // of rebuilding the whole page for every sample.
  func patchCache(page area: Rect) {
    #if os(iOS)
      if let tileView {
        guard let configuration, input.eraseSession != nil else {
          dropPageCache()
          return
        }
        // Mutated in place in `input`: a copy of the session would copy its whole index.
        tileView.patch(
          inPageRect: CGRect(x: area.x, y: area.y, width: area.width, height: area.height),
          strokes: input.eraseSession?.strokes(reaching: area) ?? [], page: configuration.page,
          assets: configuration.assets)
        return
      }
    #endif
    guard let configuration, input.eraseSession != nil, let context = cachedPage?.context,
      cachedViewport == configuration.viewport
    else {
      cachedPage = nil
      return
    }
    let rect = CGRect(x: area.x, y: area.y, width: area.width, height: area.height)
    // Only the strokes that reach the patch: the rest of the page is already in the cache.
    var page = configuration.page
    page.strokes = input.eraseSession?.strokes(reaching: area) ?? []
    context.saveGState()
    context.clip(to: rect)
    PageRenderer.render(
      page, assets: configuration.assets, in: context,
      paperBounds: configuration.viewport == nil ? nil : input.cacheRect, cull: rect)
    context.restoreGState()
  }
  func cursorViewRect() -> CGRect {
    guard let configuration, let cursor = input.cursor, configuration.tool == .eraser else {
      return .null
    }
    let scale = configuration.viewport?.scale ?? bounds.width / configuration.page.dimensions.x
    let center = viewPoint(cursor)
    let radius = max(configuration.width * scale, 3 / screenPointsPerViewPoint) + 3
    return CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
  }
  func invalidateEraser() {
    let cursor = cursorViewRect()
    let dirty = input.eraseDirty.union(cursor).union(input.cursorRect)
    input.cursorRect = cursor
    input.eraseDirty = .null
    setNeedsDisplay(dirty.isNull ? bounds : dirty.insetBy(dx: -2, dy: -2).intersection(bounds))
  }
  func invalidateInk() {
    // The laser pointer lives in the window overlay: no page or tile is repainted for it.
    if configuration?.tool == .laser { return }
    if configuration?.tool == .eraser, input.moveStart == nil {
      invalidateEraser()
      return
    }
    if let configuration, input.moveStart == nil {
      if let held = input.heldResized ?? input.held {
        invalidateShape(held, configuration: configuration)
        return
      }
      if configuration.tool == .shapes, let preset = configuration.shapePreset {
        if input.shapeExtent * input.shapeScale >= 7,
          let first = samples.first, let last = samples.last
        {
          let preview = guidedShape(preset, from: first.point, to: last.point,
            configuration: configuration, isTap: false)
          input.guidedPreview = preview
          invalidateShape(preview, configuration: configuration)
        }
        return
      }
    }
    guard let configuration, [.pen, .highlighter].contains(configuration.tool),
      !configuration.straightHighlight, input.held == nil, input.moveStart == nil,
      input.resizeStart == nil
    else {
      input.invalidatedSamples = samples.count
      input.lastInkRect = .null
      invalidateCanvas()
      return
    }
    if configuration.tool == .pen, drawsInkOnGPU {
      // The GPU draws the stroke once per frame; nothing is repainted here.
      input.gpuInkDirty = true
      input.invalidatedSamples = samples.count
      return
    }
    let scale = configuration.viewport?.scale ?? bounds.width / configuration.page.dimensions.x
    // Brush tilt and pressure can widen a segment to roughly 3.4x the nominal width.
    let pad = max(8, configuration.width * scale * 4 + 4)
    var rect = CGRect.null
    for sample in samples.suffix(from: max(0, input.invalidatedSamples - 4)) + predictedSamples {
      let p = viewPoint(sample.point)
      rect = rect.union(CGRect(x: p.x, y: p.y, width: 0, height: 0))
    }
    let fresh = rect.insetBy(dx: -pad, dy: -pad)
    let dirty = fresh.union(input.lastInkRect)
    input.lastInkRect = fresh
    input.invalidatedSamples = samples.count
    let area = dirty.isNull ? bounds : dirty.intersection(bounds)
    if configuration.tool == .pen, drawsInkInOverlay {
      invalidateOverlay(area)
    } else {
      setNeedsDisplay(area)
    }
  }
  private func invalidateShape(_ stroke: Stroke, configuration: CanvasConfiguration) {
    guard let rect = viewRect(of: stroke.samples, width: stroke.width, in: configuration) else { return }
    let dirty = input.lastInkRect.union(rect)
    input.lastInkRect = rect
    setNeedsDisplay(dirty.intersection(bounds))
  }
  // While a scribble is being drawn, the ink it would take away is tinted red. The question is
  // only asked a few times a second, and only costs anything once the path looks like a scribble.
  func updateScratchPreview() {
    guard let configuration, configuration.scribblePreview, configuration.tool == .pen,
      input.held == nil, samples.count >= 6
    else { return }
    let now = ContinuousClock.now
    if let next = input.nextScratchCheck, now < next { return }
    // Judging a big scribble against a page of handwriting takes milliseconds, which would
    // drop a frame of the very stroke being drawn, so it runs off the main thread. One pass at
    // a time; a result that arrives after the stroke ended or restarted is dropped.
    guard !input.scratchRunning else { return }
    input.scratchRunning = true
    input.nextScratchCheck = now.advanced(by: .milliseconds(80))
    let points = samples.map(\.point)
    let strokes = configuration.page.strokes
    let locked = configuration.page.coveredStrokeIDs
    let generation = input.scratchGeneration
    Task { @MainActor [weak self] in
      let affected = await Task.detached(priority: .userInitiated) {
        InkGestures.scratchOutcome(points, strokes: strokes, locked: locked)?.affected ?? []
      }.value
      guard let self, input.scratchGeneration == generation else { return }
      input.scratchRunning = false
      guard affected != input.scratchPreview else { return }
      input.scratchPreview = affected
      if drawsInkInOverlay { invalidateOverlay() } else { invalidateCanvas() }
    }
  }
  func drawScratchPreview(_ c: CGContext) {
    guard !input.scratchPreview.isEmpty else { return }
    c.saveGState()
    c.setAlpha(0.55)
    // Only what is inside the dirty rect: a scribble over a full page marks thousands of strokes.
    let clip = c.boundingBoxOfClipPath
    for var stroke in input.scratchPreview {
      let box = stroke.bounds
      guard CGRect(x: box.x, y: box.y, width: box.width, height: box.height).intersects(clip)
      else { continue }
      stroke.color = .red
      stroke.width += 3
      stroke.tool = .pen
      stroke.style = .ballpoint
      stroke.tip = nil
      stroke.shape = nil
      stroke.fillColor = nil
      PageRenderer.stroke(stroke, in: c)
    }
    c.restoreGState()
  }
  func resetInput() {
    if input.moveStart != nil || (configuration?.tool == .eraser && !samples.isEmpty) {
      #if os(iOS)
        // The tiles of a page already show an eraser's work; they only have to take the objects
        // back that a move had lifted off the page.
        if tiled {
          if input.moveStart != nil { dropPageCache(area: selectionArea()) }
        } else {
          cachedPage = nil
        }
      #else
        cachedPage = nil
      #endif
    }
    // Before `samples` is emptied: a stroke that just ended leaves the GPU copy up for a moment,
    // a stroke that is about to start removes the previous one at once.
    if samples.isEmpty { input.gpuClearGeneration += 1 }
    clearGPUInk()
    input.liveLayer = nil
    input.bakedThrough = 0
    input.renderedSegments = 0
    input.inkWidths.removeAll()
    input.smoother = nil
    input.estimates.removeAll()
    input.lastRaw = nil
    input.snapLine = nil
    input.holdTask?.cancel()
    input.holdTask = nil
    input.holdDeadline = nil
    input.holdPoint = nil
    input.held = nil
    input.consumed = false
    input.grabbedText = false
    input.heldResized = nil
    input.resizeStart = nil
    input.shapeExtent = 0
    input.shapeSnap = nil
    input.guidedPreview = nil
    input.moveStart = nil
    input.moveDelta = Point(0, 0)
    input.selectionHandle = .move
    input.selectionTransform = nil
    input.frame = nil
    input.invalidatedSamples = 0
    input.lastInkRect = .null
    input.eraseSession = nil
    input.gpuWindowPlaced = false
    input.cursor = nil
    input.eraseDirty = .null
    input.cursorRect = .null
    input.scratchPreview = []
    input.nextScratchCheck = nil
    input.scratchRunning = false
    input.scratchGeneration += 1
    samples = []
    predictedSamples = []
    if input.overlayInked { invalidateOverlay() }
  }
  // Tools whose selection can be moved, stretched and rotated in place.
  static let manipulatingTools: [InkTool] = [.lasso, .shapes, .image, .elements, .text]

  func handlePoints(_ frame: InkGestures.ObjectFrame, scale: Double) -> [(SelectionHandle, Point)] {
    func world(_ sx: Double, _ sy: Double) -> Point {
      let x = sx * frame.width / 2
      let y = sy * frame.height / 2
      return Point(
        frame.center.x + x * cos(frame.rotation) - y * sin(frame.rotation),
        frame.center.y + x * sin(frame.rotation) + y * cos(frame.rotation))
    }
    var handles: [(SelectionHandle, Point)] = []
    // A line has no height, so its rotate handle sits off to the side.
    let lift = frame.stretchesVertically ? frame.height / 2 + 30 / scale : 30 / scale
    handles.append(
      (
        .rotate,
        Point(
          frame.center.x + lift * sin(frame.rotation),
          frame.center.y - lift * cos(frame.rotation))
      ))
    if frame.stretchesVertically || frame.height > 0 {
      for (sx, sy) in [(-1.0, -1.0), (1, -1), (1, 1), (-1, 1)] {
        handles.append((.corner(sx, sy), world(sx, sy)))
      }
    }
    for side in [-1.0, 1.0] {
      let handle: SelectionHandle = frame.height == 0 ? .lineEnd(side) : .edge(side, 0)
      handles.append((handle, world(side, 0)))
    }
    if frame.stretchesVertically {
      handles.append((.edge(0, -1), world(0, -1)))
      handles.append((.edge(0, 1), world(0, 1)))
    }
    return handles
  }
  // With Shapes active, a drawing touch can start a line over an existing object. A navigating
  // finger or a pointer can grab the object's body to move it.
  func selectionHit(at point: Point, _ configuration: CanvasConfiguration,
    allowsShapeMove: Bool = false
  ) -> (
    handle: SelectionHandle, center: Point
  )? {
    guard let hit = bodyOrHandleHit(at: point, configuration) else { return nil }
    return configuration.tool == .shapes && hit.handle == .move && !allowsShapeMove ? nil : hit
  }
  private func bodyOrHandleHit(at point: Point, _ configuration: CanvasConfiguration) -> (
    handle: SelectionHandle, center: Point
  )? {
    let scale = (configuration.viewport?.scale ?? bounds.width / configuration.page.dimensions.x)
      * screenPointsPerViewPoint
    // A handle is only grabbed right at its dot, and never by more than a third of the shorter
    // side of the selection: on a small selection a fixed 24 pt radius used to cover almost all
    // of it, so a drag meant to move it resized it instead. Everything else inside moves it.
    func reach(_ width: Double, _ height: Double, _ points: Double) -> Double {
      let side = height > 0 ? min(width, height) : width
      return min(points / scale, max(8 / scale, side / 3))
    }
    if let frame = InkGestures.objectFrame(page: configuration.page, ids: configuration.selection) {
      let cornerReach = reach(frame.width, frame.height, 20)
      let hit = handlePoints(frame, scale: scale)
        .compactMap { handle -> (SelectionHandle, Point, Double)? in
          let limit: Double
          switch handle.0 {
          case .edge, .lineEnd: limit = reach(frame.width, frame.height, 12)
          case .rotate: limit = 24 / scale
          default: limit = cornerReach
          }
          let distance = point.distance(to: handle.1)
          return distance < limit ? (handle.0, handle.1, distance) : nil
        }
        .min { $0.2 < $1.2 }
      if let hit { return (hit.0, frame.center) }
      let dx = point.x - frame.center.x
      let dy = point.y - frame.center.y
      let lx = dx * cos(frame.rotation) + dy * sin(frame.rotation)
      let ly = -dx * sin(frame.rotation) + dy * cos(frame.rotation)
      let slack = frame.height > 0 ? 8 / scale : 16 / scale
      if abs(lx) <= frame.width / 2 + slack, abs(ly) <= frame.height / 2 + slack {
        return (.move, frame.center)
      }
      return nil
    }
    guard
      let bounds = InkGestures.selectionBounds(
        page: configuration.page, ids: configuration.selection)
    else { return nil }
    let center = Point(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2)
    let rotate = Point(center.x, bounds.y - 30 / scale)
    let corners = [
      Point(bounds.x, bounds.y), Point(bounds.x + bounds.width, bounds.y),
      Point(bounds.x, bounds.y + bounds.height),
      Point(bounds.x + bounds.width, bounds.y + bounds.height),
    ]
    let cornerReach = reach(bounds.width, bounds.height, 20)
    if point.distance(to: rotate) < 24 / scale { return (.rotate, center) }
    if corners.contains(where: { point.distance(to: $0) < cornerReach }) { return (.resize, center) }
    if InkGestures.selectionContains(point, page: configuration.page, ids: configuration.selection)
    {
      return (.move, center)
    }
    return nil
  }
  func accept(
    _ sample: Sample, time: TimeInterval = ProcessInfo.processInfo.systemUptime,
    allowsShapeMove: Bool = false
  ) {
    guard let configuration, !input.consumed else { return }
    if samples.isEmpty {
      let scale = configuration.viewport?.scale ?? bounds.width / configuration.page.dimensions.x
      input.shapeScale = max(0.0001, scale * screenPointsPerViewPoint)
    }
    var effective = configuration
    // With the text tool, a touch that lands on a text box takes hold of it: the box becomes the
    // selection and the same drag moves it, so there is no separate step of selecting it first.
    if samples.isEmpty, configuration.tool == .text, let onSelect = configuration.onSelectObject,
      selectionHit(at: sample.point, configuration) == nil,
      let box = configuration.page.texts.last(where: { $0.contains(sample.point) })
    {
      onSelect(box.id)
      // The owner's state reaches this view a moment later; the drag has to start now.
      self.configuration?.selection = [box.id]
      effective.selection = [box.id]
      input.grabbedText = true
    }
    if samples.isEmpty, Self.manipulatingTools.contains(effective.tool),
      !effective.selection.isEmpty,
      let hit = selectionHit(at: sample.point, effective, allowsShapeMove: allowsShapeMove)
    {
      input.selectionHandle = hit.handle
      input.moveStart = sample.point
      input.frame = InkGestures.objectFrame(page: effective.page, ids: effective.selection)
      input.selectionTransform = SelectionTransform(
        center: hit.center, axis: input.frame?.rotation ?? 0)
      #if os(iOS)
        dropPageCache(area: selectionArea())
      #else
        cachedPage = nil
      #endif
    }
    if let start = input.moveStart, var transform = input.selectionTransform {
      if start.distance(to: sample.point) * input.shapeScale < 2 {
        input.selectionTransform = SelectionTransform(center: transform.center, axis: transform.axis)
        samples = [sample]
        return
      }
      let frame = input.frame
      let center = transform.center
      let rotation = frame?.rotation ?? 0
      // Pointer in the object's own axes (origin at its center).
      func local(_ p: Point) -> Point {
        let dx = p.x - center.x
        let dy = p.y - center.y
        return Point(
          dx * cos(rotation) + dy * sin(rotation), -dx * sin(rotation) + dy * cos(rotation))
      }
      func world(_ p: Point) -> Point {
        Point(
          center.x + p.x * cos(rotation) - p.y * sin(rotation),
          center.y + p.x * sin(rotation) + p.y * cos(rotation))
      }
      let origin = local(start)
      let pointer = local(sample.point)
      let drag = Point(pointer.x - origin.x, pointer.y - origin.y)
      switch input.selectionHandle {
      case .move:
        input.moveDelta = Point(sample.point.x - start.x, sample.point.y - start.y)
        transform.translation = input.moveDelta
      case .resize:
        transform.scale = max(
          0.1,
          min(
            10,
            sample.point.distance(to: transform.center)
              / max(1, start.distance(to: transform.center))))
      case .rotate:
        var angle =
          atan2(sample.point.y - transform.center.y, sample.point.x - transform.center.x)
          - atan2(start.y - transform.center.y, start.x - transform.center.x)
        // Snap the object's final angle to 15° steps when it is within about 3° of one.
        let step = Double.pi / 12
        let target = rotation + angle
        let nearest = (target / step).rounded() * step
        if abs(target - nearest) < 0.05 { angle = nearest - rotation }
        transform.angle = angle
      case .corner(let sx, let sy):
        if let frame, frame.width > 0, frame.height > 0 {
          let anchor = Point(-sx * frame.width / 2, -sy * frame.height / 2)
          let corner = Point(sx * frame.width / 2, sy * frame.height / 2)
          let v = Point(corner.x - anchor.x, corner.y - anchor.y)
          let p = Point(corner.x + drag.x, corner.y + drag.y)
          let factor =
            ((p.x - anchor.x) * v.x + (p.y - anchor.y) * v.y) / (v.x * v.x + v.y * v.y)
          transform.scale = max(0.05, min(20, factor))
          // Keep the opposite corner where it was.
          let anchored = world(anchor)
          transform.translation = Point(
            (anchored.x - center.x) * (1 - transform.scale),
            (anchored.y - center.y) * (1 - transform.scale))
        }
      case .edge(let sx, let sy):
        if let frame {
          var shift = Point(0, 0)
          if sx != 0, frame.width > 0 {
            let width = max(7 / input.shapeScale, frame.width + sx * drag.x)
            transform.stretch.x = width / frame.width
            shift.x = sx * (width - frame.width) / 2
          }
          if sy != 0, frame.height > 0 {
            let height = max(7 / input.shapeScale, frame.height + sy * drag.y)
            transform.stretch.y = height / frame.height
            shift.y = sy * (height - frame.height) / 2
          }
          let moved = world(shift)
          transform.translation = Point(moved.x - center.x, moved.y - center.y)
        }
      case .lineEnd(let side):
        if let frame, frame.width > 0 {
          let offset = side * frame.width / 2
          let anchor = world(Point(-offset, 0))
          let pointer = world(Point(offset + drag.x, drag.y))
          let scale = input.shapeScale
          let target = shapeTargets(configuration, excluding: configuration.selection)?.line(
            .line, from: anchor, to: pointer, tolerance: 9 / scale, snapStart: false)
            ?? .dragged(.line, from: anchor, to: pointer, screenScale: scale, placeOnTap: false)
          if target.width * scale >= 2 {
            let heading = target.rotation + (side < 0 ? .pi : 0)
            let angle = heading - frame.rotation
            transform.angle = atan2(sin(angle), cos(angle))
            transform.scale = target.width / frame.width
            transform.translation = Point(target.center.x - center.x, target.center.y - center.y)
          }
        }
      }
      input.selectionTransform = transform
      samples = [sample]
      return
    }
    if let held = input.held, let start = input.resizeStart {
      let resized = InkGestures.resizeHeldShape(
        held, from: start, to: sample.point, snap: input.shapeSnap, tolerance: 9 / input.shapeScale)
      input.heldResized = resized
      samples = resized.samples
      predictedSamples = []
      return
    }
    var sample = sample
    input.lastRaw = sample.point
    if configuration.tool == .shapes, let first = samples.first {
      input.shapeExtent = max(input.shapeExtent, first.point.distance(to: sample.point))
    }
    // The pen path is steadied with a filter that trails the tip by a fraction of a point at the
    // default setting; the true end point is restored in finish() so the stroke still lands where
    // the tip lifted.
    if configuration.tool.isSteadied {
      if input.smoother == nil {
        let viewScale =
          configuration.viewport?.scale ?? bounds.width / configuration.page.dimensions.x
        input.smoother = InkSmoother(
          parameters: .init(stabilization: configuration.stabilization),
          scale: viewScale * screenPointsPerViewPoint)
      }
      sample.point = input.smoother?.advance(sample.point, at: time) ?? sample.point
    }
    if let edge = input.snapLine { sample.point = edge.project(sample.point) }
    samples.append(sample)
    if let model = configuration.widthModel {
      input.inkWidths.append(sample, base: configuration.width, model: model)
    }
    if configuration.tool == .eraser {
      // Mutated in place in `input`: a second reference would copy the whole index per hit.
      if input.eraseSession == nil {
        input.eraseSession = EraseSession(
          strokes: configuration.page.strokes, locked: configuration.page.coveredStrokeIDs)
      }
      let radius = configuration.width
      // Fill the gap to the previous sample so a quick swipe leaves no ink behind.
      let path = samples.count > 1
        ? Editing.sweep(
          [samples[samples.count - 2].point, sample.point],
          spacing: Editing.sweepSpacing(radius: radius))
        : [sample.point]
      input.cursor = sample.point
      if let area = input.eraseSession?.erase(
        along: path.dropFirst(path.count > 1 ? 1 : 0), radius: radius,
        mode: configuration.eraserMode, highlighterOnly: configuration.highlighterOnly)
      {
        patchCache(page: area)
        let a = viewPoint(Point(area.x, area.y))
        let b = viewPoint(Point(area.x + area.width, area.y + area.height))
        input.eraseDirty = input.eraseDirty.union(
          CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y)))
      }
    }
    updateScratchPreview()
    let shapeHold = configuration.holdToShape
      && (configuration.tool == .pen || configuration.tool == .highlighter
        || (configuration.tool == .shapes && configuration.shapePreset == nil))
    let loopHold = configuration.tool == .pen && configuration.onLoopHold != nil
    guard shapeHold || loopHold else { return }
    if let anchor = input.holdPoint, anchor.distance(to: sample.point) * input.shapeScale < 3 {
      return
    }
    input.holdPoint = sample.point
    input.holdDeadline = ContinuousClock.now.advanced(by: .milliseconds(450))
    guard input.holdTask == nil else { return }
    input.holdTask = Task { @MainActor [weak self] in
      while let deadline = self?.input.holdDeadline {
        do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
        guard let self, let configuration = self.configuration else { return }
        guard deadline == self.input.holdDeadline else { continue }
        self.input.holdTask = nil
        // A pen held still where it came down, on a loop drawn earlier, turns the loop into a
        // selection; the workspace decides whether there is such a loop.
        if loopHold, let onLoopHold = configuration.onLoopHold, let start = self.samples.first {
          let scale =
            configuration.viewport?.scale ?? self.bounds.width / configuration.page.dimensions.x
          let slop = 8 / scale
          if self.samples.allSatisfy({ $0.point.distance(to: start.point) < slop }),
            onLoopHold(start.point)
          {
            self.input.consumed = true
            self.input.gpuInkDirty = false
            self.metalInkClearNow()
            self.invalidateOverlay()
            self.samples = []
            self.predictedSamples = []
            self.invalidateCanvas()
            #if os(iOS)
              UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            #endif
            return
          }
        }
        guard shapeHold else { return }
        let raw = self.rawInk(configuration)
        guard let shape = self.cleanedShape(raw, configuration: configuration) else { return }
        self.input.held = shape
        self.input.gpuInkDirty = false
        self.metalInkClearNow()
        self.invalidateOverlay()
        self.input.resizeStart = self.input.lastRaw ?? self.samples.last?.point
        self.samples = shape.samples
        self.predictedSamples = []
        self.input.lastInkRect =
          self.viewRect(of: shape.samples, width: shape.width, in: configuration) ?? .null
        self.invalidateCanvas()
        #if os(iOS)
          UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
        return
      }
    }
  }
  // Moves a view-sized context into page/world coordinates and returns the visible world rect
  // together with the device resolution caches and live layers are rendered at.
  private func canvasSpace(_ c: CGContext, _ configuration: CanvasConfiguration) -> (
    cacheRect: CGRect, resolution: Double
  ) {
    let cacheRect: CGRect
    if let viewport = configuration.viewport {
      c.translateBy(x: viewport.offset.x, y: viewport.offset.y)
      c.scaleBy(x: viewport.scale, y: viewport.scale)
      let origin = viewport.documentPoint(Point(0, 0))
      cacheRect = CGRect(
        x: origin.x, y: origin.y, width: bounds.width / viewport.scale,
        height: bounds.height / viewport.scale)
    } else {
      let scale = bounds.width / configuration.page.dimensions.x
      c.scaleBy(x: scale, y: scale)
      cacheRect = CGRect(
        x: 0, y: 0, width: configuration.page.dimensions.x, height: configuration.page.dimensions.y)
    }
    let resolution = min(hypot(c.ctm.a, c.ctm.b), 4096 / max(cacheRect.width, cacheRect.height))
    return (cacheRect, resolution)
  }
  // The live pen stroke, drawn into the transparent overlay (iOS). Everything else about the page
  // is painted by `paint`.
  func paintOverlay(_ c: CGContext) {
    if tiled {
      paintPageOverlay(c)
      return
    }
    guard let configuration, configuration.tool == .pen, input.held == nil,
      input.moveStart == nil, !samples.isEmpty, bounds.width > 0, bounds.height > 0
    else {
      input.overlayInked = false
      return
    }
    input.overlayInked = true
    let (cacheRect, resolution) = canvasSpace(c, configuration)
    drawScratchPreview(c)
    if drawsInkOnGPU {
      // The metal view above draws the stroke itself; this layer only carries the preview.
      input.overlayInked = !input.scratchPreview.isEmpty
      return
    }
    if samples.count > 5 {
      paintLiveInk(configuration, in: c, rect: cacheRect, resolution: resolution)
    } else {
      PageRenderer.stroke(
        Stroke(
          samples: samples + predictedSamples, color: configuration.color,
          width: configuration.width, tool: .pen, style: configuration.style,
          tip: configuration.tip), in: c)
    }
  }
  // Whether the page is drawn in tiles instead of one bitmap.
  var tiled: Bool {
    #if os(iOS)
      tileView != nil
    #else
      false
    #endif
  }
  // The overlay of a page in tiles carries everything but the page, in one pass.
  private func paintPageOverlay(_ c: CGContext) {
    guard var configuration, bounds.width > 0, bounds.height > 0 else { return }
    if let transform = input.selectionTransform {
      configuration.page = InkGestures.transform(
        configuration.page, ids: configuration.selection, by: transform)
    }
    input.overlayInked =
      input.pendingStroke != nil || !configuration.searchHighlights.isEmpty
      || !configuration.selection.isEmpty || !samples.isEmpty || !input.scratchPreview.isEmpty
      || input.moveStart != nil || (configuration.tool == .eraser && input.cursor != nil)
    guard input.overlayInked else { return }
    c.saveGState()
    let (cacheRect, resolution) = canvasSpace(c, configuration)
    paintDynamic(configuration, c, cacheRect: cacheRect, resolution: resolution)
    c.restoreGState()
  }
  func buildsCacheInBackground(_ configuration: CanvasConfiguration) -> Bool {
    // A running gesture needs the cache now (the eraser patches it per sample).
    guard samples.isEmpty, input.moveStart == nil, input.selectionTransform == nil,
      configuration.tool != .eraser
    else { return false }
    return isHeavy(configuration.page)
  }
  // A page that takes long enough to draw that it is drawn in the background.
  func isHeavy(_ page: Page) -> Bool {
    var weight = page.images.count * 30_000 + page.texts.count * 500
    if page.backgroundPDF != nil { weight += 40_000 }
    for stroke in page.strokes {
      weight += stroke.samples.count
      if weight >= input.backgroundCacheThreshold { return true }
    }
    return weight >= input.backgroundCacheThreshold
  }
  func startCacheBuild(_ configuration: CanvasConfiguration, rect: CGRect, resolution: Double) {
    guard !input.cacheBuilding else { return }
    input.cacheBuilding = true
    let generation = input.cacheGeneration
    let page = configuration.page
    let assets = configuration.assets
    let viewport = configuration.viewport
    Task { @MainActor [weak self] in
      let rendered = await PageCacheWorker.shared.render(
        page, assets: assets, rect: rect, resolution: resolution, infinitePaper: viewport != nil)
      guard let self else { return }
      input.cacheBuilding = false
      if let rendered, generation == input.cacheGeneration {
        input.readyCache = ReadyCache(
          image: rendered.image, rect: rect, resolution: resolution, viewport: viewport,
          generation: generation)
      }
      // Either installs the result or, if the page changed meanwhile, starts the next build.
      invalidateCanvas()
    }
  }
  private func install(_ ready: ReadyCache, in c: CGContext) {
    let size = CGSize(
      width: ready.rect.width * ready.resolution, height: ready.rect.height * ready.resolution)
    guard let layer = CGLayer(c, size: size, auxiliaryInfo: nil), let context = layer.context
    else { return }
    // The layer context is y-down like the page; a bitmap's first row is its top.
    context.saveGState()
    context.translateBy(x: 0, y: size.height)
    context.scaleBy(x: 1, y: -1)
    context.draw(ready.image, in: CGRect(origin: .zero, size: size))
    context.restoreGState()
    context.scaleBy(x: ready.resolution, y: ready.resolution)
    context.translateBy(x: -ready.rect.minX, y: -ready.rect.minY)
    cachedPage = layer
    input.staleCache = nil
    input.cacheRect = ready.rect
    cachedResolution = ready.resolution
    cachedViewport = ready.viewport
  }
  func paint(_ configuration: CanvasConfiguration, _ c: CGContext, dirty: CGRect? = nil) {
    guard bounds.width > 0, bounds.height > 0 else { return }
    var configuration = configuration
    if let transform = input.selectionTransform {
      configuration.page = InkGestures.transform(
        configuration.page, ids: configuration.selection, by: transform)
    }
    c.saveGState()
    // While inking only a few points change per frame; clipping keeps the page blit and
    // the white fill proportional to the stroke tail instead of the whole screen.
    if let dirty, dirty != bounds { c.clip(to: dirty) }
    c.setFillColor(CGColor(gray: 1, alpha: 1))
    c.fill(bounds)
    let (cacheRect, resolution) = canvasSpace(c, configuration)
    // Cache the visible world at device resolution, including negative coordinates on a whiteboard.
    if cachedPage != nil
      && (abs(resolution - cachedResolution) > 0.001 || cachedViewport != configuration.viewport)
    {
      cachedPage = nil
    }
    if cachedPage == nil, let ready = input.readyCache {
      input.readyCache = nil
      if ready.generation == input.cacheGeneration, ready.rect == cacheRect,
        abs(ready.resolution - resolution) <= 0.001, ready.viewport == configuration.viewport
      {
        install(ready, in: c)
      }
    }
    if cachedPage == nil, buildsCacheInBackground(configuration) {
      startCacheBuild(configuration, rect: cacheRect, resolution: resolution)
      // The previous cache stands in until the new one is ready: a stale page is better than a
      // blank one, and a lower resolution one is just a soft page for a moment.
      if let stale = input.staleCache { c.draw(stale, in: input.cacheRect) }
    } else if cachedPage == nil,
      let layer = CGLayer(
        c, size: CGSize(width: cacheRect.width * resolution, height: cacheRect.height * resolution),
        auxiliaryInfo: nil), let context = layer.context
    {
      context.scaleBy(x: resolution, y: resolution)
      context.translateBy(x: -cacheRect.minX, y: -cacheRect.minY)
      var background = configuration.page
      if configuration.tool == .eraser, !samples.isEmpty, let session = input.eraseSession {
        background.strokes = session.strokes
      }
      if input.moveStart != nil {
        background.strokes.removeAll { configuration.selection.contains($0.id) }
        background.images.removeAll { configuration.selection.contains($0.id) }
        background.texts.removeAll { configuration.selection.contains($0.id) }
      }
      PageRenderer.render(
        background, assets: configuration.assets, in: context,
        paperBounds: configuration.viewport == nil ? nil : cacheRect)
      cachedPage = layer
      input.staleCache = nil
      input.cacheRect = cacheRect
      cachedResolution = resolution
      cachedViewport = configuration.viewport
    }
    if let cachedPage { c.draw(cachedPage, in: cacheRect) }
    paintDynamic(configuration, c, cacheRect: cacheRect, resolution: resolution)
    c.restoreGState()
  }
  // Everything on a page that is not the page itself: the stroke that has just been lifted, search
  // hits, objects being moved, the live stroke, the eraser's reach and the selection. The page
  // context is already in page units. On a page drawn in tiles this is all the view draws.
  func paintDynamic(
    _ configuration: CanvasConfiguration, _ c: CGContext, cacheRect: CGRect, resolution: Double
  ) {
    if let pending = input.pendingStroke {
      if configuration.page.strokes.contains(where: { $0.id == pending.id }) {
        input.pendingStroke = nil
      } else {
        PageRenderer.stroke(pending, in: c)
      }
    }
    c.setFillColor(CGColor(red: 1, green: 0.8, blue: 0.1, alpha: 0.25))
    for r in configuration.searchHighlights {
      c.fill(CGRect(x: r.x, y: r.y, width: r.width, height: r.height))
    }
    if input.moveStart != nil {
      var moving = configuration.page
      moving.strokes.removeAll { !configuration.selection.contains($0.id) }
      moving.images.removeAll { !configuration.selection.contains($0.id) }
      moving.texts.removeAll { !configuration.selection.contains($0.id) }
      PageRenderer.render(moving, assets: configuration.assets, in: c, includeBackground: false)
    }
    if tiled || !drawsInkInOverlay { drawScratchPreview(c) }
    if !samples.isEmpty {
      if configuration.tool == .lasso && input.moveStart == nil {
        c.setStrokeColor(ThemeStore.shared.cgColor(.accent))
        c.setLineWidth(1)
        c.setLineDash(phase: 0, lengths: [5, 4])
        c.addLines(between: samples.map { CGPoint(x: $0.point.x, y: $0.point.y) })
        c.strokePath()
      } else if configuration.tool == .shapes, configuration.shapePreset != nil {
        if let preview = input.guidedPreview { PageRenderer.stroke(preview, in: c) }
      } else if configuration.tool == .tape {
        // The strip as it will lie, so nothing shifts when the pen lifts.
        if let strip = configuration.tapeStrip(along: samples) { PageRenderer.stroke(strip, in: c) }
      } else if [.pen, .highlighter, .shapes].contains(configuration.tool) {
        if let held = input.heldResized ?? input.held {
          // Preview the committed shape itself so nothing shifts when the pen lifts.
          PageRenderer.stroke(held, in: c)
        } else if configuration.tool == .pen, input.held == nil, liveInkIsInAnotherView {
          // The overlay view shows the live stroke.
        } else if configuration.tool == .pen, input.held == nil, samples.count > 5 {
          paintLiveInk(configuration, in: c, rect: cacheRect, resolution: resolution)
        } else {
          PageRenderer.stroke(
            Stroke(
              samples: configuration.straightHighlight
                ? [samples[0], predictedSamples.last ?? samples[samples.count - 1]]
                : samples + predictedSamples,
              color: configuration.color,
              width: configuration.width, tool: configuration.tool, style: configuration.style,
              tip: configuration.tip),
            in: c
          )
        }
      }
    }
    if configuration.tool == .eraser, let cursor = input.cursor {
      let scale = configuration.viewport?.scale ?? bounds.width / configuration.page.dimensions.x
      // Never too small to see: a hairline eraser still shows where it is.
      let radius = max(configuration.width, 3 / (scale * screenPointsPerViewPoint))
      let ring = CGRect(x: cursor.x - radius, y: cursor.y - radius, width: radius * 2, height: radius * 2)
      c.setFillColor(CGColor(gray: 0.5, alpha: 0.14))
      c.fillEllipse(in: ring)
      c.setStrokeColor(CGColor(gray: 0.25, alpha: 0.75))
      c.setLineWidth(min(1.2 / scale, radius / 3))
      c.strokeEllipse(in: ring)
    }
    c.setLineDash(phase: 0, lengths: [4, 3])
    c.setStrokeColor(ThemeStore.shared.cgColor(.accent))
    c.setLineWidth(1)
    if !configuration.selection.isEmpty {
      let scale = (configuration.viewport?.scale ?? bounds.width / configuration.page.dimensions.x)
        * screenPointsPerViewPoint
      c.setLineWidth(1.5 / scale)
      c.setFillColor(ThemeStore.shared.cgColor(.sheet))
      func dot(_ point: Point, _ diameter: Double) {
        let circle = CGRect(
          x: point.x - diameter / 2 / scale, y: point.y - diameter / 2 / scale,
          width: diameter / scale, height: diameter / scale)
        c.fillEllipse(in: circle)
        c.strokeEllipse(in: circle)
      }
      if let frame = InkGestures.objectFrame(page: configuration.page, ids: configuration.selection)
      {
        c.saveGState()
        c.translateBy(x: frame.center.x, y: frame.center.y)
        c.rotate(by: frame.rotation)
        if frame.height > 0 {
          c.stroke(CGRect(x: -frame.width / 2, y: -frame.height / 2, width: frame.width, height: frame.height))
        }
        c.restoreGState()
        c.setLineDash(phase: 0, lengths: [])
        let handles = handlePoints(frame, scale: scale)
        if let rotate = handles.first(where: { $0.0 == .rotate })?.1 {
          let top = Point(
            frame.center.x + (frame.stretchesVertically ? frame.height / 2 : 0) * sin(frame.rotation),
            frame.center.y - (frame.stretchesVertically ? frame.height / 2 : 0) * cos(frame.rotation))
          c.move(to: CGPoint(x: top.x, y: top.y))
          c.addLine(to: CGPoint(x: rotate.x, y: rotate.y))
          c.strokePath()
        }
        for (handle, point) in handles {
          switch handle {
          case .rotate: dot(point, 13)
          case .edge:
            let side = 8 / scale
            let rect = CGRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side)
            c.setFillColor(ThemeStore.shared.cgColor(.accent))
            c.fill(rect)
            c.setFillColor(ThemeStore.shared.cgColor(.sheet))
          case .lineEnd: dot(point, 10)
          default: dot(point, 11)
          }
        }
      } else if let b = InkGestures.selectionBounds(
        page: configuration.page, ids: configuration.selection)
      {
        c.stroke(CGRect(x: b.x, y: b.y, width: b.width, height: b.height))
        c.setLineDash(phase: 0, lengths: [])
        let center = Point(b.x + b.width / 2, b.y + b.height / 2)
        let rotate = Point(center.x, b.y - 30 / scale)
        c.move(to: CGPoint(x: center.x, y: b.y))
        c.addLine(to: CGPoint(x: rotate.x, y: rotate.y))
        c.strokePath()
        for point in [
          Point(b.x, b.y), Point(b.x + b.width, b.y), Point(b.x, b.y + b.height),
          Point(b.x + b.width, b.y + b.height), rotate,
        ] { dot(point, 10) }
      }
    }
  }
  // Whether the pen's live stroke is drawn by another view than the one being painted: the GPU
  // view above a page in tiles, the ink overlay above a page that is one bitmap.
  private var liveInkIsInAnotherView: Bool {
    #if os(iOS)
      tiled ? drawsInkOnGPU : drawsInkInOverlay
    #else
      false
    #endif
  }
#if os(iOS)
  // Window coordinates ↔ document points, for the ruler: the page's own transform takes care of
  // the zoom and of a page that is scrolled.
  func windowPointsPerDocumentPoint() -> Double {
    let a = convert(viewPoint(Point(0, 0)), to: nil)
    let b = convert(viewPoint(Point(1, 0)), to: nil)
    return max(0.0001, hypot(b.x - a.x, b.y - a.y))
  }
  func documentPoint(fromWindow point: CGPoint) -> Point {
    let v = convert(point, from: nil)
    if let viewport = configuration?.viewport {
      return viewport.documentPoint(Point(Double(v.x), Double(v.y)))
    }
    let scale = bounds.width / max(1, configuration?.page.dimensions.x ?? 1)
    return Point(Double(v.x) / scale, Double(v.y) / scale)
  }
  // The ruler's edge a stroke starting at this touch runs along, in document points.
  private func rulerEdge(beside touch: UITouch) -> RulerEdge? {
    let point = convert(touch.location(in: self), to: nil)
    guard let edge = RulerController.of(window)?.snapEdge(nearWindowPoint: point) else { return nil }
    return RulerEdge(
      documentPoint(fromWindow: CGPoint(x: edge.a.x, y: edge.a.y)),
      documentPoint(fromWindow: CGPoint(x: edge.b.x, y: edge.b.y)))
  }
  // The laser pointer: the touch is followed in window coordinates by the overlay; nothing is
  // recorded as a stroke. `start` and `finishStroke` count the touch as any other, so Settings sees it.
  private func laserBegan(_ touch: UITouch, _ configuration: CanvasConfiguration) {
    guard let window else { return }
    let point = convert(touch.location(in: self), to: nil)
    LaserPointerView.overlay(in: window).begin(at: point, color: configuration.laserColor)
  }
  private func laserMoved(_ touch: UITouch, with event: UIEvent?) {
    guard let window else { return }
    let collected = event?.coalescedTouches(for: touch) ?? []
    let points = (collected.isEmpty ? [touch] : collected).map {
      convert($0.location(in: self), to: nil)
    }
    let predicted = event?.predictedTouches(for: touch)?.last.map {
      convert($0.location(in: self), to: nil)
    }
    LaserPointerView.overlay(in: window).move(to: points, predicted: predicted)
  }
  private func laserHover(at point: CGPoint?) {
    guard let window, configuration?.tool == .laser else { return }
    LaserPointerView.overlay(in: window).hover(at: point)
  }
  private func endLaser() {
    window.map { LaserPointerView.overlay(in: $0).end() }
  }
#else
  private func endLaser() {}
#endif

  fileprivate func rawInk(_ configuration: CanvasConfiguration) -> Stroke {
    var ink = samples
    if configuration.tool.isSteadied, let raw = input.lastRaw, let last = ink.last,
      raw != last.point
    {
      let end = input.snapLine?.project(raw) ?? raw
      ink.append(Sample(point: end, pressure: last.pressure, altitude: last.altitude))
    }
    return Stroke(
      samples: ink, color: configuration.color, width: configuration.width,
      tool: configuration.tool, style: configuration.style,
      tip: configuration.style == .fountain && configuration.tool == .pen ? configuration.tip : nil)
  }

  private func shapeTargets(
    _ configuration: CanvasConfiguration, excluding ids: Set<UUID> = []
  ) -> ShapeSnap? {
    guard configuration.snapShapes else { return nil }
    if input.shapeSnap == nil { input.shapeSnap = ShapeSnap(page: configuration.page, excluding: ids) }
    return input.shapeSnap
  }

  private func guidedShape(
    _ preset: ShapeChoice, from start: Point, to end: Point, configuration: CanvasConfiguration,
    isTap: Bool
  ) -> Stroke {
    let kind = preset.kind
    let spec: ShapeSpec
    if !isTap, kind.isLinear, let targets = shapeTargets(configuration) {
      spec = targets.line(kind, from: start, to: end, tolerance: 9 / input.shapeScale)
    } else {
      spec = .dragged(kind, from: start, to: end, screenScale: input.shapeScale,
        placeOnTap: isTap, equalSides: preset.equalSides)
    }
    if kind.isSticker { return .sticker(spec) }
    let filled = configuration.fillShapes && kind.isClosed && configuration.shapeFillOpacity > 0
    return .shape(spec, color: configuration.color, width: configuration.width,
      fill: filled ? configuration.color : nil, fillOpacity: filled ? configuration.shapeFillOpacity : nil)
  }

  private func cleanedShape(_ raw: Stroke, configuration: CanvasConfiguration) -> Stroke? {
    guard var shape = InkGestures.recognizedShape(raw, screenScale: input.shapeScale,
      fillClosed: configuration.fillShapes && configuration.shapeFillOpacity > 0) else { return nil }
    if shape.fillColor != nil { shape.fillOpacity = configuration.shapeFillOpacity }
    if let kind = shape.shape?.kind, kind.isLinear, let targets = shapeTargets(configuration),
      let a = raw.samples.first?.point, let b = raw.samples.last?.point
    {
      // For a hook-ended arrow the second outline point is the tip. Its last sample is a barb.
      let end = kind == .arrow ? shape.samples[1].point : b
      shape.reshape(targets.line(kind, from: a, to: end, tolerance: 9 / input.shapeScale))
    } else if shape.shape == nil, shape.samples.first?.point != shape.samples.last?.point,
      let targets = shapeTargets(configuration)
    {
      shape = targets.attachOpenPath(shape, tolerance: 9 / input.shapeScale)
    }
    return shape
  }

  func finish() {
    guard let configuration, let first = samples.first else {
      samples = []
      return
    }
    input.holdTask?.cancel()
    if let transform = input.selectionTransform {
      if abs(transform.scale - 1) > 0.001 || abs(transform.angle) > 0.001 || transform.isStretched
        || hypot(transform.translation.x, transform.translation.y) > 0.5
      {
        if let onTransform = configuration.onTransformSelection {
          onTransform(transform)
        } else {
          configuration.onTranslateSelection?(transform.translation)
        }
      } else if !input.grabbedText {
        configuration.onSelectionMenu?()
      }
      resetInput()
      return
    }
    switch configuration.tool {
    case .pen, .highlighter, .shapes, .calculator:
      // A held shape is committed exactly as previewed, with its spec so it stays editable. It
      // must not go through the path below: stabilization would append the raw pen-up point and
      // draw a stray line from the end of the shape to wherever the pen was lifted.
      if let shape = input.heldResized ?? input.held {
        input.pendingStroke = shape
        configuration.onStroke(shape)
        break
      }
      var stroke = rawInk(configuration)
      if configuration.tool == .shapes, let last = samples.last {
        let isTap = input.shapeExtent * input.shapeScale < 7
        if isTap, let id = InkGestures.objectID(at: first.point, page: configuration.page,
          tolerance: 9 / input.shapeScale, shapesOnly: true), let select = configuration.onSelectObject
        {
          select(id)
          break
        }
        if let preset = configuration.shapePreset {
          stroke = guidedShape(preset, from: first.point, to: last.point,
            configuration: configuration, isTap: isTap)
        } else if isTap {
          configuration.onTap(first.point)
          break
        } else if let shape = cleanedShape(stroke, configuration: configuration) {
          stroke = shape
        } else {
          stroke.tool = .pen
        }
      }
      if configuration.tool == .highlighter && configuration.straightHighlight,
        let last = stroke.samples.last
      {
        stroke.samples = [first, last]
      }
      // Set here, not by the owner, so the stroke on the page equals `pendingStroke` and goes
      // into the page cache without a redraw.
      stroke.calculator = configuration.calculator && configuration.tool == .pen
      input.pendingStroke = stroke
      configuration.onStroke(stroke)
    case .tape:
      // A drag lays a strip; a tap peels the strip under it back, or covers it again.
      let scale = configuration.viewport?.scale ?? bounds.width / configuration.page.dimensions.x
      let extent = samples.reduce(0) { max($0, $1.point.distance(to: first.point)) }
      if extent * scale >= 8, let strip = configuration.tapeStrip(along: samples) {
        input.pendingStroke = strip
        configuration.onStroke(strip)
      } else {
        configuration.onTap(first.point)
      }
    case .eraser, .lasso: configuration.onGesture(samples.map(\.point))
    case .laser: break
    case .text, .image, .elements: configuration.onTap(first.point)
    case .readOnly:
      if let last = samples.last, first.point.distance(to: last.point) < 5 {
        configuration.onTap(first.point)
      }
    }
    resetInput()
  }
  private func paintLiveInk(
    _ configuration: CanvasConfiguration, in c: CGContext, rect: CGRect, resolution: Double
  ) {
    if input.liveRect != rect || abs(input.liveResolution - resolution) > 0.001 {
      input.liveLayer = nil
      input.bakedThrough = 0
    }
    if input.liveLayer == nil {
      input.liveLayer = CGLayer(
        c, size: CGSize(width: rect.width * resolution, height: rect.height * resolution),
        auxiliaryInfo: nil)
      input.liveRect = rect
      input.liveResolution = resolution
      if let context = input.liveLayer?.context {
        context.scaleBy(x: resolution, y: resolution)
        context.translateBy(x: -rect.minX, y: -rect.minY)
      }
    }
    guard let layer = input.liveLayer, let context = layer.context else {
      PageRenderer.stroke(
        Stroke(
          samples: samples + predictedSamples, color: configuration.color,
          width: configuration.width, tool: .pen, style: configuration.style,
          tip: configuration.tip), in: c)
      return
    }
    let plan = LiveInkPlan(
      count: samples.count, bakedThrough: input.bakedThrough, firstPending: input.estimates.earliest)
    if !plan.bake.isEmpty {
      PageRenderer.smoothInkSegments(
        samples, range: plan.bake, color: configuration.color,
        width: configuration.width, style: configuration.style, in: context,
        widths: input.inkWidths.widths)
      input.renderedSegments += plan.bake.count
    }
    input.bakedThrough = plan.bakedThrough
    c.draw(layer, in: rect)
    let tail = Array(samples[plan.tailStart...]) + predictedSamples
    // The tail starts at an already-baked sample to preserve its midpoint tangent.
    var tailWidths: [Double]?
    if let model = configuration.widthModel, input.inkWidths.widths.count == samples.count {
      var state = input.inkWidths.state
      tailWidths =
        Array(input.inkWidths.widths[plan.tailStart...])
        + predictedSamples.map { model.advance(&state, sample: $0, base: configuration.width) }
    }
    PageRenderer.smoothInkSegments(
      tail, range: plan.tailFirstSegment..<tail.count, color: configuration.color,
      width: configuration.width, style: configuration.style, in: c, finish: true,
      widths: tailWidths)
    input.renderedSegments += max(0, tail.count - plan.tailFirstSegment)
  }
}

#if os(iOS)
  // Each paper has its own native zoom surface. The outer scroll view remains responsible for paging.
  @MainActor final class NotebookZoomScrollView: UIScrollView {
    var allowsZoom = true
    var onBoundsChange: (() -> Void)?
    private var laidOutSize = CGSize.zero
    // SwiftUI only calls `updateUIViewController` when its own state changes. When the app comes
    // back from the background the scroll view can be resized afterwards (rotation, safe area,
    // split view), which would leave the paper off-centre until the next page switch.
    override func layoutSubviews() {
      super.layoutSubviews()
      guard bounds.size != laidOutSize else { return }
      laidOutSize = bounds.size
      onBoundsChange?()
    }
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
      if gestureRecognizer === panGestureRecognizer || gestureRecognizer === pinchGestureRecognizer,
        !PalmGuard.shared.allowsGesture()
      {
        return false
      }
      if gestureRecognizer === panGestureRecognizer {
        guard zoomScale > minimumZoomScale + 0.01 else { return false }
        let velocity = panGestureRecognizer.velocity(in: self)
        let horizontal = abs(velocity.x) > abs(velocity.y)
        let lowEdge = horizontal ? -contentInset.left : -contentInset.top
        let highEdge =
          horizontal
          ? contentSize.width - bounds.width + contentInset.right
          : contentSize.height - bounds.height + contentInset.bottom
        let position = horizontal ? contentOffset.x : contentOffset.y
        let delta = horizontal ? velocity.x : velocity.y
        // Outward gestures at an edge go to the parent, so paging also works while zoomed.
        if (position <= lowEdge + 1 && delta > 0) || (position >= highEdge - 1 && delta < 0) {
          return false
        }
      }
      return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
  }

  struct ZoomableNotebookPage<Content: View>: UIViewControllerRepresentable {
    let contentSize: CGSize
    let viewportSize: CGSize
    let pencilOnly: Bool
    let zoomEnabled: Bool
    var initialZoom: Double = 1
    var onZoomChange: (Double) -> Void = { _ in }
    @ViewBuilder var content: () -> Content

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIViewController(context: Context) -> UIViewController {
      let controller = UIViewController()
      let scroll = context.coordinator.scroll
      scroll.delegate = context.coordinator
      scroll.onBoundsChange = { [weak coordinator = context.coordinator] in
        coordinator?.centerPaper()
      }
      scroll.minimumZoomScale = 1
      scroll.maximumZoomScale = 6
      scroll.showsHorizontalScrollIndicator = false
      scroll.showsVerticalScrollIndicator = false
      scroll.backgroundColor = .clear
      scroll.bounces = false
      scroll.bouncesZoom = true
      scroll.contentInsetAdjustmentBehavior = .never
      scroll.pinchGestureRecognizer?.allowedTouchTypes = [
        NSNumber(value: UITouch.TouchType.direct.rawValue)
      ]
      controller.view = scroll
      scroll.addGestureRecognizer(TouchObserver())
      let host = UIHostingController(rootView: content())
      host.view.backgroundColor = .clear
      controller.addChild(host)
      scroll.addSubview(host.view)
      host.didMove(toParent: controller)
      context.coordinator.host = host
      return controller
    }
    func updateUIViewController(_ controller: UIViewController, context: Context) {
      let coordinator = context.coordinator
      coordinator.onZoomChange = onZoomChange
      coordinator.updating = true
      defer { coordinator.updating = false }
      coordinator.host?.rootView = content()
      let scroll = coordinator.scroll
      scroll.allowsZoom = zoomEnabled
      scroll.pinchGestureRecognizer?.isEnabled = zoomEnabled
      scroll.panGestureRecognizer.allowedTouchTypes = [
        NSNumber(value: UITouch.TouchType.direct.rawValue)
      ]
      scroll.panGestureRecognizer.minimumNumberOfTouches = pencilOnly ? 1 : 2
      if coordinator.paperSize != contentSize || coordinator.viewportSize != viewportSize {
        let scale = coordinator.paperSize == .zero ? initialZoom : Double(scroll.zoomScale)
        scroll.setZoomScale(1, animated: false)
        coordinator.paperSize = contentSize
        coordinator.viewportSize = viewportSize
        coordinator.host?.view.frame = CGRect(origin: .zero, size: contentSize)
        scroll.contentSize = contentSize
        coordinator.centerPaper()
        scroll.setZoomScale(min(6, max(1, scale)), animated: false)
        scroll.contentOffset = CGPoint(x: -scroll.contentInset.left, y: -scroll.contentInset.top)
        coordinator.centerPaper()
      }
    }
    @MainActor final class Coordinator: NSObject, UIScrollViewDelegate {
      let scroll = NotebookZoomScrollView()
      var host: UIHostingController<Content>?
      var paperSize = CGSize.zero
      var viewportSize = CGSize.zero
      var onZoomChange: (Double) -> Void = { _ in }
      var updating = false
      weak var pagingScroll: UIScrollView?
      var pagingPanEnabled = true
      func viewForZooming(in scrollView: UIScrollView) -> UIView? { host?.view }
      func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        guard !updating else { return }
        var ancestor = scrollView.superview
        while let view = ancestor {
          if let outer = view as? UIScrollView {
            pagingScroll = outer
            pagingPanEnabled = outer.panGestureRecognizer.isEnabled
            outer.panGestureRecognizer.isEnabled = false
            break
          }
          ancestor = view.superview
        }
      }
      func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerPaper()
        if !updating { onZoomChange(Double(scrollView.zoomScale)) }
      }
      func scrollViewDidEndZooming(
        _ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat
      ) {
        if !updating {
          pagingScroll?.panGestureRecognizer.isEnabled = pagingPanEnabled
          pagingScroll = nil
        }
        func refresh(_ view: UIView) {
          if let canvas = view as? DrawingView {
            canvas.contentScaleFactor = UIScreen.main.scale * min(4, scrollView.zoomScale)
            canvas.cachedPage = nil
            canvas.setNeedsDisplay()
          }
          for child in view.subviews { refresh(child) }
        }
        if let view { refresh(view) }
      }
      // The paper is centred with content insets rather than by moving the view: the inset
      // grows smoothly from "centred" to a fixed margin as the page outgrows the screen, so
      // zooming never jumps, and a margin stays around the page so its top edge can be pulled
      // out from under the toolbar and zoomed at like any other part.
      func centerPaper() {
        let size = scroll.bounds.size == .zero ? viewportSize : scroll.bounds.size
        let content = scroll.contentSize
        guard size.width > 0, size.height > 0 else { return }
        let sideMargin: CGFloat = 28
        let topMargin: CGFloat = 64
        let bottomMargin: CGFloat = 28
        let insetX = max(sideMargin, (size.width - content.width) / 2)
        let spareY = (size.height - content.height) / 2
        let inset = UIEdgeInsets(
          top: max(topMargin, spareY), left: insetX, bottom: max(bottomMargin, spareY),
          right: insetX)
        if scroll.contentInset != inset { scroll.contentInset = inset }
        // A page that fits stays exactly centred; a larger one keeps the offset UIKit chose.
        var offset = scroll.contentOffset
        if content.width <= size.width { offset.x = -insetX }
        if content.height <= size.height { offset.y = -spareY }
        if offset != scroll.contentOffset { scroll.contentOffset = offset }
        scroll.accessibilityValue = tr("Zoom \(Int(scroll.zoomScale * 100)) percent")
        scroll.accessibilityIdentifier = "notebookZoomSurface"
      }
    }
  }
#endif
