import Foundation

// Editable vector objects. A shape or sticker is stored as a normal `Stroke` whose samples are the
// outline, plus a `ShapeSpec` that remembers how the outline was built. Everything that already
// understands strokes (lasso, erasing, copy, export) keeps working, and the spec lets the editor
// stretch, rotate and recolor the object without degrading it.
public enum ShapeKind: String, Codable, CaseIterable, Sendable {
  case line, arrow, rightAngle, rectangle, roundedRectangle, ellipse, triangle, rightTriangle
  case diamond, pentagon, hexagon
  case star, heart, check, cross, plus, bolt, cloud, speechBubble, moon, sun, blockArrow, flag, drop

  public static let shapes: [ShapeKind] = [
    .line, .arrow, .rightAngle, .rectangle, .roundedRectangle, .ellipse, .triangle,
    .rightTriangle, .diamond, .pentagon, .hexagon,
  ]
  public static let stickers: [ShapeKind] = [
    .star, .heart, .check, .cross, .plus, .bolt, .cloud, .speechBubble, .moon, .sun, .blockArrow,
    .flag, .drop,
  ]
  public var isSticker: Bool { Self.stickers.contains(self) }
  // Open outlines are stroked only; closed outlines may be filled.
  public var isClosed: Bool { ![.line, .arrow, .rightAngle].contains(self) }
  // Lines have no height, so only their length can be stretched.
  public var isLinear: Bool { [.line, .arrow].contains(self) }
  public var title: String {
    switch self {
    case .line: coreText("Line")
    case .arrow: coreText("Arrow")
    case .rightAngle: coreText("Right angle")
    case .rectangle: coreText("Rectangle")
    case .roundedRectangle: coreText("Rounded rectangle")
    case .ellipse: coreText("Ellipse")
    case .triangle: coreText("Triangle")
    case .rightTriangle: coreText("Right triangle")
    case .diamond: coreText("Diamond")
    case .pentagon: coreText("Pentagon")
    case .hexagon: coreText("Hexagon")
    case .star: coreText("Star")
    case .heart: coreText("Heart")
    case .check: coreText("Check mark")
    case .cross: coreText("Cross")
    case .plus: coreText("Plus")
    case .bolt: coreText("Lightning")
    case .cloud: coreText("Cloud")
    case .speechBubble: coreText("Speech bubble")
    case .moon: coreText("Moon")
    case .sun: coreText("Sun")
    case .blockArrow: coreText("Block arrow")
    case .flag: coreText("Flag")
    case .drop: coreText("Drop")
    }
  }
  // Size used when the page is tapped instead of dragged.
  public var defaultSize: Point {
    switch self {
    case .line, .arrow: Point(150, 0)
    case .rightAngle: Point(90, 90)
    case .rectangle, .roundedRectangle, .rightTriangle: Point(150, 100)
    case .ellipse, .triangle, .diamond: Point(130, 110)
    case .speechBubble, .cloud, .blockArrow, .flag: Point(110, 90)
    default: Point(90, 90)
    }
  }
  // Stickers arrive colored; shapes use the current pen color.
  public var stickerColor: InkColor? {
    switch self {
    case .star: InkColor(hex: "#FACC15")
    case .heart: InkColor(hex: "#EF4444")
    case .check: InkColor(hex: "#22C55E")
    case .cross: InkColor(hex: "#EF4444")
    case .plus: InkColor(hex: "#3B82F6")
    case .bolt: InkColor(hex: "#F59E0B")
    case .cloud: InkColor(hex: "#93C5FD")
    case .speechBubble: InkColor(hex: "#E9D5FF")
    case .moon: InkColor(hex: "#FDE68A")
    case .sun: InkColor(hex: "#FB923C")
    case .blockArrow: InkColor(hex: "#3B82F6")
    case .flag: InkColor(hex: "#EF4444")
    case .drop: InkColor(hex: "#38BDF8")
    default: nil
    }
  }
}

public struct ShapeSpec: Codable, Equatable, Sendable {
  public var kind: ShapeKind
  public var center: Point
  public var width: Double
  public var height: Double
  public var rotation: Double
  public init(kind: ShapeKind, center: Point, width: Double, height: Double, rotation: Double = 0) {
    self.kind = kind
    self.center = center
    self.width = width
    self.height = height
    self.rotation = rotation
  }
  public var outline: [Point] { ShapeGeometry.outline(self) }
}

extension InkColor {
  public func darkened(_ amount: Double = 0.35) -> InkColor {
    InkColor(red: red * (1 - amount), green: green * (1 - amount), blue: blue * (1 - amount))
  }
}

extension Stroke {
  public var isClosedShape: Bool {
    shape?.kind.isClosed ?? (tool == .shapes && samples.count > 3 && samples.first == samples.last)
  }

  // A shape object: outline samples plus the spec that regenerates them.
  public static func shape(
    _ spec: ShapeSpec, color: InkColor, width: Double, fill: InkColor? = nil,
    fillOpacity: Double? = nil
  ) -> Stroke {
    var stroke = Stroke(
      samples: spec.outline.map { Sample(point: $0) }, color: color, width: width, tool: .shapes)
    stroke.shape = spec
    stroke.fillColor = fill
    stroke.fillOpacity = fillOpacity
    return stroke
  }
  // A ready-made sticker: solid fill with a darker outline of the same hue.
  public static func sticker(_ kind: ShapeKind, at center: Point, size: Point? = nil) -> Stroke {
    let size = size ?? kind.defaultSize
    return sticker(ShapeSpec(kind: kind, center: center, width: size.x, height: size.y))
  }
  public static func sticker(_ spec: ShapeSpec) -> Stroke {
    let fill = spec.kind.stickerColor ?? .ink
    return .shape(spec, color: fill.darkened(), width: 2.5, fill: fill, fillOpacity: 1)
  }
  public mutating func reshape(_ spec: ShapeSpec) {
    shape = spec
    samples = spec.outline.map { Sample(point: $0) }
  }
  // Recoloring a solid sticker keeps its outline a shade darker than the fill.
  public mutating func recolor(_ ink: InkColor) {
    if shape?.kind.isSticker == true, fillOpacity == 1 {
      fillColor = ink
      color = ink.darkened()
    } else {
      color = ink
      if fillColor != nil { fillColor = ink }
    }
  }
}

public enum ShapeGeometry {
  public static func outline(_ spec: ShapeSpec) -> [Point] {
    let w = max(0, spec.width)
    let h = max(0, spec.height)
    var local = localOutline(spec.kind, w: w, h: h)
    if spec.kind.isClosed, let first = local.first, local.last != first { local.append(first) }
    let c = cos(spec.rotation)
    let s = sin(spec.rotation)
    return local.map {
      Point(spec.center.x + $0.x * c - $0.y * s, spec.center.y + $0.x * s + $0.y * c)
    }
  }

  // Bound the chord error in page points, so a large circle or corner stays smooth when zoomed.
  private static func arcQuarterSteps(radius: Double) -> Int {
    let step = 2 * acos(max(0, 1 - 0.018 / max(0.018, radius)))
    return Int(min(128, max(8, ceil((.pi / 2) / step))))
  }

  // Local coordinates: origin at the center, x right, y down, within ±w/2, ±h/2.
  private static func localOutline(_ kind: ShapeKind, w: Double, h: Double) -> [Point] {
    func box(_ unit: [Point]) -> [Point] { unit.map { Point($0.x * w, $0.y * h) } }
    switch kind {
    case .line:
      return [Point(-w / 2, 0), Point(w / 2, 0)]
    case .arrow:
      let head = min(w * 0.42, max(10, w * 0.25), 26)
      return [
        Point(-w / 2, 0), Point(w / 2, 0), Point(w / 2 - head, -head * 0.55), Point(w / 2, 0),
        Point(w / 2 - head, head * 0.55),
      ]
    case .rightAngle:
      let m = min(w, h, 22) * 0.55
      return [
        Point(-w / 2, -h / 2), Point(-w / 2, h / 2), Point(-w / 2 + m, h / 2),
        Point(-w / 2 + m, h / 2 - m), Point(-w / 2, h / 2 - m), Point(-w / 2, h / 2),
        Point(w / 2, h / 2),
      ]
    case .rectangle:
      return [
        Point(-w / 2, -h / 2), Point(w / 2, -h / 2), Point(w / 2, h / 2), Point(-w / 2, h / 2),
      ]
    case .roundedRectangle:
      let r = min(w, h) * 0.2
      let steps = arcQuarterSteps(radius: r)
      var points: [Point] = []
      let corners = [
        (Point(w / 2 - r, -h / 2 + r), -Double.pi / 2), (Point(w / 2 - r, h / 2 - r), 0),
        (Point(-w / 2 + r, h / 2 - r), Double.pi / 2),
        (Point(-w / 2 + r, -h / 2 + r), Double.pi),
      ]
      for (center, start) in corners {
        for step in 0...steps {
          let a = start + Double(step) / Double(steps) * Double.pi / 2
          points.append(Point(center.x + r * cos(a), center.y + r * sin(a)))
        }
      }
      return points
    case .ellipse:
      let steps = 4 * arcQuarterSteps(radius: max(w, h) / 2)
      return (0..<steps).map {
        let a = Double($0) / Double(steps) * 2 * Double.pi
        return Point(w / 2 * cos(a), h / 2 * sin(a))
      }
    case .triangle:
      return [Point(0, -h / 2), Point(w / 2, h / 2), Point(-w / 2, h / 2)]
    case .rightTriangle:
      return [Point(-w / 2, -h / 2), Point(-w / 2, h / 2), Point(w / 2, h / 2)]
    case .diamond:
      return [Point(0, -h / 2), Point(w / 2, 0), Point(0, h / 2), Point(-w / 2, 0)]
    case .pentagon:
      return fit(regular(5), w: w, h: h)
    case .hexagon:
      return fit(regular(6, start: 0), w: w, h: h)
    case .star:
      return fit(
        (0..<10).map {
          let a = Double($0) * Double.pi / 5 - Double.pi / 2
          let r = $0 % 2 == 0 ? 1.0 : 0.42
          return Point(r * cos(a), r * sin(a))
        }, w: w, h: h)
    case .heart:
      return fit(
        (0..<64).map {
          let t = Double($0) / 64 * 2 * Double.pi
          let x = 16 * pow(sin(t), 3)
          let y = 13 * cos(t) - 5 * cos(2 * t) - 2 * cos(3 * t) - cos(4 * t)
          return Point(x, -y)
        }, w: w, h: h)
    case .check:
      return fit(
        [
          Point(0.00, 0.56), Point(0.12, 0.44), Point(0.38, 0.68), Point(0.88, 0.12),
          Point(1.00, 0.24), Point(0.38, 0.94),
        ], w: w, h: h)
    case .cross:
      return fit(plusPoints(arm: 0.3).map { Point(($0.x - $0.y) * 0.7071, ($0.x + $0.y) * 0.7071) },
        w: w, h: h)
    case .plus:
      return fit(plusPoints(arm: 0.34), w: w, h: h)
    case .bolt:
      return fit(
        [
          Point(0.62, 0.0), Point(0.12, 0.58), Point(0.46, 0.58), Point(0.34, 1.0),
          Point(0.88, 0.36), Point(0.54, 0.36), Point(0.72, 0.0),
        ], w: w, h: h)
    case .cloud:
      return fit(
        unionOutline([
          (0.26, 0.62, 0.2), (0.44, 0.42, 0.26), (0.7, 0.46, 0.22), (0.82, 0.66, 0.16),
          (0.5, 0.68, 0.24),
        ]), w: w, h: h)
    case .speechBubble:
      let r = 0.12
      func arc(_ cx: Double, _ cy: Double, _ start: Double) -> [Point] {
        (0...6).map {
          let a = start + Double($0) / 6 * Double.pi / 2
          return Point(cx + r * cos(a), cy + r * sin(a))
        }
      }
      let bottom = 0.76
      var points: [Point] = []
      points += arc(1 - r, r, -Double.pi / 2)
      points += arc(1 - r, bottom - r, 0)
      points += [Point(0.46, bottom), Point(0.16, 1.0), Point(0.24, bottom)]
      points += arc(r, bottom - r, Double.pi / 2)
      points += arc(r, r, Double.pi)
      return fit(points, w: w, h: h)
    case .moon:
      return fit(crescent(), w: w, h: h)
    case .sun:
      var points: [Point] = []
      let rays = 12
      for k in 0..<rays {
        let base = Double(k) / Double(rays) * 2 * Double.pi
        let step = 2 * Double.pi / Double(rays)
        points.append(polar(base - step * 0.18, 0.62))
        points.append(polar(base, 1.0))
        points.append(polar(base + step * 0.18, 0.62))
        points.append(polar(base + step * 0.5, 0.58))
      }
      return fit(points, w: w, h: h)
    case .blockArrow:
      return fit(
        [
          Point(0, 0.3), Point(0.58, 0.3), Point(0.58, 0), Point(1, 0.5), Point(0.58, 1),
          Point(0.58, 0.7), Point(0, 0.7),
        ], w: w, h: h)
    case .flag:
      return fit(
        [
          Point(0, 0), Point(0.95, 0.02), Point(0.78, 0.27), Point(0.95, 0.52), Point(0.1, 0.52),
          Point(0.1, 1), Point(0, 1),
        ], w: w, h: h)
    case .drop:
      return fit(
        (0..<64).map {
          let t = Double($0) / 64 * 2 * Double.pi
          return Point(sin(t) * pow(sin(t / 2), 1.2), -cos(t))
        }, w: w, h: h)
    }
  }

  private static func polar(_ angle: Double, _ radius: Double) -> Point {
    Point(radius * cos(angle), radius * sin(angle))
  }
  private static func regular(_ sides: Int, start: Double = -Double.pi / 2) -> [Point] {
    (0..<sides).map { polar(start + Double($0) / Double(sides) * 2 * Double.pi, 1) }
  }
  private static func plusPoints(arm a: Double) -> [Point] {
    [
      Point(-a / 2, -0.5), Point(a / 2, -0.5), Point(a / 2, -a / 2), Point(0.5, -a / 2),
      Point(0.5, a / 2), Point(a / 2, a / 2), Point(a / 2, 0.5), Point(-a / 2, 0.5),
      Point(-a / 2, a / 2), Point(-0.5, a / 2), Point(-0.5, -a / 2), Point(-a / 2, -a / 2),
    ]
  }
  // Scale an outline of arbitrary extent to fill the ±w/2, ±h/2 box.
  private static func fit(_ points: [Point], w: Double, h: Double) -> [Point] {
    guard let first = points.first else { return [] }
    var minX = first.x
    var maxX = first.x
    var minY = first.y
    var maxY = first.y
    for p in points {
      minX = min(minX, p.x)
      maxX = max(maxX, p.x)
      minY = min(minY, p.y)
      maxY = max(maxY, p.y)
    }
    let sx = maxX > minX ? w / (maxX - minX) : 0
    let sy = maxY > minY ? h / (maxY - minY) : 0
    return points.map {
      Point(($0.x - (minX + maxX) / 2) * sx, ($0.y - (minY + maxY) / 2) * sy)
    }
  }
  // Boundary of a union of circles, ordered around their centroid.
  private static func unionOutline(_ circles: [(Double, Double, Double)]) -> [Point] {
    var points: [Point] = []
    for (cx, cy, r) in circles {
      for step in 0..<90 {
        let a = Double(step) / 90 * 2 * Double.pi
        let p = Point(cx + r * cos(a), cy + r * sin(a))
        let inside = circles.contains { other in
          (other.0 != cx || other.1 != cy) && hypot(p.x - other.0, p.y - other.1) < other.2 - 0.002
        }
        if !inside { points.append(p) }
      }
    }
    let mx = circles.reduce(0) { $0 + $1.0 } / Double(circles.count)
    let my = circles.reduce(0) { $0 + $1.1 } / Double(circles.count)
    return points.sorted { atan2($0.y - my, $0.x - mx) < atan2($1.y - my, $1.x - mx) }
  }
  private static func crescent() -> [Point] {
    let outer = (x: 0.5, y: 0.5, r: 0.5)
    let inner = (x: 0.74, y: 0.4, r: 0.4)
    let count = 160
    func circle(_ c: (x: Double, y: Double, r: Double)) -> [Point] {
      (0..<count).map {
        let a = Double($0) / Double(count) * 2 * Double.pi
        return Point(c.x + c.r * cos(a), c.y + c.r * sin(a))
      }
    }
    // The longest cyclic run of points that satisfy `keep`, in sampling order.
    func run(_ points: [Point], keep: (Point) -> Bool) -> [Point] {
      let flags = points.map(keep)
      guard let begin = flags.indices.first(where: { flags[$0] && !flags[($0 + count - 1) % count] })
      else { return [] }
      var result: [Point] = []
      var index = begin
      while flags[index % count], result.count < count {
        result.append(points[index % count])
        index += 1
      }
      return result
    }
    let cut = run(circle(outer)) { hypot($0.x - inner.x, $0.y - inner.y) >= inner.r }
    let hole = run(circle(inner)) { hypot($0.x - outer.x, $0.y - outer.y) < outer.r }
    guard let end = cut.last, let hs = hole.first, let he = hole.last else { return cut }
    return cut + (end.distance(to: hs) <= end.distance(to: he) ? hole : hole.reversed())
  }
}

extension ShapeSpec {
  // The shape for a tap (default size, centered) or a drag from `a` to `b` (corner to corner,
  // or end to end for lines and arrows).
  public static func dragged(
    _ kind: ShapeKind, from a: Point, to b: Point, screenScale: Double = 1, placeOnTap: Bool = true,
    equalSides: Bool = false
  ) -> ShapeSpec {
    let distance = a.distance(to: b)
    if placeOnTap, distance * screenScale < 7 {
      var size = kind.defaultSize
      if equalSides, !kind.isLinear { size = Point(max(size.x, size.y), max(size.x, size.y)) }
      return ShapeSpec(kind: kind, center: a, width: size.x, height: size.y)
    }
    if kind.isLinear {
      return linear(kind, from: a, to: b, snapAngle: true)
    }
    let minimum = 7 / screenScale
    var width = max(minimum, abs(b.x - a.x))
    var height = max(minimum, abs(b.y - a.y))
    if equalSides {
      width = max(width, height)
      height = width
    } else if [.rectangle, .roundedRectangle, .ellipse].contains(kind),
      abs(b.x - a.x) >= minimum, abs(b.y - a.y) >= minimum,
      min(width, height) > 0.91 * max(width, height)
    {
      width = (width + height) / 2
      height = width
    }
    let center = Point(a.x + (b.x < a.x ? -width : width) / 2,
      a.y + (b.y < a.y ? -height : height) / 2)
    return ShapeSpec(kind: kind, center: center, width: width, height: height)
  }

  static func linear(_ kind: ShapeKind, from a: Point, to b: Point, snapAngle: Bool) -> ShapeSpec {
    let distance = a.distance(to: b)
    let raw = atan2(b.y - a.y, b.x - a.x)
    let rotation = snapAngle ? ShapeRecognizer.snapAngle(raw) : raw
    return ShapeSpec(kind: kind,
      center: Point(a.x + distance / 2 * cos(rotation), a.y + distance / 2 * sin(rotation)),
      width: distance, height: 0, rotation: rotation)
  }
}

/// Geometry a line can join on the page: the ends of open shapes, or the outline of a closed one.
/// The list is built once per gesture so a drag does not repeatedly walk a page of handwriting.
public struct ShapeSnap: Sendable {
  private struct Target: Sendable {
    let box: Rect
    let points: [Point]
    let closed: Bool
  }

  private let targets: [Target]
  private let covers: [Stroke]

  public init(page: Page, excluding ids: Set<UUID> = []) {
    targets = page.strokes.compactMap { stroke in
      guard stroke.shape != nil || stroke.tool == .shapes, !stroke.isTape,
        !ids.contains(stroke.id),
        let first = stroke.samples.first, let last = stroke.samples.last, stroke.samples.count >= 2
      else { return nil }
      let closed = stroke.shape?.kind.isClosed ?? (first.point == last.point)
      let points: [Point]
      if let spec = stroke.shape, spec.kind.isLinear {
        points = Array(spec.outline.prefix(2)) // The arrow tip, not the end of a barb.
      } else {
        points = closed ? stroke.samples.map(\.point)
          : [first.point, stroke.samples[Self.openTip(in: stroke.samples)].point]
      }
      return Target(box: stroke.bounds, points: points, closed: closed)
    }
    covers = page.strokes.filter(\.isCover)
  }

  public func line(
    _ kind: ShapeKind, from start: Point, to end: Point, tolerance: Double, snapStart: Bool = true
  ) -> ShapeSpec {
    let snappedStart = snapStart ? nearest(to: start, within: tolerance) ?? start : start
    let a = snappedStart.distance(to: end) > tolerance / 2 ? snappedStart : start
    if let b = nearest(to: end, within: tolerance), a.distance(to: b) > tolerance / 2 {
      return ShapeSpec.linear(kind, from: a, to: b, snapAngle: false)
    }
    return ShapeSpec.linear(kind, from: a, to: end, snapAngle: true)
  }

  public func attachOpenPath(_ stroke: Stroke, tolerance: Double) -> Stroke {
    guard stroke.shape == nil, let start = stroke.samples.first?.point else { return stroke }
    let tip = Self.openTip(in: stroke.samples)
    let end = stroke.samples[tip].point
    guard start.distance(to: end) > tolerance else { return stroke }
    let a = nearest(to: start, within: tolerance) ?? start
    let b = nearest(to: end, within: tolerance) ?? end
    guard (a != start || b != end), a.distance(to: b) > tolerance / 2 else { return stroke }
    let length = ShapeRecognizer.pathLength(stroke.samples[...tip].map(\.point))
    var result = stroke
    var distance = 0.0
    var last = start
    for i in result.samples.indices {
      let p = result.samples[i].point
      distance += last.distance(to: p)
      last = p
      // Ease the correction out along the path; shifting just the tip leaves a kink.
      let t = min(1, distance / length)
      let weight = t * t * (3 - 2 * t)
      result.samples[i].point = Point(p.x + (a.x - start.x) * (1 - weight) + (b.x - end.x) * weight,
        p.y + (a.y - start.y) * (1 - weight) + (b.y - end.y) * weight)
    }
    return result
  }

  // A recognized curved arrow ends with tip → barb → tip → barb. Move the head as a unit.
  private static func openTip(in samples: [Sample]) -> Int {
    let count = samples.count
    if count >= 5, samples[count - 4].point == samples[count - 2].point { return count - 4 }
    return count - 1
  }

  private func nearest(to point: Point, within tolerance: Double) -> Point? {
    let query = Rect(x: point.x - tolerance, y: point.y - tolerance,
      width: 2 * tolerance, height: 2 * tolerance)
    var closest: Point?
    var distance = tolerance
    func consider(_ candidate: Point) {
      let gap = point.distance(to: candidate)
      if gap < distance, !covers.contains(where: { $0.tapeCovers(candidate) }) {
        closest = candidate
        distance = gap
      }
    }
    for target in targets.reversed() where target.box.intersects(query) {
      if target.closed {
        for (a, b) in zip(target.points, target.points.dropFirst()) {
          let dx = b.x - a.x
          let dy = b.y - a.y
          let lengthSquared = dx * dx + dy * dy
          guard lengthSquared > 0 else { continue }
          let t = min(1, max(0, ((point.x - a.x) * dx + (point.y - a.y) * dy) / lengthSquared))
          consider(Point(a.x + t * dx, a.y + t * dy))
        }
      } else {
        for endpoint in target.points { consider(endpoint) }
      }
    }
    return closest
  }
}
