import Foundation
import Testing

@testable import NoteCraftCore

private func picture() -> PageAsset {
  PageAsset(filename: "photo.png", frame: Rect(x: 100, y: 200, width: 300, height: 200))
}

@Test func anUncroppedPictureHasNoCropKeyInItsFile() throws {
  var page = Page()
  page.images = [picture()]
  let json = String(decoding: try JSONEncoder().encode(page), as: UTF8.self)
  #expect(!json.contains("\"crop\""))
  let back = try JSONDecoder().decode(Page.self, from: JSONEncoder().encode(page))
  #expect(back.images.first?.crop == nil)
}

@Test func cropShowsAPartAndTheWholePictureStaysWhereItWas() {
  var image = picture()
  image.crop(to: Rect(x: 0.25, y: 0.5, width: 0.5, height: 0.5))
  #expect(image.crop == Rect(x: 0.25, y: 0.5, width: 0.5, height: 0.5))
  #expect(image.frame == Rect(x: 175, y: 300, width: 150, height: 100))
  let whole = image.wholeFrame
  #expect(abs(whole.x - 100) < 1e-9 && abs(whole.y - 200) < 1e-9)
  #expect(abs(whole.width - 300) < 1e-9 && abs(whole.height - 200) < 1e-9)
}

@Test func cropsStackAndResetReturnsTheWholePicture() {
  var image = picture()
  image.crop(to: Rect(x: 0.5, y: 0, width: 0.5, height: 1))
  image.crop(to: Rect(x: 0.5, y: 0, width: 0.5, height: 0.5))
  #expect(image.crop == Rect(x: 0.5, y: 0, width: 0.5, height: 0.5))
  #expect(abs(image.frame.x - 250) < 1e-9 && abs(image.frame.height - 100) < 1e-9)
  image.resetCrop()
  #expect(image.crop == nil)
  #expect(image.frame == picture().frame)
}

@Test func aCropStaysInsideThePictureAndKeepsAMinimumSize() {
  var image = picture()
  image.crop(to: Rect(x: 0.9, y: 0.9, width: 0.5, height: 0.0))
  let crop = image.crop
  #expect(crop != nil)
  #expect(crop!.x + crop!.width <= 1 + 1e-9)
  #expect(crop!.y + crop!.height <= 1 + 1e-9)
  #expect(crop!.height >= PageAsset.smallestCrop - 1e-9)
  image.crop(to: Rect(x: 0, y: 0, width: 1, height: 1))
  #expect(image.crop == nil)
}

@Test func thePixelsOfACropRoundOutwards() {
  let p = PictureCrop.pixels(Rect(x: 0.25, y: 0.5, width: 0.5, height: 0.5), width: 101, height: 50)
  #expect(p.x == 25)
  #expect(p.y == 25)
  #expect(p.width >= 50)
  #expect(p.height == 25)
}

@Test func aChangedCropIsAChangedPageAreaOnThePicture() {
  var old = Page()
  old.images = [picture()]
  var new = old
  new.images[0].crop(to: Rect(x: 0.5, y: 0.5, width: 0.5, height: 0.5))
  guard case .area(let area) = PageDiff.change(from: old, to: new) else {
    Issue.record("a changed crop should change an area")
    return
  }
  #expect(area.intersects(old.images[0].bounds))
}
