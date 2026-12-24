#if os(iOS)
  import NoteCraftCore
  import UIKit

  // The laser pointer is a light on the paper, never ink: it is drawn in layers above the whole
  // window, so it works over PDFs, zoomed pages and page gaps alike, and nothing is stored, undone,
  // exported or repainted. A trail glows while the pen moves and fades about a second after the
  // last stroke of a pause, so quick strokes stay on the paper together until the pause.
  //
  // Every layer is a CAShapeLayer whose path changes only with the touch samples; the fade is a
  // Core Animation opacity animation, so no frame of it is drawn by the app.
  @MainActor final class LaserPointerView: UIView {
    // One stroke's trail: three layers (halo, glow, bright core) that share one path.
    private final class Trail {
      let container = CALayer()
      let halo = CAShapeLayer()
      let glow = CAShapeLayer()
      let core = CAShapeLayer()
      var points: [Point] = []
      init() {
        container.addSublayer(halo)
        container.addSublayer(glow)
        container.addSublayer(core)
        for layer in [halo, glow, core] {
          layer.fillColor = nil
          layer.lineCap = .round
          layer.lineJoin = .round
        }
      }
    }

    // How long the trails stay after the last stroke lifts, and how long they take to fade.
    static let pauseBeforeFade: Duration = .seconds(1)
    static let fadeDuration: CFTimeInterval = 0.45
    private static let fadeKey = "laserFade"

    private var trails: [Trail] = []
    private var current: Trail?
    private var fadeTask: Task<Void, Never>?
    private var color = UIColor.red

    // The dot: a soft halo with a bright centre, moved by its position only.
    private let dot = CALayer()
    private let dotHalo = CAShapeLayer()
    private let dotCore = CAShapeLayer()
    private var dotShown = false

    override init(frame: CGRect) {
      super.init(frame: frame)
      isUserInteractionEnabled = false
      backgroundColor = .clear
      autoresizingMask = [.flexibleWidth, .flexibleHeight]
      layer.addSublayer(dot)
      dot.addSublayer(dotHalo)
      dot.addSublayer(dotCore)
      dot.opacity = 0
      dotHalo.lineWidth = 0
      dotCore.lineWidth = 0
      let radius: CGFloat = 16
      dotHalo.path = CGPath(
        ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2),
        transform: nil)
      dotCore.path = CGPath(
        ellipseIn: CGRect(x: -4.5, y: -4.5, width: 9, height: 9), transform: nil)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    // The overlay of a window, made on first use and kept above everything else in it.
    static func overlay(in window: UIWindow) -> LaserPointerView {
      if let existing = window.subviews.last(where: { $0 is LaserPointerView }) as? LaserPointerView {
        if existing !== window.subviews.last { window.bringSubviewToFront(existing) }
        return existing
      }
      let view = LaserPointerView(frame: window.bounds)
      window.addSubview(view)
      return view
    }

    // Window coordinates are the overlay's own: it covers the window.
    func begin(at point: CGPoint, color ink: InkColor) {
      cancelFade()
      color = UIColor(red: ink.red, green: ink.green, blue: ink.blue, alpha: 1)
      let trail = Trail()
      trail.points = [Point(Double(point.x), Double(point.y))]
      for shape in [trail.halo, trail.glow, trail.core] { applyColors(to: shape, trail: trail) }
      self.layer.addSublayer(trail.container)
      trails.append(trail)
      current = trail
      showDot(at: point)
      rebuildPath(of: trail)
    }

    // The pen moved; `predicted` is where the system expects the tip to be a moment later, so the
    // dot leads the trail less than a frame behind the pen.
    func move(to points: [CGPoint], predicted: CGPoint? = nil) {
      guard let trail = current, let last = points.last else { return }
      // The trail is drawn anew with every move: points that add nothing to its look are left out, so
      // a long one stays cheap.
      for point in points {
        let point = Point(Double(point.x), Double(point.y))
        if let previous = trail.points.last, previous.distance(to: point) < 1.5 { continue }
        trail.points.append(point)
      }
      rebuildPath(of: trail)
      showDot(at: predicted ?? last)
    }

    // The pen lifted: the dot goes at once, the trails stay until the pen has been quiet a while.
    func end() {
      guard current != nil else { return }
      current = nil
      hideDot()
      scheduleFade()
    }

    // A pointer or Pencil that hovers over the paper shows the dot, without a trail.
    func hover(at point: CGPoint?) {
      guard current == nil else { return }
      if let point {
        showDot(at: point)
      } else {
        hideDot()
      }
    }

    private func applyColors(to shape: CAShapeLayer, trail: Trail) {
      let bright = UIColor(
        red: 0.55 + 0.45 * color.rgba.r, green: 0.55 + 0.45 * color.rgba.g,
        blue: 0.55 + 0.45 * color.rgba.b, alpha: 1)
      if shape === trail.halo {
        shape.strokeColor = color.withAlphaComponent(0.16).cgColor
        shape.lineWidth = 26
      } else if shape === trail.glow {
        shape.strokeColor = color.withAlphaComponent(0.42).cgColor
        shape.lineWidth = 12
      } else {
        shape.strokeColor = bright.cgColor
        shape.lineWidth = 3.5
      }
    }

    private func rebuildPath(of trail: Trail) {
      let path = PageRenderer.smoothedPath(trail.points)
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      for layer in [trail.halo, trail.glow, trail.core] { layer.path = path }
      CATransaction.commit()
    }

    private func showDot(at point: CGPoint) {
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      dot.position = point
      dotHalo.fillColor = color.withAlphaComponent(0.3).cgColor
      dotCore.fillColor = UIColor.white.withAlphaComponent(0.95).cgColor
      dot.opacity = 1
      CATransaction.commit()
      dotShown = true
    }

    private func hideDot() {
      guard dotShown else { return }
      dotShown = false
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      dot.opacity = 0
      CATransaction.commit()
    }

    private func scheduleFade() {
      fadeTask?.cancel()
      fadeTask = Task { @MainActor [weak self] in
        try? await Task.sleep(for: LaserPointerView.pauseBeforeFade)
        guard !Task.isCancelled else { return }
        self?.fadeOut()
      }
    }

    private func fadeOut() {
      fadeTask = nil
      guard current == nil, !trails.isEmpty else { return }
      let fading = trails
      CATransaction.begin()
      CATransaction.setCompletionBlock { [weak self] in
        self?.removeFaded(fading)
      }
      CATransaction.setDisableActions(true)
      for trail in fading {
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = trail.container.presentation()?.opacity ?? 1
        animation.toValue = 0
        animation.duration = Self.fadeDuration
        animation.timingFunction = CAMediaTimingFunction(name: .easeIn)
        trail.container.opacity = 0
        trail.container.add(animation, forKey: Self.fadeKey)
      }
      CATransaction.commit()
    }

    // A fade that was cancelled by a new stroke removed its animation; only the trails whose fade
    // is still running go.
    private func removeFaded(_ faded: [Trail]) {
      let gone = faded.filter { $0.container.animation(forKey: Self.fadeKey) != nil }
      guard !gone.isEmpty else { return }
      for trail in gone {
        trail.container.removeAllAnimations()
        trail.container.removeFromSuperlayer()
      }
      trails.removeAll { trail in gone.contains { $0 === trail } }
    }

    // A new stroke within the pause keeps every trail as it is.
    private func cancelFade() {
      fadeTask?.cancel()
      fadeTask = nil
      guard trails.contains(where: { $0.container.animation(forKey: Self.fadeKey) != nil }) else {
        return
      }
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      for trail in trails {
        trail.container.removeAnimation(forKey: Self.fadeKey)
        trail.container.opacity = 1
      }
      CATransaction.commit()
    }
  }

  extension UIColor {
    fileprivate var rgba: (r: CGFloat, g: CGFloat, b: CGFloat) {
      var r: CGFloat = 0
      var g: CGFloat = 0
      var b: CGFloat = 0
      var a: CGFloat = 0
      getRed(&r, green: &g, blue: &b, alpha: &a)
      return (r, g, b)
    }
  }
#endif
