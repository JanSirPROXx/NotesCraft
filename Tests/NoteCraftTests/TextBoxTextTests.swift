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
}
