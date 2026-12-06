import NoteCraftCore
import Testing

@Test func inkReplayTravelsAlongThePathRatherThanCountingSamples() throws {
  var page = Page()
  let stroke = Stroke(samples: [
    Sample(point: Point(0, 0)), Sample(point: Point(10, 0), pressure: 0.2),
    Sample(point: Point(100, 0), pressure: 0.8),
  ])
  page.strokes = [stroke]
  let replay = InkReplay(page: page)

  #expect(replay.frame(at: 0).strokes.isEmpty)
  let halfway = try #require(replay.frame(at: replay.duration / 2).strokes.first)
  let tip = try #require(halfway.samples.last)
  #expect(halfway.id == stroke.id)
  #expect(tip.point == Point(50, 0))
  #expect(abs(tip.pressure - (0.2 + 0.6 * 4 / 9)) < 0.001)
  #expect(replay.frame(at: replay.duration) == page)
}

@Test func inkReplayPreservesTapeAndRevealsLinkedAnswersAfterTheInk() throws {
  var page = Page()
  let dot = Stroke(samples: [Sample(point: Point(20, 20))])
  var outline = Stroke(samples: [Sample(point: Point(30, 30)), Sample(point: Point(130, 30))])
  outline.fillColor = .ink
  var cover = Stroke(samples: [Sample(point: Point(10, 20)), Sample(point: Point(29, 20))])
  cover.tape = Tape()
  var answer = TextBox(origin: Point(140, 30), text: "42")
  answer.calculation = CalculationLink(
    strokeIDs: [dot.id, outline.id], expression: "42", state: .done, recognizerVersion: 1)
  page.texts = [answer]
  page.strokes = [dot, cover, outline]
  let replay = InkReplay(page: page)

  #expect(replay.frame(at: 0).strokes == [cover])
  #expect(replay.frame(at: 0.13).strokes == [dot, cover])
  let drawing = replay.frame(at: replay.duration - 0.01)
  #expect(drawing.strokes.map(\.id) == [dot.id, outline.id, cover.id])
  #expect(drawing.strokes[1].fillColor == nil)
  #expect(drawing.texts.isEmpty)
  #expect(replay.frame(at: replay.duration).texts == [answer])
}

@Test func inkReplayHandlesPagesWithoutInk() {
  var page = Page()
  page.strokes = [Stroke(samples: [])]
  let replay = InkReplay(page: page)

  #expect(replay.duration == 0)
  #expect(replay.frame(at: -1) == page)
  #expect(replay.frame(at: 0) == page)
}
