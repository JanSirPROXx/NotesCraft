import Foundation

// A small PDF written by hand, so the form and page tests control every object: the appearance
// states of a radio group, the rotation and the crop box of a page. PDFKit reads it like any file.
struct PDFFixture {
  struct Page {
    var mediaBox: (Double, Double, Double, Double) = (0, 0, 612, 792)
    var cropBox: (Double, Double, Double, Double)?
    var rotate = 0
    var annotations: [Int] = []  // object numbers of the widgets on this page
  }

  private var bodies: [Int: String] = [:]
  private var nextObject = 3  // 1 is the catalog and 2 the page tree, written by `finish`
  private var pageNumbers: [Int] = []

  init() {}

  mutating func reserve() -> Int {
    defer { nextObject += 1 }
    return nextObject
  }

  // A form XObject that is a filled square, the appearance of a checked box or button.
  mutating func square(size: Double, gray: Double) -> Int {
    let number = reserve()
    let content = "\(gray) g 0 0 \(size) \(size) re f"
    bodies[number] =
      "<< /Type /XObject /Subtype /Form /BBox [0 0 \(size) \(size)] /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream"
    return number
  }

  mutating func set(_ number: Int, _ body: String) { bodies[number] = body }

  // A Helvetica font object, for the default resources of text fields.
  mutating func helvetica() -> Int {
    let number = reserve()
    bodies[number] = "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"
    return number
  }

  mutating func addPage(_ page: Page) -> Int {
    let number = reserve()
    pageNumbers.append(number)
    var box = "[\(page.mediaBox.0) \(page.mediaBox.1) \(page.mediaBox.2) \(page.mediaBox.3)]"
    var entries = "/Type /Page /Parent 2 0 R /MediaBox \(box) /Rotate \(page.rotate)"
    if let crop = page.cropBox {
      box = "[\(crop.0) \(crop.1) \(crop.2) \(crop.3)]"
      entries += " /CropBox \(box)"
    }
    if !page.annotations.isEmpty {
      entries += " /Annots [" + page.annotations.map { "\($0) 0 R" }.joined(separator: " ") + "]"
    }
    bodies[number] = "<< \(entries) >>"
    return number
  }

  // The catalog (1), the page tree (2) and the AcroForm with its top-level fields, filled in last.
  // `acroForm` is written into the AcroForm dictionary as it is (default resources, say).
  mutating func finish(fields: [Int] = [], acroForm: String = "") -> Data {
    bodies[1] = "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [" + fields.map { "\($0) 0 R" }.joined(separator: " ") + "] \(acroForm) >> >>"
    bodies[2] = "<< /Type /Pages /Kids [" + pageNumbers.map { "\($0) 0 R" }.joined(separator: " ") + "] /Count \(pageNumbers.count) >>"
    var out = "%PDF-1.7\n%\u{E2}\u{E3}\n"
    var offsets: [Int: Int] = [:]
    let count = nextObject - 1
    for number in 1...count {
      offsets[number] = out.utf8.count
      out += "\(number) 0 obj\n\(bodies[number] ?? "<< >>")\nendobj\n"
    }
    let xref = out.utf8.count
    out += "xref\n0 \(count + 1)\n0000000000 65535 f \n"
    for number in 1...count {
      out += String(format: "%010d 00000 n \n", offsets[number] ?? 0)
    }
    out += "trailer\n<< /Size \(count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
    return Data(out.utf8)
  }
}
