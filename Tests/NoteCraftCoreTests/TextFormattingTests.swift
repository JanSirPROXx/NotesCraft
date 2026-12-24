import Foundation
import Testing

@testable import NoteCraftCore

private func encoded(_ box: TextBox) throws -> Data {
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.sortedKeys]
  return try encoder.encode(box)
}

private func box(_ text: String) -> TextBox {
  var box = TextBox(origin: Point(10, 20), text: text)
  box.id = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
  return box
}

@Suite("Text formatting model")
struct TextFormattingTests {
  @Test("A plain box encodes without formatting keys and survives a round trip byte for byte")
  func plainBoxIsUnchanged() throws {
    let plain = box("Hello\nWorld 👍🏽")
    let data = try encoded(plain)
    let json = String(decoding: data, as: UTF8.self)
    #expect(!json.contains("\"runs\""))
    #expect(!json.contains("\"paragraphs\""))
    let decoded = try JSONDecoder().decode(TextBox.self, from: data)
    #expect(decoded.runs == nil)
    #expect(decoded.paragraphs == nil)
    #expect(try encoded(decoded) == data)
  }

  @Test("Formatting round trips and an older reader still gets the plain text")
  func formattedRoundTrip() throws {
    var formatted = box("Bold and list")
    formatted.setStyle(.bold, on: true, in: 0..<4)
    formatted.setParagraphKind(.checkDone, containing: 0)
    let data = try encoded(formatted)
    let decoded = try JSONDecoder().decode(TextBox.self, from: data)
    #expect(decoded == formatted)
    #expect(decoded.text == "Bold and list")
    // A reader that only knows `text` and `origin` (the older build's keys) still decodes the box.
    struct Older: Decodable {
      var text: String
      var origin: Point
    }
    let older = try JSONDecoder().decode(Older.self, from: data)
    #expect(older.text == "Bold and list")
    #expect(older.origin == Point(10, 20))
  }

  @Test("Styles are stored as runs and adjacent equal styles merge")
  func runsMerge() {
    var text = box("abcdef")
    text.setStyle(.italic, on: true, in: 0..<2)
    text.setStyle(.italic, on: true, in: 2..<4)
    #expect(text.runs == [TextRun(start: 0, length: 4, style: .italic)])
    text.setStyle(.italic, on: false, in: 1..<3)
    #expect(
      text.runs == [
        TextRun(start: 0, length: 1, style: .italic),
        TextRun(start: 3, length: 1, style: .italic),
      ])
    text.setStyle(.italic, on: false, in: 0..<6)
    #expect(text.runs == nil)
  }

  @Test("A selection that cuts an emoji with skin tone widens to the whole character")
  func emojiSelectionWidens() {
    // "a👍🏽b": the thumb with skin tone is 4 UTF-16 units (two scalars for each surrogate-pair emoji).
    var text = box("a👍🏽b")
    text.setStyle(.bold, on: true, in: 2..<3)
    #expect(text.runs == [TextRun(start: 1, length: 4, style: .bold)])
    #expect(text.styleUnits().count == 6)
  }

  @Test("Typing inside a bold word keeps it bold, typing at the very start is plain")
  func insertionInheritsStyle() {
    var text = box("bold")
    text.setStyle(.bold, on: true, in: 0..<4)
    text.replaceText(in: 2..<2, with: "XY")
    #expect(text.text == "boXYld")
    #expect(text.runs == [TextRun(start: 0, length: 6, style: .bold)])
    text.replaceText(in: 0..<0, with: "+")
    #expect(text.text == "+boXYld")
    #expect(text.style(at: 1) == [])
    #expect(text.runs == [TextRun(start: 1, length: 6, style: .bold)])
  }

  @Test("Deleting a styled part shrinks or removes its run, deleting an emoji removes the whole character")
  func deletionKeepsRuns() {
    var text = box("ab👍🏽cd")
    text.setStyle(.underline, on: true, in: 0..<8)
    text.replaceText(in: 2..<6, with: "")  // the emoji is units 2..<6
    #expect(text.text == "abcd")
    #expect(text.runs == [TextRun(start: 0, length: 4, style: .underline)])
    text.replaceText(in: 0..<4, with: "")
    #expect(text.text == "")
    #expect(text.runs == nil)
  }

  @Test("A deletion that cuts an emoji in half is widened, never leaves a broken surrogate pair")
  func deletionNeverSplitsCharacter() {
    var text = box("x👍🏽y")
    text.replaceText(in: 2..<3, with: "")  // lands inside the first emoji
    #expect(text.text == "xy")
  }

  @Test("A combining mark stays with its base letter in styles and deletion")
  func combiningMarks() {
    var text = box("e\u{301}x")
    text.setStyle(.bold, on: true, in: 0..<1)
    #expect(text.runs == [TextRun(start: 0, length: 2, style: .bold)])
    text.replaceText(in: 0..<1, with: "")
    #expect(text.text == "x")
    #expect(text.runs == nil)
  }

  @Test("A paragraph kind moves with its line and is dropped when its line start is deleted")
  func paragraphKindFollowsLine() {
    var text = box("one\ntwo")
    text.setParagraphKind(.bullet, containing: 5)
    #expect(text.paragraphs == [TextParagraph(start: 4, kind: .bullet)])
    #expect(text.paragraphKind(containing: 6) == .bullet)
    #expect(text.paragraphKind(containing: 0) == nil)

    // A line added above moves the bullet down.
    text.replaceText(in: 0..<0, with: "zero\n")
    #expect(text.paragraphs == [TextParagraph(start: 9, kind: .bullet)])
    #expect(text.paragraphKind(containing: 10) == .bullet)

    // Joining the bulleted line to the one above removes the bullet.
    text.replaceText(in: 8..<9, with: "")
    #expect(text.text == "zero\nonetwo")
    #expect(text.paragraphs == nil)
  }

  @Test("Typing in a bulleted line keeps its kind, and clearing the kind removes the entry")
  func paragraphKindTyping() {
    var text = box("item")
    text.setParagraphKind(.checkOpen, containing: 0)
    text.replaceText(in: 4..<4, with: " 👍🏽")
    #expect(text.paragraphs == [TextParagraph(start: 0, kind: .checkOpen)])
    text.setParagraphKind(nil, containing: 3)
    #expect(text.paragraphs == nil)
  }

  @Test("A new line inserted after a list item is plain until a kind is set on it")
  func newLineIsPlain() {
    var text = box("- a")
    text.setParagraphKind(.number, containing: 0)
    text.replaceText(in: 3..<3, with: "\nb")
    #expect(text.text == "- a\nb")
    #expect(text.paragraphKind(containing: 4) == nil)
    #expect(text.paragraphKind(containing: 0) == .number)
  }

  @Test("Return continues a list, numbers count on, and Return on an empty item ends the list")
  func returnContinuesList() {
    var text = box("a\n")
    text.setParagraphKind(.bullet, containing: 0)
    text.setParagraphKind(.bullet, containing: 2)
    let caret = text.pressReturn(at: 2)  // Return on the empty second item
    #expect(text.text == "a\n")
    #expect(text.paragraphs == [TextParagraph(start: 0, kind: .bullet)])
    #expect(caret == 2)

    var typed = box("one")
    typed.setParagraphKind(.number, containing: 0)
    let next = typed.pressReturn(at: 3)
    typed.replaceText(in: next..<next, with: "two")
    #expect(typed.text == "one\ntwo")
    #expect(typed.paragraphs == [TextParagraph(start: 0, kind: .number), TextParagraph(start: 4, kind: .number)])
  }

  @Test("Return in the middle of a list item moves the rest of it to a new item of the same kind")
  func returnSplitsItem() {
    var text = box("abcd")
    text.setParagraphKind(.checkOpen, containing: 0)
    let caret = text.pressReturn(at: 2)
    #expect(text.text == "ab\ncd")
    #expect(caret == 3)
    #expect(text.paragraphs == [TextParagraph(start: 0, kind: .checkOpen), TextParagraph(start: 3, kind: .checkOpen)])
  }

  @Test("Return in a plain paragraph is a plain line break")
  func returnInPlainText() {
    var text = box("x")
    let caret = text.pressReturn(at: 1)
    #expect(text.text == "x\n")
    #expect(caret == 2)
    #expect(text.paragraphs == nil)
  }
}

@Suite("Typing in a formatted text box")
struct FormattedTypingTests {
  private func list(_ text: String, _ kinds: [(Int, ParagraphKind)]) -> TextBox {
    var box = TextBox(origin: Point(0, 0), text: text)
    for (offset, kind) in kinds { box.setParagraphKind(kind, containing: offset) }
    return box
  }

  @Test func aNewItemIsNeverTicked() {
    var box = list("milk", [(0, .checkDone)])
    #expect(box.pressReturn(at: 4) == 5)
    #expect(box.paragraphs == [TextParagraph(start: 0, kind: .checkDone), TextParagraph(start: 5, kind: .checkOpen)])
    // In front of the text the tick goes down with it.
    box = list("milk", [(0, .checkDone)])
    box.type("\n", over: 0..<0)
    #expect(box.text == "\nmilk")
    #expect(box.paragraphs == [TextParagraph(start: 0, kind: .checkOpen), TextParagraph(start: 1, kind: .checkDone)])
  }

  @Test func returnAtTheEndOfALineBeforeAPlainOneContinuesTheList() {
    var box = list("one\nplain", [(0, .bullet)])
    box.type("\n", over: 3..<3)
    #expect(box.paragraphKind(containing: 4) == .bullet && box.paragraphKind(containing: 5) == nil)
  }

  @Test func pastedLinesBecomeItems() {
    var box = list("a", [(0, .number)])
    box.type("b\nc\nd", over: 1..<1)
    #expect(box.text == "ab\nc\nd" && box.paragraphs?.map(\.start) == [0, 3, 5])
    box = list("a", [])
    box.type("b\nc", over: 1..<1)
    #expect(box.paragraphs == nil)
  }

  @Test func emojiThatShareHalfTheirUnitsAreReplacedWhole() {
    var box = TextBox(origin: Point(0, 0), text: "x\u{1F600}y")
    box.setStyle(.bold, on: true, in: 0..<4)
    box.changeText(to: "x\u{1F601}y")
    #expect(Array(box.text.utf16) == Array("x\u{1F601}y".utf16))
    #expect(box.runs == [TextRun(start: 0, length: 4, style: .bold)])
    // An accent joins the letter before it.
    box.changeText(to: "x\u{301}\u{1F601}y")
    #expect(Array(box.text.utf16) == Array("x\u{301}\u{1F601}y".utf16))
    #expect(box.runs == [TextRun(start: 0, length: 5, style: .bold)])
  }

  // Whatever is typed, deleted and pasted, the text is the one asked for and the formatting fits it.
  @Test func anyChangeKeepsTextAndFormattingTogether() {
    var random = SystemRandomNumberGenerator()
    let pieces = ["a", "bc ", "\n", "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}", "\u{1F600}", "\u{1F601}", "\u{301}", "\n\n", "é"]
    var box = TextBox(origin: Point(0, 0), text: "")
    for step in 0..<3000 {
      let old = Array(box.text)
      let from = Int.random(in: 0...old.count, using: &random)
      let to = min(old.count, from + Int.random(in: 0...3, using: &random))
      let new = String(old[..<from]) + (pieces.randomElement(using: &random) ?? "") + String(old[to...])
      let wanted = new.count > 60 ? String(new.prefix(20)) : new
      box.changeText(to: wanted)
      #expect(box.text.utf16.elementsEqual(wanted.utf16), "step \(step)")
      let count = box.text.utf16.count
      if count > 0 {
        let a = Int.random(in: 0..<count, using: &random)
        box.setStyle([.bold, .italic, .underline].randomElement()!, on: .random(), in: a..<min(count, a + 4))
        box.setParagraphKind([nil, .bullet, .number, .checkDone].randomElement()!, containing: a)
      }
      let units = Array(box.text.utf16)
      #expect((box.runs ?? []).allSatisfy { $0.length > 0 && $0.start + $0.length <= count })
      #expect((box.paragraphs ?? []).allSatisfy { $0.start == 0 || units[$0.start - 1] == 10 }, "step \(step)")
      #expect(Set((box.paragraphs ?? []).map(\.start)).count == (box.paragraphs ?? []).count)
    }
  }

  @Test func aLineThatMovesUpKeepsItsKind() {
    var box = list("one\ntwo\nplain", [(0, .bullet), (4, .checkDone)])
    box.type("", over: 0..<4)
    #expect(box.text == "two\nplain" && box.paragraphs == [TextParagraph(start: 0, kind: .checkDone)])
    box.type("", over: 0..<4)
    #expect(box.text == "plain" && box.paragraphs == nil)
  }

  @Test func typedListsBecomeListsOfMarkdown() {
    var page = Page()
    var box = list(
      "Shopping\neggs [6]\nmilk\nfirst\nsecond", [(9, .checkOpen), (18, .checkDone), (23, .number), (29, .number)])
    box.setStyle(.bold, on: true, in: 0..<8)
    page.texts = [box]
    let lines = HandwritingText.pageLines(page, reading: [])
    #expect(lines.map(HandwritingText.markdown) == ["Shopping", "- [ ] eggs \\[6\\]", "- [x] milk", "1. first", "2. second"])
    #expect(HandwritingText.plain(lines) == "Shopping\n☐ eggs [6]\n☑ milk\n1. first\n2. second")
  }

  @Test func damagedOrLaterFormattingNeverKeepsANotebookClosed() throws {
    let json = """
      {"id":"6B1C0B8E-0000-4000-8000-000000000001","origin":{"x":1,"y":2},"text":"a\\nb","size":20,\
      "color":{"red":0,"green":0,"blue":0},"runs":[{"start":-5,"length":9223372036854775807,"style":255}],\
      "paragraphs":[{"start":-3,"kind":"star"},{"start":0,"kind":"bullet"},{"start":999,"kind":"number"}]}
      """
    var box = try JSONDecoder().decode(TextBox.self, from: Data(json.utf8))
    #expect(box.lineMarkers() == ["•", nil])
    #expect(box.styleUnits().count == 3)
    box.type("x\ny", over: 1..<2)
    box.changeText(to: "")
    #expect(box.text.isEmpty && box.lineMarkers().count == 1)
  }

  @Test func theLinesASelectionTouches() {
    let box = list("one\ntwo\nthree", [])
    #expect(box.paragraphStarts(in: 1..<1) == [0])
    #expect(box.paragraphStarts(in: 1..<4) == [0], "the caret stands before the second line, nothing of it is selected")
    #expect(box.paragraphStarts(in: 1..<5) == [0, 4])
    #expect(box.paragraphStarts(in: 0..<13) == [0, 4, 8])
    #expect(box.paragraphStarts(in: 13..<13) == [8])
  }
}
