import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Every picture that goes into a notebook (camera, Photos, Files, a drop) passes here once: it is
// decoded straight to a bounded size with its orientation applied, and written again without any
// metadata. A 12-megapixel camera photo is then a few hundred kilobytes instead of several megabytes,
// a report with forty photos stays quick to open, and the location a photo was taken at never reaches
// the notebook. Pictures with transparency stay PNG so stickers keep their edges.
public enum ImageIntake {
  public static let maxSide = 2400
  public static let jpegQuality = 0.8

  public struct Prepared: Sendable, Equatable {
    public let data: Data
    public let fileExtension: String
  }

  // Decoding and encoding a photo takes tens of milliseconds; it never runs on the main actor.
  public static func prepared(_ data: Data, maxSide: Int = ImageIntake.maxSide) async throws
    -> Prepared
  {
    try await Task.detached(priority: .userInitiated) {
      try make(data, maxSide: maxSide)
    }.value
  }

  static func make(_ data: Data, maxSide: Int) throws -> Prepared {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
      throw PackageError.invalidAsset("image")
    }
    // The thumbnail path decodes to the bound instead of the full bitmap, and with the transform
    // option it turns the picture upright, so the stored file needs no orientation tag.
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceThumbnailMaxPixelSize: max(1, maxSide),
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
      throw PackageError.invalidAsset("image")
    }
    let output = NSMutableData()
    let transparent = hasAlpha(image)
    let type = transparent ? UTType.png : UTType.jpeg
    guard
      let destination = CGImageDestinationCreateWithData(
        output, type.identifier as CFString, 1, nil)
    else { throw PackageError.invalidAsset("image") }
    let encoding: CFDictionary? =
      transparent
      ? nil : [kCGImageDestinationLossyCompressionQuality: jpegQuality] as CFDictionary
    // Adding the bare image, with no properties, leaves out what the source carried (location, camera,
    // date). ImageIO still writes a small technical EXIF block (pixel size, colour space) into a JPEG.
    CGImageDestinationAddImage(destination, image, encoding)
    guard CGImageDestinationFinalize(destination) else { throw PackageError.invalidAsset("image") }
    return Prepared(data: output as Data, fileExtension: transparent ? "png" : "jpg")
  }

  private static func hasAlpha(_ image: CGImage) -> Bool {
    switch image.alphaInfo {
    case .none, .noneSkipFirst, .noneSkipLast: false
    default: true
    }
  }
}
