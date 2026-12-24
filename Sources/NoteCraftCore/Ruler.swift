import Foundation

// The ruler's rules, apart from the screen: what a unit is on a page, where the ruler stops while it
// is turned, and the edge a stroke runs along when it starts beside it.

// A page is measured in PDF points (1/72 inch). Centimetres are the unit everywhere except in a
// region that measures in inches (the locale's measurement system decides).
public enum RulerUnit: Sendable, Equatable {
  case centimetres, inches

  public static var current: RulerUnit {
    Locale.current.measurementSystem == .us ? .inches : .centimetres
  }
  // Points of a page in one unit: 72 per inch, 72 / 2.54 per centimetre.
  public var pointsPerUnit: Double { self == .inches ? 72 : 72 / 2.54 }
  // The length of the ruler in whole units.
  public var length: Int { self == .inches ? 6 : 15 }
  public var symbol: String { self == .inches ? "in" : "cm" }
}

// Turning the ruler stops gently at 0, 45 and 90 degrees (and their multiples): close to a stop it
// lies on it, and the stop is reported once when the turn crosses it.
public enum RulerAngle {
  public static let stopSpacing = Double.pi / 4
  // Within this many radians of a stop the ruler is taken to be on it (2.5 degrees).
  public static let tolerance = Double.pi / 72

  // The angle in (-π, π].
  public static func normalized(_ radians: Double) -> Double {
    var a = radians.truncatingRemainder(dividingBy: 2 * .pi)
    if a > .pi { a -= 2 * .pi }
    if a <= -.pi { a += 2 * .pi }
    return a
  }

  // The angle the ruler lies at after a turn, and the stop it is on (if any).
  public static func snapped(_ radians: Double) -> (angle: Double, stop: Double?) {
    let a = normalized(radians)
    let nearest = (a / stopSpacing).rounded() * stopSpacing
    if abs(a - nearest) <= tolerance {
      return (normalized(nearest), normalized(nearest))
    }
    return (a, nil)
  }

  // The degrees shown while the ruler turns: 0 to 359, counted from the horizontal.
  public static func degrees(_ radians: Double) -> Int {
    var d = Int((normalized(radians) * 180 / .pi).rounded())
    if d < 0 { d += 360 }
    return d % 360
  }
}

// One long edge of the ruler, as a segment in whatever coordinates the caller uses. A stroke that
// starts within reach of it is laid on it: every sample is taken to its nearest point on the edge.
public struct RulerEdge: Equatable, Sendable {
  public var a: Point
  public var b: Point

  public init(_ a: Point, _ b: Point) {
    self.a = a
    self.b = b
  }

  // The point of the edge's line nearest to `p`.
  public func project(_ p: Point) -> Point {
    let dx = b.x - a.x
    let dy = b.y - a.y
    let lengthSquared = dx * dx + dy * dy
    guard lengthSquared > 0 else { return a }
    let t = ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared
    return Point(a.x + t * dx, a.y + t * dy)
  }

  // The distance from `p` to the edge's segment.
  public func distance(to p: Point) -> Double {
    let dx = b.x - a.x
    let dy = b.y - a.y
    let lengthSquared = dx * dx + dy * dy
    let t =
      lengthSquared > 0
      ? min(1, max(0, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared)) : 0
    return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
  }
}
