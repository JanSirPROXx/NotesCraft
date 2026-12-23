import Foundation
import Testing

@testable import NoteCraftCore

private func line(_ points: [(Double, Double)], width: Double = 2) -> Stroke {
  Stroke(
    samples: points.map { Sample(point: Point($0.0, $0.1)) }, width: width)
}

@Suite struct SignatureTests {
  @Test func normalisedInkStartsAtTheOriginWithItsLongerSideAtTheUnit() throws {
    // Written at 1 pad point per unit, in a corner far from the origin of the pad.
    let strokes = [line([(300, 500), (500, 560)], width: 2)]
    let signature = try #require(SignatureInk.normalized(strokes))
    let box = signature.inkBounds
    #expect(box.x == 0)
    #expect(box.y == 0)
    #expect(max(box.width, box.height) == SignatureInk.unit)
    // The line keeps its width relative to the ink: 2 points at 200 points becomes 10 units.
    #expect(abs(signature.strokes[0].width - 10) < 1e-9)
  }

  @Test func normalisingKeepsTheProportionsOfTheInk() throws {
    let strokes = [line([(10, 10), (410, 110)])]
    let signature = try #require(SignatureInk.normalized(strokes))
    let box = signature.inkBounds
    #expect(abs(box.width / box.height - 4) < 1e-9)
  }

  @Test func emptyStrokesAreDroppedAndNothingWrittenIsNil() throws {
    #expect(SignatureInk.normalized([]) == nil)
    #expect(SignatureInk.normalized([Stroke(samples: [])]) == nil)
    let kept = try #require(
      SignatureInk.normalized([Stroke(samples: []), line([(0, 0), (30, 5)])]))
    #expect(kept.strokes.count == 1)
  }

  @Test func aSingleDotIsNotASignature() {
    #expect(SignatureInk.normalized([line([(5, 5), (5, 5)])]) == nil)
  }

  @Test func fittingKeepsProportionsAndCentresTheInk() {
    // 200 x 100 of ink in a 100 x 100 box: scale 0.5, the ink is 100 x 50, centred vertically.
    let fit = SignatureInk.fit(
      Rect(x: 0, y: 0, width: 200, height: 100), into: Rect(x: 10, y: 20, width: 100, height: 100))
    #expect(fit.scale == 0.5)
    #expect(fit.origin == Point(10, 45))
  }

  @Test func aStraightLineIsFittedByItsOneExtent() {
    let fit = SignatureInk.fit(
      Rect(x: 0, y: 0, width: 300, height: 0), into: Rect(x: 0, y: 0, width: 150, height: 80))
    #expect(fit.scale == 0.5)
    #expect(fit.origin == Point(0, 40))
  }

  @Test func placedStrokesLieInsideTheBoxWithNewIdentities() throws {
    let source = try #require(
      SignatureInk.normalized([line([(0, 0), (800, 200)]), line([(100, 300), (700, 50)])]))
    let box = Rect(x: 50, y: 400, width: 120, height: 60)
    let placed = SignatureInk.placed(source, in: box)
    #expect(placed.count == source.strokes.count)
    for (new, old) in zip(placed, source.strokes) {
      #expect(new.id != old.id)
      for sample in new.samples {
        #expect(box.contains(sample.point))
      }
    }
    let ink = Signature(strokes: placed).inkBounds
    let original = source.inkBounds
    #expect(abs(ink.width / ink.height - original.width / original.height) < 1e-6)
    #expect(ink.width <= box.width + 1e-6)
    #expect(ink.height <= box.height + 1e-6)
  }

  @Test func aSmallFieldDoesNotThickenTheLines() throws {
    let source = try #require(SignatureInk.normalized([line([(0, 0), (1000, 300)], width: 2)]))
    let placed = SignatureInk.placed(source, in: Rect(x: 0, y: 0, width: 50, height: 15))
    #expect(placed[0].width <= 2 * 0.5 + 1e-9)
    #expect(placed[0].width > 0)
  }

  @Test func theSizeOfThePadDoesNotChangeTheWeightOfTheLines() throws {
    // The same hand on a phone and on an iPad: the bigger signature has finer lines for its size.
    for pad in [300.0, 900] {
      let source = try #require(SignatureInk.normalized([line([(0, 0), (pad, pad / 4)], width: 2.2)]))
      let placed = SignatureInk.placed(source, in: Rect(x: 0, y: 0, width: 260, height: 65))
      #expect(abs(placed[0].width - max(0.6, 2.2 * 260 / pad)) < 1e-6)
    }
  }

  @Test func aSignatureRoundTripsThroughJSON() throws {
    let source = try #require(SignatureInk.normalized([line([(0, 0), (100, 40)])]))
    let data = try JSONEncoder().encode(source)
    let decoded = try JSONDecoder().decode(Signature.self, from: data)
    #expect(decoded.strokes.count == 1)
    #expect(decoded.inkBounds == source.inkBounds)
  }
}

@Suite struct SignaturePlacementTests {
  @Test func aFreeSignatureIsCentredAndKeepsItsProportions() throws {
    let signature = try #require(SignatureInk.normalized([line([(0, 0), (400, 100)])]))
    let box = SignatureInk.placementBox(for: signature, on: Point(600, 800))
    #expect(box.width == 240)
    #expect(abs(box.width / box.height - 4) < 1e-9)
    #expect(abs(box.x + box.width / 2 - 300) < 1e-9)
    #expect(abs(box.y + box.height / 2 - 400) < 1e-9)
  }

  @Test func aTallSignatureIsLimitedByTheHeightOfThePage() throws {
    let signature = try #require(SignatureInk.normalized([line([(0, 0), (100, 400)])]))
    let box = SignatureInk.placementBox(for: signature, on: Point(600, 400))
    #expect(box.height == 100)
    #expect(abs(box.width - 25) < 1e-9)
  }
}
