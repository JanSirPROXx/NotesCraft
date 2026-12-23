import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import NoteCraftCore

// A picture of `width` by `height` pixels, with `properties` (EXIF, GPS, orientation) written into it
// the way a camera writes a photo.
private func sourceImage(
  width: Int, height: Int, alpha: Bool = false, properties: [CFString: Any] = [:]
) throws -> Data {
  let space = CGColorSpaceCreateDeviceRGB()
  let info = alpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
  let context = try #require(
    CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
      space: space, bitmapInfo: info))
  context.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.9, alpha: alpha ? 0.5 : 1))
  context.fill(CGRect(x: 0, y: 0, width: width, height: height))
  let image = try #require(context.makeImage())
  let output = NSMutableData()
  let destination = try #require(
    CGImageDestinationCreateWithData(
      output, (alpha ? UTType.png : UTType.jpeg).identifier as CFString, 1, nil))
  CGImageDestinationAddImage(destination, image, properties as CFDictionary)
  #expect(CGImageDestinationFinalize(destination))
  return output as Data
}

private func size(of data: Data) throws -> (width: Int, height: Int) {
  let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
  let properties = try #require(
    CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
  return (
    try #require(properties[kCGImagePropertyPixelWidth] as? Int),
    try #require(properties[kCGImagePropertyPixelHeight] as? Int)
  )
}

private func metadata(of data: Data) throws -> [CFString: Any] {
  let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
  return (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
}

@Test func largePhotoIsBoundedAndEncodedAsJPEG() async throws {
  let photo = try sourceImage(width: 4032, height: 3024)
  let prepared = try await ImageIntake.prepared(photo)
  let result = try size(of: prepared.data)
  #expect(result.width == 2400)
  #expect(result.height == 1800)
  #expect(prepared.fileExtension == "jpg")
  #expect(prepared.data.count < photo.count)
}

@Test func photoIsOrientedUprightBeforeItIsStored() async throws {
  // Stored as 4000 by 3000 with orientation 6 (turned a quarter): it is shown as 3000 by 4000.
  let photo = try sourceImage(
    width: 4000, height: 3000, properties: [kCGImagePropertyOrientation: 6])
  let result = try size(of: try await ImageIntake.prepared(photo).data)
  #expect(result.width == 1800)
  #expect(result.height == 2400)
}

@Test func locationAndOtherMetadataNeverReachTheNotebook() async throws {
  let photo = try sourceImage(
    width: 800, height: 600,
    properties: [
      kCGImagePropertyGPSDictionary: [
        kCGImagePropertyGPSLatitude: 47.37,
        kCGImagePropertyGPSLatitudeRef: "N",
        kCGImagePropertyGPSLongitude: 8.54,
        kCGImagePropertyGPSLongitudeRef: "E",
      ],
      kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "inspection"],
      kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Camera"],
    ])
  // The source really carries the location, so the test would notice if it were kept.
  #expect(try metadata(of: photo)[kCGImagePropertyGPSDictionary] != nil)
  let prepared = try await ImageIntake.prepared(photo)
  let stored = try metadata(of: prepared.data)
  #expect(stored[kCGImagePropertyGPSDictionary] == nil)
  #expect(stored[kCGImagePropertyTIFFDictionary] == nil)
  #expect(stored[kCGImagePropertyExifDictionary].flatMap { ($0 as? [CFString: Any])?[kCGImagePropertyExifUserComment] } == nil)
}

@Test func pictureWithTransparencyStaysPNG() async throws {
  let sticker = try sourceImage(width: 300, height: 200, alpha: true)
  let prepared = try await ImageIntake.prepared(sticker)
  #expect(prepared.fileExtension == "png")
  #expect(try size(of: prepared.data).width == 300)
}

@Test func smallPictureIsNotEnlarged() async throws {
  let small = try sourceImage(width: 120, height: 90)
  let result = try size(of: try await ImageIntake.prepared(small).data)
  #expect(result.width == 120)
  #expect(result.height == 90)
}

@Test func unreadableDataIsRejected() async throws {
  await #expect(throws: PackageError.self) {
    try await ImageIntake.prepared(Data([0, 1, 2, 3]))
  }
}
