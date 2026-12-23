import Foundation

// A drawn signature, kept on the device so it can be placed on a page or in a PDF signature
// field. It is a picture of the person's handwriting, not a certified electronic signature: the
// app never presents it as one.
public struct Signature: Codable, Equatable, Sendable {
  public var strokes: [Stroke]

  public init(strokes: [Stroke]) { self.strokes = strokes }

  public var isEmpty: Bool { strokes.allSatisfy { $0.samples.isEmpty } }

  // The box of the ink's points, without the width of the lines (what a field is fitted to).
  public var inkBounds: Rect { SignatureInk.inkBounds(of: strokes) }
}

public enum SignatureInk {
  // Ink is stored with its longer side at this many points, so a signature written on a big pad
  // and one written on a phone are placed at the same size for the same fit.
  public static let unit = 1000.0

  // Turns the ink of the pad into a signature: moved so the ink starts at the origin, scaled so
  // its longer side is `unit`, and the lines scaled with it. Empty strokes are dropped. Returns nil
  // when nothing was written.
  public static func normalized(_ strokes: [Stroke]) -> Signature? {
    let drawn = strokes.filter { !$0.samples.isEmpty }
    guard !drawn.isEmpty else { return nil }
    let box = inkBounds(of: drawn)
    let extent = max(box.width, box.height)
    let factor = extent > 0 ? unit / extent : 1
    let result = drawn.map { stroke -> Stroke in
      var copy = stroke
      copy.samples = stroke.samples.map { sample in
        var moved = sample
        moved.point = Point(
          (sample.point.x - box.x) * factor, (sample.point.y - box.y) * factor)
        return moved
      }
      copy.width = stroke.width * factor
      return copy
    }
    let signature = Signature(strokes: result)
    return signature.inkBounds.width == 0 && signature.inkBounds.height == 0
      ? nil : signature
  }

  // Where ink goes so it fills `box` as far as its proportions allow, centred in it. Returns the
  // scale and the point the ink's top left corner lands on. A straight line (no height) or a
  // straight vertical line is fitted by its one extent.
  public static func fit(_ ink: Rect, into box: Rect) -> (scale: Double, origin: Point) {
    let widthScale = ink.width > 0 ? box.width / ink.width : Double.infinity
    let heightScale = ink.height > 0 ? box.height / ink.height : Double.infinity
    var scale = min(widthScale, heightScale)
    if !scale.isFinite || scale <= 0 { scale = 1 }
    let width = ink.width * scale
    let height = ink.height * scale
    let origin = Point(box.x + (box.width - width) / 2, box.y + (box.height - height) / 2)
    return (scale, origin)
  }

  // The strokes of a signature laid into `box` on a page, with new identities so the placed
  // copy is an ordinary object of the page. Lines get thinner only when the signature is much
  // smaller than its unit, never thicker, so a tiny field does not turn the ink into a blob.
  public static func placed(_ signature: Signature, in box: Rect) -> [Stroke] {
    let ink = signature.inkBounds
    let (scale, origin) = fit(ink, into: box)
    let lineScale = min(1, max(0.5, scale))
    return signature.strokes.map { stroke in
      var copy = stroke
      copy.id = UUID()
      copy.samples = stroke.samples.map { sample in
        var moved = sample
        moved.point = Point(
          origin.x + (sample.point.x - ink.x) * scale,
          origin.y + (sample.point.y - ink.y) * scale)
        return moved
      }
      copy.width = stroke.width * lineScale
      return copy
    }
  }

  // Where a signature goes when it is added to a page rather than to a field: centred, about a
  // third of the page wide and never taller than a quarter of it, keeping its proportions.
  public static func placementBox(for signature: Signature, on page: Point) -> Rect {
    let ink = signature.inkBounds
    var width = min(260, page.x * 0.4)
    var height = ink.width > 0 ? width * ink.height / ink.width : 0
    if height > page.y * 0.25 {
      height = page.y * 0.25
      width = ink.height > 0 ? height * ink.width / ink.height : width
    }
    return Rect(x: (page.x - width) / 2, y: (page.y - height) / 2, width: width, height: height)
  }

  public static func inkBounds(of strokes: [Stroke]) -> Rect {
    let points = strokes.flatMap(\.samples).map(\.point)
    guard let first = points.first else { return Rect(x: 0, y: 0, width: 0, height: 0) }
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
    return Rect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
  }
}
