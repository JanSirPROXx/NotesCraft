import Foundation
import Testing

@testable import NoteCraftCore

private func word(_ text: String, _ x: Double, _ y: Double, w: Double = 40, h: Double = 20, sure: Bool = true)
  -> HandwrittenWord
{
  HandwrittenWord(text: text, bounds: Rect(x: x, y: y, width: w, height: h), sure: sure)
}

// Reading order: lines from the top, words from the left, whatever order the reader gave them in.
@Test func wordsComeInReadingOrder() {
  let lines = ReadingOrder.lines([
    word("Eier", 120, 100), word("2", 40, 300), word("Milch", 60, 100), word("Brot", 40, 60),
    word("1", 40, 100),
  ])
  #expect(lines.map { $0.map(\.text) } == [["Brot"], ["1", "Milch", "Eier"], ["2"]])
}

@Test func aLineThatTheReaderCutInTwoIsJoinedAgain() {
  // Two halves of one line, a little apart in height, stay one line; a line below is not joined.
  let lines = ReadingOrder.lines([word("Frühstück", 40, 100), word("heute", 200, 104), word("Abend", 40, 160)])
  #expect(lines.map { $0.map(\.text) } == [["Frühstück", "heute"], ["Abend"]])
}

@Test func plainTextKeepsLinesAndMarksUnsureWordsOnlyWhenAsked() {
  let lines = [[word("Milch", 0, 0), word("Brot", 0, 0, sure: false)], [word("Ei", 0, 30)]]
  #expect(HandwritingText.plain(lines) == "Milch Brot\nEi")
  #expect(HandwritingText.plain(lines, marked: true) == "Milch [Brot?]\nEi")
}

@Test func markdownItalicsUnsureWordsAndEscapesMarkup() {
  let line = [word("#1", 0, 0), word("*wichtig*", 0, 0, sure: false), word("a_b", 0, 0)]
  #expect(HandwritingText.markdown(line) == "\\#1 *\\*wichtig\\** a\\_b")
}

// The text box is as big as the writing: its letters are about as tall, its lines keep their distance, and
// a line that would run out of the width is made smaller rather than wrapped.
@Test func aTextBoxFitsTheWriting() {
  let writing = [[word("Milch", 40, 100, w: 100, h: 34)]]
  let fit = HandwritingText.fit(["Milch"], reading: writing, in: Rect(x: 40, y: 100, width: 300, height: 34))
  #expect(abs(fit.size - 34 / 0.85) < 0.01, "a word of 34 points is a font of 40")
  #expect(fit.width == 300)

  let long = HandwritingText.fit(
    [String(repeating: "x", count: 30)], reading: writing, in: Rect(x: 40, y: 100, width: 300, height: 34))
  #expect(long.size < 34 / 0.85, "smaller, so the line fits the width")
  #expect(long.size * 30 * 0.55 <= 300 + 0.01)
  #expect(long.size >= 9)
}

@Test func lineDistanceLimitsTheSizeOfSeveralLines() {
  // Lines 60 points apart: the font may not be bigger than 60 / 1.2, however tall the letters are.
  let reading = [[word("a", 0, 100, h: 60)], [word("b", 0, 160, h: 60)], [word("c", 0, 220, h: 60)]]
  let fit = HandwritingText.fit(["a", "b", "c"], reading: reading, in: Rect(x: 0, y: 100, width: 500, height: 180))
  #expect(fit.size <= 60 / 1.2 + 0.001)
}

@Test func theBoxKeepsTheLinesAndTheColourOfTheWriting() {
  let box = HandwritingText.box(
    text: "Milch\nBrot", reading: [[word("Milch", 40, 100, h: 30)], [word("Brot", 40, 140, h: 30)]],
    in: Rect(x: 40, y: 100, width: 200, height: 70), color: .red)
  #expect(box.origin == Point(40, 100) && box.text == "Milch\nBrot" && box.color == .red)
  #expect(box.layoutBounds.height >= 2 * box.size, "two lines are two lines")
}

// Tape hides what is under it: the words there are not converted, and the typed text under it is not shown.
@Test func whatTapeHidesIsNotRead() {
  var page = Page()
  page.strokes = [
    Stroke(samples: [Sample(point: Point(10, 10)), Sample(point: Point(60, 10))], width: 2),
    Stroke(samples: [Sample(point: Point(10, 200)), Sample(point: Point(60, 200))], width: 2),
  ]
  var tape = Stroke(samples: [Sample(point: Point(0, 200)), Sample(point: Point(100, 200))], width: 40)
  tape.tape = Tape(pattern: .plain, revealed: false)
  page.strokes.append(tape)
  let visible = Handwriting.visibleWriting(page.strokes)
  #expect(visible.map(\.id) == [page.strokes[0].id], "the ink under the strip is not writing for the reader")

  let words = [word("Geheim", 10, 190), word("Offen", 10, 0)]
  let shown = HandwritingText.uncovered([words], under: page.strokes)
  #expect(shown.first?.map(\.text) == ["Offen"])

  var hidden = TextBox(origin: Point(10, 190), text: "Geheim")
  hidden.boxWidth = 80
  page.texts = [hidden, TextBox(origin: Point(10, 20), text: "Offen")]
  let lines = HandwritingText.pageLines(page, reading: [])
  #expect(lines.map { $0.map(\.text).joined(separator: " ") } == ["Offen"], "the typed text under the strip is hidden too")
}

// The words under a strip are left out of what is found, so peeling one needs no new reading of the page.
@Test func tapeDoesNotChangeTheFingerprintOfTheWriting() {
  var stroke = Stroke(samples: [Sample(point: Point(10, 200)), Sample(point: Point(60, 200))], width: 2)
  var tape = Stroke(samples: [Sample(point: Point(0, 200)), Sample(point: Point(100, 200))], width: 40)
  tape.tape = Tape(pattern: .plain, revealed: false)
  let covered = Handwriting.fingerprint([stroke, tape])
  tape.tape?.revealed = true
  let revealed = Handwriting.fingerprint([stroke, tape])
  #expect(covered == revealed && covered == Handwriting.fingerprint([stroke]))
  #expect(Handwriting.visibleWriting([stroke, tape]).count == 1)
  stroke.samples = []
  #expect(Handwriting.fingerprint([stroke]).isEmpty)
}

@Test func contentDigestsAreTheSameForTheSameFile() {
  #expect(ContentDigest.of(Data("scan".utf8)) == ContentDigest.of(Data("scan".utf8)))
  #expect(ContentDigest.of(Data("scan".utf8)) != ContentDigest.of(Data("scan 2".utf8)))
  #expect(ContentDigest.of(Data()).count == 32)
}

@Test func markdownHasAHeadingPerPage() {
  let text = HandwritingText.markdownDocument(
    title: "Sitzung: Budget", pages: [(1, [[word("Budget", 0, 0)]]), (2, [])])
  #expect(text.hasPrefix("# Sitzung: Budget\n"))
  #expect(text.contains("## Page 1\n\nBudget\n"))
  #expect(text.contains("## Page 2\n"), "an empty page keeps its heading")
}

// A notebook saved before printed text and pictures were read still opens, and what is written now reads back.
@Test func recordsWithoutPrintedTextStillOpen() throws {
  let old = Data(
    #"{"pages":[{"id":"6F1D3A2B-0C4E-4B8A-9E1F-2A3B4C5D6E7F","reading":{"ink":"ab","reader":"v1","lines":[[["Budget",1,2,3,4,1]]]}}]}"#
      .utf8)
  let record = try JSONDecoder().decode(HandwritingRecord.self, from: old)
  #expect(record.pages.first?.printed == nil && record.pictures == nil)
  #expect(record.pages.first?.reading?.lines.first?.first?.text == "Budget")

  let id = UUID()
  let new = HandwritingRecord(
    pages: [
      .init(
        id: id, reading: nil,
        printed: PrintedReading(key: "pdf:ab#0", reader: "v1", lines: [[word("Scan", 1, 2)]]))
    ],
    pictures: ["ab": PictureReading(reader: "v1", width: 1000, height: 800, lines: [[word("Foto", 100, 160, w: 200, h: 40)]])])
  let back = try JSONDecoder().decode(HandwritingRecord.self, from: try JSONEncoder().encode(new))
  #expect(back == new)
}
