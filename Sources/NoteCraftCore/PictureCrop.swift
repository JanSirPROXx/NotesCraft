import Foundation

// Cropping a picture hides part of it without touching the picture file: `PageAsset.crop` holds the
// shown part as fractions of the whole picture, and `frame` is the shown part on the page. The whole
// picture's place on the page is worked out from the two, so cropping again starts from what it was.
extension PageAsset {
  // The smallest side a crop may leave, as a fraction of the whole picture.
  public static let smallestCrop = 0.05

  public var isCropped: Bool { crop != nil }

  // The whole picture as it is placed on the page, before it was cropped.
  public var wholeFrame: Rect {
    guard let crop, crop.width > 0, crop.height > 0 else { return frame }
    let width = frame.width / crop.width
    let height = frame.height / crop.height
    return Rect(
      x: frame.x - crop.x * width, y: frame.y - crop.y * height, width: width, height: height)
  }

  // The page's rotation of a vector (a picture turns about the centre of its frame).
  fileprivate var turned: (Point) -> Point {
    let c = cos(rotation)
    let s = sin(rotation)
    return { Point($0.x * c - $0.y * s, $0.x * s + $0.y * c) }
  }

  // Where a frame `inside` must be moved so that it turns about the same page point as `was`.
  // Turning is about each frame's own centre, so the offset between the centres, seen after the
  // turn, is what moves the frame: the part kept stays exactly where it was on the page.
  fileprivate func placed(_ inside: Rect, like was: Rect) -> Rect {
    let turn = turned
    let from = Point(inside.x + inside.width / 2, inside.y + inside.height / 2)
    let to = Point(was.x + was.width / 2, was.y + was.height / 2)
    let d = Point(to.x - from.x, to.y - from.y)
    let r = turn(d)
    let move = Point(d.x - r.x, d.y - r.y)
    return Rect(x: inside.x + move.x, y: inside.y + move.y, width: inside.width, height: inside.height)
  }

  // Shows `part` of the whole picture (fractions, 0...1). Nothing outside the picture is shown and
  // a part smaller than `smallestCrop` is not allowed. The whole picture again clears the crop.
  public mutating func crop(to part: Rect) {
    let whole = wholeFrame
    let x = min(1 - Self.smallestCrop, max(0, part.x))
    let y = min(1 - Self.smallestCrop, max(0, part.y))
    let width = min(1 - x, max(Self.smallestCrop, part.width))
    let height = min(1 - y, max(Self.smallestCrop, part.height))
    let unit = Rect(x: x, y: y, width: width, height: height)
    let kept = Rect(
      x: whole.x + unit.x * whole.width, y: whole.y + unit.y * whole.height,
      width: unit.width * whole.width, height: unit.height * whole.height)
    frame = placed(kept, like: frame)
    let isWhole = unit.x == 0 && unit.y == 0 && unit.width == 1 && unit.height == 1
    crop = isWhole ? nil : unit
  }

  public mutating func resetCrop() {
    guard crop != nil else { return }
    frame = placed(wholeFrame, like: frame)
    crop = nil
  }
}

public enum PictureCrop {
  // The part of a picture of the given pixel size that `part` (fractions) covers, rounded outwards.
  public static func pixels(_ part: Rect, width: Int, height: Int) -> (x: Int, y: Int, width: Int, height: Int) {
    let x0 = max(0, Int((part.x * Double(width)).rounded(.down)))
    let y0 = max(0, Int((part.y * Double(height)).rounded(.down)))
    let x1 = min(width, Int(((part.x + part.width) * Double(width)).rounded(.up)))
    let y1 = min(height, Int(((part.y + part.height) * Double(height)).rounded(.up)))
    return (x0, y0, max(1, x1 - x0), max(1, y1 - y0))
  }
}
