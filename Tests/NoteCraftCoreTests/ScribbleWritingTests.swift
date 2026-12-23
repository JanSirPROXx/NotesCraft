import Foundation
import Testing

@testable import NoteCraftCore

// Joined-up writing that goes back and forth as often as a scribble does. In units of the height of
// a small letter, y down.
private let zigzagWord: [Point] = (0..<16).flatMap { i -> [Point] in
  let x = Double(i) * 0.3
  return [Point(x, 1), Point(x + 0.12, 0.05)]
}
private let doubleM: [Point] = [
  Point(0, 0.1), Point(0, 1), Point(0.1, 0.1), Point(0.25, 0.1), Point(0.28, 1), Point(0.38, 0.1),
  Point(0.52, 0.1), Point(0.55, 1), Point(0.7, 0.1), Point(0.85, 0.1), Point(0.88, 1),
  Point(1.0, 0.1), Point(1.15, 0.1), Point(1.18, 1), Point(1.28, 0.1), Point(1.42, 0.1),
  Point(1.45, 1),
]
private let resistor: [Point] = [
  Point(0, 0.5), Point(0.15, 0), Point(0.3, 1), Point(0.45, 0), Point(0.6, 1), Point(0.75, 0),
  Point(0.9, 1), Point(1, 0.5),
]

private func written(_ shape: [Point], size: Double, slant: Double) -> [Point] {
  var path: [Point] = []
  for (a, b) in zip(shape, shape.dropFirst()) {
    for k in 0..<8 {
      let t = Double(k) / 8
      let x = a.x + (b.x - a.x) * t
      let y = a.y + (b.y - a.y) * t
      path.append(Point(100 + (x * 0.8 + (1 - y) * slant) * size, 100 + y * size))
    }
  }
  return path
}
private func line(_ from: Point, _ to: Point) -> Stroke {
  Stroke(samples: [Sample(point: from), Sample(point: to)], width: 2)
}

@Test(arguments: [8.0, 11, 14, 20, 30], [0.0, 0.2, 0.35])
func writingIsNeverTakenForAScribble(size s: Double, slant: Double) {
  // What is often already on the paper where a word is written.
  let around: [(String, Stroke)] = [
    ("a ruled line", line(Point(60, 100 + s * 0.9), Point(400, 100 + s * 0.9))),
    ("the dot of an i", line(Point(100 + s * 0.3, 100 + s * 0.2), Point(100 + s * 0.35, 100 + s * 0.25))),
    ("the letter before", line(Point(99, 100), Point(99, 100 + s))),
    ("a table border", line(Point(100 + s * 0.4, 20), Point(100 + s * 0.4, 200))),
  ]
  for (name, word) in [("minimum", zigzagWord), ("mm", doubleM)] {
    let path = written(word, size: s, slant: slant)
    for (what, stroke) in around {
      #expect(
        InkGestures.scratchOutcome(path, strokes: [stroke]) == nil, "\(name) across \(what)")
    }
    #expect(
      InkGestures.scratchOutcome(path, strokes: around.map(\.1)) == nil, "\(name) across them all")
  }
}

@Test(arguments: [11.0, 20, 40], [0.0, 0.2, 0.35])
func aZigzagAlongAWordStillErasesIt(size s: Double, slant: Double) throws {
  let letters = (0..<6).map { i -> Stroke in
    let x = 100 + Double(i) * s * 0.6
    return Stroke(
      samples: (0...12).map {
        Sample(point: Point(x + sin(Double($0) / 2) * s * 0.2, 100 + Double($0) / 12 * s))
      }, width: 1.5)
  }
  let away = line(Point(100, 100 + s * 4), Point(200, 100 + s * 4))
  let path = written(zigzagWord, size: s, slant: slant)
  let outcome = try #require(InkGestures.scratchOutcome(path, strokes: letters + [away]))
  #expect(outcome.strokes.contains(away))
  #expect(outcome.strokes.count <= 2, "the word under the zigzag goes")
}

@Test func aResistorDrawnAcrossAWireStaysADrawing() {
  let wire = line(Point(0, 110), Point(400, 110))
  #expect(InkGestures.scratchOutcome(written(resistor, size: 30, slant: 0), strokes: [wire]) == nil)
}
