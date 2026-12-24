import Foundation
import Testing

#if os(macOS)
  import AppKit
#else
  import UIKit
#endif

@testable import NoteCraft
@testable import NoteCraftCore

#if os(macOS)
  private func isBold(_ value: Any?) -> Bool {
    (value as? NSFont)?.fontDescriptor.symbolicTraits.contains(.bold) == true
  }
#else
  private func isBold(_ value: Any?) -> Bool {
    (value as? UIFont)?.fontDescriptor.symbolicTraits.contains(.traitBold) == true
  }
#endif

@MainActor
@Suite("Text box styled text")
struct TextBoxTextTests {
  init() { wakePDFKit() }

  private func box(_ text: String) -> TextBox {
    TextBox(origin: Point(0, 0), text: text)
  }

  @Test("Markers are drawn for list paragraphs only and numbers count up within a list")
  func markers() {
    var text = box("plain\none\ntwo\nthree")
    text.setParagraphKind(.number, containing: 6)
    text.setParagraphKind(.number, containing: 10)
    text.setParagraphKind(.checkDone, containing: 14)
    let drawn = TextBoxText.attributed(text).string
    #expect(drawn == "plain\n1.\tone\n2.\ttwo\n☑\tthree")
  }

  @Test("A plain box draws its text unchanged")
  func plainText() {
    let drawn = TextBoxText.attributed(box("Hello 👍🏽\nWorld")).string
    #expect(drawn == "Hello 👍🏽\nWorld")
  }

  @Test("Bold and strikethrough reach the drawn range and nothing else")
  func runsAreDrawn() {
    var text = box("abcdef")
    text.setStyle(.bold, on: true, in: 1..<3)
    text.setStyle(.strikethrough, on: true, in: 2..<4)
    let drawn = TextBoxText.attributed(text)
    #expect(isBold(drawn.attribute(.font, at: 1, effectiveRange: nil)))
    #expect(!isBold(drawn.attribute(.font, at: 0, effectiveRange: nil)))
    #expect(drawn.attribute(.strikethroughStyle, at: 3, effectiveRange: nil) != nil)
    #expect(drawn.attribute(.strikethroughStyle, at: 4, effectiveRange: nil) == nil)
    #expect(drawn.attribute(.underlineStyle, at: 1, effectiveRange: nil) == nil)
  }

  @Test("A plain box draws the same pixels as the text drawing it replaced")
  func plainBoxPixelsUnchanged() throws {
    var box = TextBox(origin: Point(10, 10), text: "Hello\nWorld, a plain box")
    box.size = 20
    let rect = CGRect(x: 10, y: 10, width: 220, height: 70)
    let width = 260
    let height = 100
    func render(_ draw: () -> Void) throws -> [UInt8] {
      let context = try #require(
        CGContext(
          data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
      draw()
      NSGraphicsContext.restoreGraphicsState()
      let data = try #require(context.data)
      return Array(UnsafeRawBufferPointer(start: data, count: width * height * 4))
    }
    // The text drawing of the renderer before the builder existed.
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = .left
    let before = try render {
      (box.text as NSString).draw(
        in: rect,
        withAttributes: [
          .font: NSFont.systemFont(ofSize: 20),
          .foregroundColor: NSColor(cgColor: PageRenderer.color(box.color)) ?? .black,
          .paragraphStyle: paragraph,
        ])
    }
    let after = try render { TextBoxText.attributed(box).draw(in: rect) }
    #expect(before.contains { $0 != 0 })
    #expect(before == after)
  }

  @Test("The editor's text has the indents of the drawn one, also on an empty item")
  func editorIndents() {
    var text = box("a\n")
    text.setParagraphKind(.checkOpen, containing: 0)
    text.setParagraphKind(.checkOpen, containing: 2)
    let edited = TextBoxText.attributed(text, markers: false)
    #expect(edited.string == text.text)
    let style = edited.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
    #expect(style?.firstLineHeadIndent == 26 && style?.headIndent == 26)
    let typing = TextBoxText.typingAttributes(text, at: 2, style: .bold)
    #expect((typing[.paragraphStyle] as? NSParagraphStyle)?.firstLineHeadIndent == 26)
    #expect(isBold(typing[.font]))
  }

  @Test("The items of a long numbered list line up")
  func numbersLineUp() {
    var text = box((1...11).map { "item \($0)" }.joined(separator: "\n"))
    for start in text.paragraphStarts(in: 0..<text.text.utf16.count) { text.setParagraphKind(.number, containing: start) }
    let rows = TextBoxText.rows(text)
    #expect(rows.map(\.number) == Array(1...11))
    #expect(Set(rows.map(\.indent)).count == 1)
    let number = NSAttributedString(string: "11.", attributes: [.font: TextBoxText.baseFont(text)])
    #expect(number.size().width < rows[0].indent)
  }

  @Test("A tap finds the check box it is on, and the nearest one of a tight list")
  func checkBoxUnderATap() {
    var text = TextBox(origin: Point(100, 200), text: "Shopping\neggs\nmilk")
    text.size = 16
    text.setParagraphKind(.checkOpen, containing: 9)
    text.setParagraphKind(.checkDone, containing: 14)
    let line = 19.1
    func hit(_ x: Double, _ row: Double) -> Int? {
      CheckBoxTaps.paragraph(in: text, at: Point(x, 200 + (row + 0.5) * line), tolerance: 14)
    }
    #expect(hit(108, 0) == 9, "a little above the first box")
    #expect(hit(108, 1) == 9)
    #expect(hit(108, 2) == 14)
    #expect(hit(90, 2) == 14, "beside it")
    #expect(hit(160, 1) == nil, "on the word")
    #expect(hit(108, 4) == nil)
    text.rotation = 0.2
    #expect(hit(108, 1) == nil)
  }

  @Test("The empty and the ticked box come from one font")
  func checkBoxesMatch() {
    var text = box("a")
    for kind in [ParagraphKind.checkOpen, .checkDone] {
      text.setParagraphKind(kind, containing: 0)
      let font = TextBoxText.markerFont(text, TextBoxText.rows(text)[0]) as CTFont
      var glyphs: [CGGlyph] = [0, 0]
      #expect(CTFontGetGlyphsForCharacters(font, [0x2610, 0x2611], &glyphs, 2))
    }
  }
}
