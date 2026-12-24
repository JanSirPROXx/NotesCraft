import Foundation
import Testing

@testable import NoteCraftCore

@Test func aCentimetreIsAPointsCountOf72PerInch() {
  #expect(abs(RulerUnit.centimetres.pointsPerUnit - 28.3465) < 0.001)
  #expect(RulerUnit.inches.pointsPerUnit == 72)
  #expect(RulerUnit.centimetres.length == 15)
  #expect(RulerUnit.inches.symbol == "in")
}

@Test func theRulerStopsGentlyAtZeroFortyFiveAndNinety() {
  let near45 = RulerAngle.snapped(.pi / 4 + 0.02)
  #expect(near45.stop == .pi / 4)
  #expect(abs(near45.angle - .pi / 4) < 1e-12)
  let far = RulerAngle.snapped(.pi / 8)
  #expect(far.stop == nil)
  #expect(abs(far.angle - .pi / 8) < 1e-12)
  #expect(RulerAngle.snapped(-0.01).stop == 0)
  #expect(RulerAngle.snapped(.pi / 2 - 0.03).stop == .pi / 2)
}

@Test func degreesCountFromZeroToThreeHundredFiftyNine() {
  #expect(RulerAngle.degrees(0) == 0)
  #expect(RulerAngle.degrees(-.pi / 2) == 270)
  #expect(RulerAngle.degrees(.pi / 4) == 45)
  #expect(RulerAngle.degrees(2 * .pi + 0.001) == 0)
}

@Test func aStrokeStartingBesideAnEdgeIsTakenToItsLine() {
  let edge = RulerEdge(Point(0, 10), Point(100, 10))
  #expect(edge.project(Point(40, 14)) == Point(40, 10))
  #expect(edge.project(Point(-30, 3)) == Point(-30, 10), "the line goes on beyond the ends")
  #expect(abs(edge.distance(to: Point(120, 10)) - 20) < 1e-9, "the segment ends at its ends")
  let degenerate = RulerEdge(Point(5, 5), Point(5, 5))
  #expect(degenerate.project(Point(9, 9)) == Point(5, 5))
}
