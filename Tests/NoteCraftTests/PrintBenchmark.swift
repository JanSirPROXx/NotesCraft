import CoreGraphics
import CoreText
import Foundation
import ImageIO
import NoteCraftCore
import Testing

@testable import NoteCraft

// How long one page of printed text takes to be read, from the file: a scanned A4 page (a PDF page without a
// text layer, drawn at the size the app uses) and the same page as a picture. Printed text is made here, so
// the numbers say what it costs, not how well it is read:
//
//   NOTECRAFT_PRINT=1 swift test -c release -Xswiftc -enable-testing --filter PrintBenchmark
private let on = ProcessInfo.processInfo.environment["NOTECRAFT_PRINT"] != nil

private let lines = [
  "Heute war die Sitzung mit dem Vorstand. Wir haben über das Budget für das nächste Jahr gesprochen",
  "und beschlossen, dass die Werkstatt in Zürich neue Maschinen bekommt. Frau Müller schickt bis Freitag",
  "eine Liste der Lieferanten. Die Prüfung der Verträge dauert noch zwei Wochen, danach können wir bestellen.",
  "Offene Fragen: Wer übernimmt die Schulung? Wie lange läuft die Garantie? Gibt es Ersatzteile im Lager?",
  "Nächster Termin ist am Donnerstag um neun Uhr im grossen Saal. Bitte die Unterlagen vorher lesen.",
]

// The page as an image of printed text, as a scanner makes it.
private func scan(width: Int, height: Int) -> CGImage {
  let context = CGContext(
    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
  context.setFillColor(CGColor(gray: 1, alpha: 1))
  context.fill(CGRect(x: 0, y: 0, width: width, height: height))
  let font = CTFontCreateWithName("Helvetica" as CFString, Double(width) / 50, nil)
  var y = Double(height) - Double(width) / 8
  for line in lines {
    let attributes = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: CGColor(gray: 0, alpha: 1)] as CFDictionary
    let text = CFAttributedStringCreate(nil, line as CFString, attributes)!
    context.textPosition = CGPoint(x: Double(width) / 10, y: y)
    CTLineDraw(CTLineCreateWithAttributedString(text), context)
    y -= Double(width) / 16
  }
  return context.makeImage()!
}

private func pdf(of image: CGImage) -> Data {
  let data = NSMutableData()
  var box = CGRect(x: 0, y: 0, width: 595, height: 842)
  let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
  context.beginPDFPage(nil)
  context.draw(image, in: box)
  context.endPDFPage()
  context.closePDF()
  return data as Data
}

@Test(.enabled(if: on)) func aScannedPageIsReadInSeconds() async throws {
  let image = scan(width: 2200, height: 3111)
  let data = pdf(of: image)
  var page = Page()
  page.backgroundPDF = "scan.pdf"
  page.backgroundPage = 0
  page.backgroundSize = Point(595, 842)
  let digests = ["scan.pdf": ContentDigest.of(data)]
  let reader = VisionHandwriting(preferred: ["de-CH", "en-CH"])
  let clock = ContinuousClock()

  let start = clock.now
  let result = try await PrintReader.read(
    page, assets: ["scan.pdf": data], digests: digests, pictures: [:], reader: reader, version: reader.version)
  let took = clock.now - start
  let words = result.lines.flatMap { $0 }.count
  print("PRINT scanned A4 page, PDF to words: \(took), \(words) words")

  // The same page as a picture on a page: the picture is decoded at most 2200 pixels wide.
  let mark = NSMutableData()
  let destination = CGImageDestinationCreateWithData(mark, "public.png" as CFString, 1, nil)!
  CGImageDestinationAddImage(destination, image, nil)
  CGImageDestinationFinalize(destination)
  var picture = Page()
  picture.images = [PageAsset(filename: "photo.png", frame: Rect(x: 40, y: 60, width: 515, height: 742))]
  let photo = mark as Data
  let start2 = clock.now
  let read = try await PrintReader.read(
    picture, assets: ["photo.png": photo], digests: ["photo.png": ContentDigest.of(photo)], pictures: [:],
    reader: reader, version: reader.version)
  print("PRINT picture of an A4 page to words: \(clock.now - start2), \(read.lines.flatMap { $0 }.count) words")
  #expect(words > 0)
}
