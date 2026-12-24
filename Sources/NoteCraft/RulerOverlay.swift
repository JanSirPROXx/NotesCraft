#if os(iOS)
  import NoteCraftCore
  import SwiftUI
  import UIKit

  // The ruler is a translucent strip laid over the window, like the laser pointer: it is not part
  // of the page, so it stays where it is while the paper scrolls, and nothing is stored. One finger
  // moves it, two fingers turn it (stopping at 0, 45 and 90 degrees with a tick). Pencil never
  // touches it: the writing hand does not move it, and nothing moves it while Pencil is down.
  //
  // Strokes that start beside one of its long edges are laid along that edge (`snapEdge`, used by
  // `DrawingView`), so the ink and the ruler are the same line.
  @MainActor final class RulerController {
    // One ruler per window: two windows next to each other can each have one.
    private static let shown = NSMapTable<UIWindow, RulerController>.weakToStrongObjects()
    static func of(_ window: UIWindow?) -> RulerController? {
      window.flatMap { shown.object(forKey: $0) }
    }
    private let ruler: RulerView
    private let observer: RulerTouchObserver

    // Lays the ruler on the window, in its middle at zero degrees, at the scale of the page under it.
    init(in window: UIWindow) {
      ruler = RulerView(frame: window.bounds)
      ruler.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      observer = RulerTouchObserver(ruler: ruler)
      window.addSubview(ruler)
      window.addGestureRecognizer(observer)
      ruler.midpoint = CGPoint(x: window.bounds.midX, y: window.bounds.midY)
      Self.shown.setObject(self, forKey: window)
      refreshScale()
    }
    func remove() {
      if let window = ruler.window, Self.of(window) === self { Self.shown.removeObject(forKey: window) }
      observer.view?.removeGestureRecognizer(observer)
      ruler.removeFromSuperview()
      PalmGuard.shared.rulerIsHeld = false
    }

    // Asks the page under the middle of the ruler for its scale, so its ticks show real centimetres
    // at the zoom the page is seen at. Called when it is shown, let go of, and after the page zoomed.
    func refreshScale() {
      guard let window = ruler.window else { return }
      var view = window.hitTest(ruler.midpoint, with: nil)
      while let current = view, !(current is DrawingView) { view = current.superview }
      if let page = view as? DrawingView {
        ruler.scale = page.windowPointsPerDocumentPoint()
      }
    }

    // Whether a finger at this window point is on the ruler (it then moves the ruler, never inks).
    func covers(windowPoint point: CGPoint) -> Bool { ruler.contains(point) }

    // The long edge of the ruler a stroke starting at this window point runs along, in window
    // coordinates; nil when the point is not beside an edge.
    func snapEdge(nearWindowPoint point: CGPoint) -> RulerEdge? { ruler.edge(near: point, within: 18) }
  }

  // The ruler of an open document. Being part of the document's view it knows its window, and the
  // ruler goes when the document does: another tab, the library or a closed window has none.
  struct RulerHost: UIViewRepresentable {
    var shown: Bool
    var zoom: Double

    @MainActor final class Probe: UIView {
      var shown = false
      private var controller: RulerController?
      override func didMoveToWindow() {
        super.didMoveToWindow()
        apply()
      }
      func apply() {
        if shown, let window {
          if controller == nil { controller = RulerController(in: window) }
        } else {
          controller?.remove()
          controller = nil
        }
      }
      func zoomed() { controller?.refreshScale() }
    }
    final class Coordinator { var zoom = 0.0 }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> Probe {
      let probe = Probe()
      probe.isUserInteractionEnabled = false
      return probe
    }
    func updateUIView(_ probe: Probe, context: Context) {
      probe.shown = shown
      probe.apply()
      if context.coordinator.zoom != zoom {
        context.coordinator.zoom = zoom
        // The page is laid out at its new size after this update.
        Task { probe.zoomed() }
      }
    }
    static func dismantleUIView(_ probe: Probe, coordinator: Coordinator) {
      probe.shown = false
      probe.apply()
    }
  }

  @MainActor final class RulerView: UIView {
    static let bodyHeight: CGFloat = 60
    // The ruler goes on a little beyond its first and last mark, as a real one does.
    static let margin: CGFloat = 14
    var midpoint = CGPoint.zero {
      didSet {
        // Its middle stays in the window, so it can always be reached again.
        let area = bounds.insetBy(dx: min(30, bounds.width / 2), dy: min(30, bounds.height / 2))
        midpoint = CGPoint(
          x: min(max(midpoint.x, area.minX), area.maxX), y: min(max(midpoint.y, area.minY), area.maxY))
        placeRotor()
      }
    }
    override func layoutSubviews() {
      super.layoutSubviews()
      // The window was made smaller (Split View, Stage Manager).
      let place = midpoint
      midpoint = place
    }
    // Radians, measured as the x axis of the ruler turns from the horizontal (y points down).
    var angle = 0.0 {
      didSet {
        placeRotor()
        showDegrees()
      }
    }
    // Window points per PDF point of the page under the ruler.
    var scale = 1.0 {
      didSet {
        guard abs(scale - oldValue) > 0.0001 else { return }
        rebuildScale()
      }
    }
    private let unit = RulerUnit.current
    private let rotor = CALayer()
    private let body = CAShapeLayer()
    private let ticks = CAShapeLayer()
    private var labels: [CATextLayer] = []
    private let bubble = CATextLayer()
    private var bubbleTask: Task<Void, Never>?

    override init(frame: CGRect) {
      super.init(frame: frame)
      isUserInteractionEnabled = false
      backgroundColor = .clear
      isAccessibilityElement = true
      accessibilityIdentifier = "ruler"
      accessibilityLabel = tr("Ruler")
      layer.addSublayer(rotor)
      rotor.addSublayer(body)
      rotor.addSublayer(ticks)
      body.lineWidth = 0.75
      ticks.fillColor = nil
      ticks.lineWidth = 0.9
      applyColors()
      registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (ruler: RulerView, _) in
        ruler.applyColors()
        ruler.rebuildScale()
      }
      bubble.fontSize = 15
      bubble.font = UIFont.monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
      bubble.alignmentMode = .center
      bubble.foregroundColor = UIColor.white.cgColor
      bubble.backgroundColor = UIColor(white: 0, alpha: 0.6).cgColor
      bubble.cornerRadius = 8
      bubble.contentsScale = UIScreen.main.scale
      bubble.opacity = 0
      layer.addSublayer(bubble)
      rotor.bounds = .zero
      rebuildScale()
      placeRotor()
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    // Layers keep a plain colour: it is chosen again when the app turns light or dark.
    private func applyColors() {
      let dark = traitCollection.userInterfaceStyle == .dark
      body.fillColor = (dark ? UIColor(white: 0.18, alpha: 0.62) : UIColor(white: 1, alpha: 0.55)).cgColor
      body.strokeColor = (dark ? UIColor(white: 1, alpha: 0.3) : UIColor(white: 0, alpha: 0.25)).cgColor
      ticks.strokeColor = (dark ? UIColor(white: 1, alpha: 0.7) : UIColor(white: 0, alpha: 0.6)).cgColor
    }

    // The box around the ruler as it lies, not the window it is drawn in.
    override var accessibilityFrame: CGRect {
      get {
        let (c, s) = (abs(cos(angle)), abs(sin(angle)))
        let full = length + 2 * Self.margin
        let (width, height) = (full * c + Self.bodyHeight * s, full * s + Self.bodyHeight * c)
        let box = CGRect(
          x: midpoint.x - width / 2, y: midpoint.y - height / 2, width: width, height: height)
        return UIAccessibility.convertToScreenCoordinates(box, in: self)
      }
      set {}
    }

    var length: CGFloat { CGFloat(Double(unit.length) * unit.pointsPerUnit * scale) }

    private func placeRotor() {
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      rotor.position = midpoint
      rotor.transform = CATransform3DMakeRotation(CGFloat(angle), 0, 0, 1)
      bubble.frame = CGRect(x: midpoint.x - 36, y: midpoint.y - Self.bodyHeight / 2 - 46, width: 72, height: 28)
      CATransaction.commit()
    }

    // Local to the ruler: x along it, y across it, the middle at the origin.
    func contains(_ point: CGPoint) -> Bool {
      let (x, y) = local(point)
      return abs(x) <= length / 2 + Self.margin && abs(y) <= Self.bodyHeight / 2 + 4
    }

    private func local(_ point: CGPoint) -> (CGFloat, CGFloat) {
      let dx = point.x - midpoint.x
      let dy = point.y - midpoint.y
      let c = CGFloat(cos(angle))
      let s = CGFloat(sin(angle))
      return (dx * c + dy * s, -dx * s + dy * c)
    }

    // The two long edges in window coordinates, and the one nearest `point` if it is within reach.
    func edge(near point: CGPoint, within reach: CGFloat) -> RulerEdge? {
      let c = CGFloat(cos(angle))
      let s = CGFloat(sin(angle))
      let half = length / 2
      let offset = Self.bodyHeight / 2
      var best: (RulerEdge, CGFloat)?
      for side: CGFloat in [-1, 1] {
        func at(_ x: CGFloat) -> CGPoint {
          CGPoint(
            x: midpoint.x + x * c - side * offset * s, y: midpoint.y + x * s + side * offset * c)
        }
        let ends = (at(-half), at(half))
        let edge = RulerEdge(
          Point(Double(ends.0.x), Double(ends.0.y)), Point(Double(ends.1.x), Double(ends.1.y)))
        let distance = CGFloat(edge.distance(to: Point(Double(point.x), Double(point.y))))
        if distance <= reach, distance < (best?.1 ?? .infinity) { best = (edge, distance) }
      }
      return best?.0
    }

    // The scale and unit marks, drawn again only when the scale changes (not while it moves).
    private func rebuildScale() {
      let half = length / 2
      let height = Self.bodyHeight
      let perUnit = CGFloat(unit.pointsPerUnit * scale)
      let subdivisions = unit == .inches ? 16 : 10
      let perMark = perUnit / CGFloat(subdivisions)
      let marks = CGMutablePath()
      let body = CGPath(
        roundedRect: CGRect(
          x: -half - Self.margin, y: -height / 2, width: length + 2 * Self.margin, height: height),
        cornerWidth: 6, cornerHeight: 6, transform: nil)
      if perMark >= 3 {
        for k in 0...(unit.length * subdivisions) {
          let x = -half + CGFloat(k) * perMark
          let h: CGFloat
          if k % subdivisions == 0 { h = 24 } else if k % (subdivisions / 2) == 0 { h = 16 } else { h = 9 }
          marks.move(to: CGPoint(x: x, y: -height / 2))
          marks.addLine(to: CGPoint(x: x, y: -height / 2 + h))
        }
      }
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      self.body.path = body
      ticks.path = marks
      labels.forEach { $0.removeFromSuperlayer() }
      labels = []
      let every = perUnit < 16 ? 2 : 1
      for i in stride(from: 0, through: unit.length, by: every) {
        let text = CATextLayer()
        text.string = "\(i)"
        text.font = UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        text.fontSize = 10
        text.alignmentMode = .center
        text.foregroundColor =
          UIColor.label.withAlphaComponent(0.8).resolvedColor(with: traitCollection).cgColor
        text.contentsScale = UIScreen.main.scale
        let x = -half + CGFloat(i) * perUnit
        let width: CGFloat = 18
        text.frame = CGRect(x: x - width / 2, y: -height / 2 + 26, width: width, height: 12)
        self.rotor.addSublayer(text)
        labels.append(text)
      }
      let name = CATextLayer()
      name.string = unit.symbol
      name.font = UIFont.systemFont(ofSize: 10, weight: .medium)
      name.fontSize = 10
      name.alignmentMode = .left
      name.foregroundColor =
        UIColor.label.withAlphaComponent(0.6).resolvedColor(with: traitCollection).cgColor
      name.contentsScale = UIScreen.main.scale
      name.frame = CGRect(x: -half - 4, y: height / 2 - 18, width: 24, height: 12)
      rotor.addSublayer(name)
      labels.append(name)
      CATransaction.commit()
    }

    private func showDegrees() {
      bubbleTask?.cancel()
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      bubble.string = "\(RulerAngle.degrees(angle))°"
      bubble.opacity = 1
      CATransaction.commit()
      bubbleTask = Task { @MainActor [weak self] in
        try? await Task.sleep(for: .milliseconds(900))
        guard !Task.isCancelled, let self else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.25)
        self.bubble.opacity = 0
        CATransaction.commit()
      }
    }
  }

  // Sees every touch over the window and recognizes nothing, so the paper and the ink get the same
  // touches as without it. Only a finger that lands on the ruler moves it; a Pencil, the writing
  // hand and any touch while Pencil is down are left alone.
  @MainActor final class RulerTouchObserver: UIGestureRecognizer {
    private weak var ruler: RulerView?
    private var tracked: [ObjectIdentifier: CGPoint] = [:]
    private var turning: (raw: Double, stop: Double?)?
    private let feedback = UISelectionFeedbackGenerator()

    init(ruler: RulerView) {
      self.ruler = ruler
      super.init(target: nil, action: nil)
      cancelsTouchesInView = false
      delaysTouchesBegan = false
      delaysTouchesEnded = false
      requiresExclusiveTouchType = false
    }
    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
      false
    }
    override func shouldRequireFailure(of otherGestureRecognizer: UIGestureRecognizer) -> Bool {
      false
    }
    override func shouldBeRequiredToFail(by otherGestureRecognizer: UIGestureRecognizer) -> Bool {
      false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
      guard let ruler, let window = view else { return }
      guard !PalmGuard.shared.pencilIsDown else { return }
      for touch in touches where touch.type == .direct && !PalmGuard.shared.isHand(touch) {
        let point = touch.location(in: window)
        guard ruler.contains(point) else { continue }
        tracked[ObjectIdentifier(touch)] = point
      }
      if !tracked.isEmpty {
        PalmGuard.shared.rulerIsHeld = true
        if tracked.count == 2 { turning = (ruler.angle, nil) }
      }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
      guard let ruler, let window = view else { return }
      var moved = false
      var before: [ObjectIdentifier: CGPoint] = [:]
      for touch in touches {
        let id = ObjectIdentifier(touch)
        guard let previous = tracked[id] else { continue }
        let point = touch.location(in: window)
        before[id] = previous
        tracked[id] = point
        moved = true
      }
      guard moved else { return }
      if tracked.count == 1, let id = tracked.keys.first, let now = tracked[id],
        let previous = before[id]
      {
        ruler.midpoint = CGPoint(
          x: ruler.midpoint.x + now.x - previous.x, y: ruler.midpoint.y + now.y - previous.y)
      } else if tracked.count == 2 {
        let ids = Array(tracked.keys)
        let a = tracked[ids[0]] ?? .zero
        let b = tracked[ids[1]] ?? .zero
        let oldA = before[ids[0]] ?? a
        let oldB = before[ids[1]] ?? b
        let oldAngle = atan2(oldA.y - oldB.y, oldA.x - oldB.x)
        let newAngle = atan2(a.y - b.y, a.x - b.x)
        // It turns around the middle of the two fingers and moves with it, as paper would.
        let turn = RulerAngle.normalized(Double(newAngle - oldAngle))
        let raw = (turning?.raw ?? ruler.angle) + turn
        let snapped = RulerAngle.snapped(raw)
        if snapped.stop != nil, snapped.stop != turning?.stop {
          feedback.selectionChanged()
        }
        turning = (raw, snapped.stop)
        let applied = RulerAngle.normalized(snapped.angle - ruler.angle)
        ruler.angle = snapped.angle
        let old = CGPoint(x: (oldA.x + oldB.x) / 2, y: (oldA.y + oldB.y) / 2)
        let new = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        let (c, s) = (CGFloat(cos(applied)), CGFloat(sin(applied)))
        let (x, y) = (ruler.midpoint.x - old.x, ruler.midpoint.y - old.y)
        ruler.midpoint = CGPoint(x: new.x + x * c - y * s, y: new.y + x * s + y * c)
      }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
      release(touches)
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
      release(touches)
    }
    private func release(_ touches: Set<UITouch>) {
      for touch in touches { tracked[ObjectIdentifier(touch)] = nil }
      turning = nil
      if tracked.isEmpty {
        PalmGuard.shared.rulerIsHeld = false
        RulerController.of(ruler?.window)?.refreshScale()
        state = .failed
      }
    }
    override func reset() {
      super.reset()
      tracked = [:]
      turning = nil
      PalmGuard.shared.rulerIsHeld = false
    }
  }
#endif
