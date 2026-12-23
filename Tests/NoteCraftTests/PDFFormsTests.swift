import CoreGraphics
import Foundation
import NoteCraftCore
import PDFKit
import Testing

@testable import NoteCraft

// Radio groups, signature fields and the page coordinates they use, checked against the PDFKit
// that reads the file (not a model of it): what a reader shows, and what survives a save.

// The page as the notebook shows it: grey values, one byte a point, y running up as PDFKit's own
// drawing does. Used to see what a page looks like, not to compare layouts.
@MainActor private func pixels(_ page: PDFPage, annotations: Bool) -> (Int, Int, [UInt8]) {
  let box = page.bounds(for: .mediaBox)
  let width = Int(box.width)
  let height = Int(box.height)
  var bytes = [UInt8](repeating: 255, count: width * height)
  bytes.withUnsafeMutableBytes { raw in
    guard
      let context = CGContext(
        data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
        bitmapInfo: CGImageAlphaInfo.none.rawValue)
    else { return }
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    if let reference = page.pageRef { context.drawPDFPage(reference) }
    if annotations { page.draw(with: .mediaBox, to: context) }
  }
  return (width, height, bytes)
}

// The mean grey of a box given in PDF points (y up), 255 is white.
private func meanGrey(_ image: (Int, Int, [UInt8]), _ box: CGRect) -> Double {
  let (width, height, bytes) = image
  var total = 0.0
  var count = 0.0
  for y in Int(box.minY)..<Int(box.maxY) {
    for x in Int(box.minX)..<Int(box.maxX) {
      let row = height - 1 - y
      total += Double(bytes[row * width + x])
      count += 1
    }
  }
  return count == 0 ? 255 : total / count
}

@MainActor private func radioGroup(pages: Bool = true) -> Data {
  var f = PDFFixture()
  let on = f.square(size: 10, gray: 0)
  let off = f.square(size: 10, gray: 1)
  let parent = f.reserve()
  let a = f.reserve()
  let b = f.reserve()
  let c = f.reserve()
  var first = PDFFixture.Page()
  first.annotations = [a, b]
  var second = PDFFixture.Page()
  second.annotations = [c]
  let widgets: [(Int, String, String)] = [(a, "A", "[100 600 110 610]"), (b, "B", "[200 600 210 610]"), (c, "C", "[100 500 110 510]")]
  for (number, name, rect) in widgets {
    f.set(
      number,
      "<< /Type /Annot /Subtype /Widget /Parent \(parent) 0 R /Rect \(rect) /F 4 /AS /Off /AP << /N << /\(name) \(on) 0 R /Off \(off) 0 R >> >> >>"
    )
  }
  f.set(
    parent,
    "<< /FT /Btn /Ff 32768 /T (Choice) /V /Off /Kids [\(a) 0 R \(b) 0 R \(c) 0 R] >>")
  _ = f.addPage(first)
  if pages { _ = f.addPage(second) } else { second.annotations = []; _ = f.addPage(second) }
  return f.finish(fields: [parent])
}

@MainActor private func radioFields(_ data: Data, page: Int) -> [PDFFormField] {
  PDFForms.fields(data, pageIndex: page, dimensions: Point(612, 792)).filter { $0.kind == .radio }
}

@MainActor private func states(_ data: Data) -> [String: Bool] {
  var result: [String: Bool] = [:]
  guard let document = PDFDocument(data: data) else { return result }
  for number in 0..<document.pageCount {
    for annotation in document.page(at: number)?.annotations ?? []
    where annotation.widgetControlType == .radioButtonControl {
      result[annotation.buttonWidgetStateString ?? "?"] = annotation.buttonWidgetState == .onState
    }
  }
  return result
}

@Suite @MainActor struct PDFRadioTests {
  @Test func aRadioGroupIsOneFieldAcrossItsPages() throws {
    let data = radioGroup()
    let first = radioFields(data, page: 0)
    let second = radioFields(data, page: 1)
    #expect(first.count == 1)
    #expect(second.count == 1)
    #expect(first[0].options.map(\.label) == ["A", "B", "C"])
    #expect(second[0].options.map(\.label) == ["A", "B", "C"])
    #expect(first[0].selection == "")
  }

  @Test func choosingAnOptionOnAnotherPageTurnsTheOthersOff() throws {
    var field = try #require(radioFields(radioGroup(), page: 1).first)
    field.selection = try #require(field.options.first { $0.label == "C" }).id
    let saved = try PDFForms.apply([field], to: radioGroup())
    let reopened = states(saved)
    #expect(reopened == ["A": false, "B": false, "C": true])
    let back = try #require(radioFields(saved, page: 1).first)
    #expect(back.selection == field.selection)
  }

  @Test func choosingAnotherOptionClearsThePreviousOne() throws {
    let start = radioGroup()
    var field = try #require(radioFields(start, page: 0).first)
    field.selection = field.options[0].id
    let once = try PDFForms.apply([field], to: start)
    var next = try #require(radioFields(once, page: 0).first)
    next.selection = next.options[1].id
    let twice = try PDFForms.apply([next], to: once)
    #expect(states(twice) == ["A": false, "B": true, "C": false])
  }

  @Test func noneSwitchesEveryWidgetOff() throws {
    let start = radioGroup()
    var field = try #require(radioFields(start, page: 0).first)
    field.selection = field.options[2].id
    let chosen = try PDFForms.apply([field], to: start)
    field.selection = ""
    let cleared = try PDFForms.apply([field], to: chosen)
    #expect(states(cleared) == ["A": false, "B": false, "C": false])
  }

  // PDFKit does not choose a radio from its label: only the state changes what a reader shows.
  @Test func settingTheLabelAloneDoesNotChooseAWidget() throws {
    let document = try #require(PDFDocument(data: radioGroup()))
    let annotation = try #require(document.page(at: 0)?.annotations.first)
    annotation.buttonWidgetStateString = "A"
    #expect(annotation.buttonWidgetState == .offState)
    #expect(annotation.buttonWidgetStateString == "A")
  }

  // Turning one widget of a group off clears the whole group, so a choice is made by switching the
  // others off first and the chosen one on last (`PDFForms.apply`).
  @Test func turningOneRadioOffClearsTheGroup() throws {
    let document = try #require(PDFDocument(data: radioGroup()))
    let annotations = try #require(document.page(at: 0)?.annotations)
    annotations[0].buttonWidgetState = .onState
    annotations[1].buttonWidgetState = .onState
    annotations[0].buttonWidgetState = .offState
    #expect(annotations.map { $0.buttonWidgetState } == [.offState, .offState])
  }

  // The label of a widget is the name of its on-state in the appearance, whether or not it is chosen.
  @Test func theLabelIsTheOnStateNameOfTheAppearance() throws {
    let document = try #require(PDFDocument(data: radioGroup()))
    let labels = document.page(at: 0)?.annotations.map { $0.buttonWidgetStateString ?? "" }
    #expect(labels == ["A", "B"])
  }

  @Test func theChosenOptionIsDrawnAndTheOthersAreNot() throws {
    let start = radioGroup()
    var field = try #require(radioFields(start, page: 0).first)
    field.selection = try #require(field.options.first { $0.label == "B" }).id
    let saved = try PDFForms.apply([field], to: start)
    let page = try #require(PDFDocument(data: saved)?.page(at: 0))
    let image = pixels(page, annotations: true)
    let chosen = meanGrey(image, CGRect(x: 200, y: 600, width: 10, height: 10))
    let other = meanGrey(image, CGRect(x: 100, y: 600, width: 10, height: 10))
    #expect(chosen < 64)
    #expect(other > 192)
  }
}

@Suite @MainActor struct PDFSignatureFieldTests {
  // A signature widget at PDF coordinates (100, 600)-(300, 700) on a page of the given rotation
  // and crop box.
  private func signatureFixture(rotate: Int = 0, crop: (Double, Double, Double, Double)? = nil) -> Data {
    var f = PDFFixture()
    let widget = f.reserve()
    var page = PDFFixture.Page(cropBox: crop, rotate: rotate)
    page.annotations = [widget]
    f.set(widget, "<< /Type /Annot /Subtype /Widget /FT /Sig /T (Sign here) /Rect [100 600 300 700] /F 4 >>")
    _ = f.addPage(page)
    return f.finish(fields: [widget])
  }

  private func signatureBox(_ data: Data, dimensions: Point) throws -> Rect {
    let fields = PDFForms.fields(data, pageIndex: 0, dimensions: dimensions)
    let field = try #require(fields.first { $0.kind == .signature })
    return try #require(field.boxes.first)
  }

  @Test func aSignatureFieldIsListedWithItsBoxInPageSpace() throws {
    // Unrotated: the top of the page is y = 792 in PDF space, so y = 600...700 is 92...192 down.
    let box = try signatureBox(signatureFixture(), dimensions: Point(612, 792))
    #expect(box == Rect(x: 100, y: 92, width: 200, height: 100))
  }

  @Test func aRotatedPageMapsTheBoxAsItIsShown() throws {
    // Rotated a quarter turn clockwise, the page is 792 wide and 612 high as shown, and PDF x
    // becomes the height from the top.
    let box = try signatureBox(signatureFixture(rotate: 90), dimensions: Point(792, 612))
    #expect(box == Rect(x: 600, y: 100, width: 100, height: 200))
  }

  @Test func aCropBoxDoesNotMoveTheBoxFromTheMediaBox() throws {
    let box = try signatureBox(
      signatureFixture(crop: (50, 50, 562, 742)), dimensions: Point(612, 792))
    #expect(box == Rect(x: 100, y: 92, width: 200, height: 100))
  }

  @Test func aSignedFieldGetsTheDrawnSignatureInsideItsBox() throws {
    var field = PDFFormField(id: "sig", name: "Sign", kind: .signature, boxes: [Rect(x: 100, y: 92, width: 200, height: 100)])
    field.signed = true
    let line = Stroke(samples: [Sample(point: Point(0, 0)), Sample(point: Point(400, 100))], width: 2)
    let signature = try #require(SignatureInk.normalized([line]))
    let strokes = PDFForms.strokes(for: [field], signature: signature)
    #expect(!strokes.isEmpty)
    for stroke in strokes {
      for sample in stroke.samples {
        #expect(Rect(x: 102, y: 94, width: 196, height: 96).contains(sample.point))
      }
    }
  }

  @Test func anUnsignedFieldGetsNothing() throws {
    let field = PDFFormField(id: "sig", name: "Sign", kind: .signature, boxes: [Rect(x: 0, y: 0, width: 100, height: 50)])
    let line = Stroke(samples: [Sample(point: Point(0, 0)), Sample(point: Point(10, 10))], width: 2)
    let signature = try #require(SignatureInk.normalized([line]))
    #expect(PDFForms.strokes(for: [field], signature: signature).isEmpty)
    #expect(PDFForms.strokes(for: [field], signature: nil).isEmpty)
  }
}
