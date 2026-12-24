import Foundation
import NoteCraftCore
import Testing

// "Thickness by speed" is a stored switch on the fountain pen's tip: nil (as in every older file)
// keeps the width following the speed, false keeps it steady.

private func line(spacing: Double, count: Int = 60) -> [Sample] {
  (0..<count).map { Sample(point: Point(Double($0) * spacing, 0)) }
}

private func settledWidth(_ widths: [Double]) -> Double { widths[widths.count / 2] }

@Test func theFountainPenStillThinsWithSpeedByDefault() {
  let slow = FountainInk.widths(for: line(spacing: 1), base: 4, tip: PenTip(), finished: false)
  let fast = FountainInk.widths(for: line(spacing: 12), base: 4, tip: PenTip(), finished: false)
  #expect(settledWidth(fast) < settledWidth(slow) * 0.8)
}

@Test func withThicknessBySpeedOffTheWidthDoesNotFollowTheSpeed() {
  var tip = PenTip()
  tip.varyWithSpeed = false
  let slow = FountainInk.widths(for: line(spacing: 1), base: 4, tip: tip, finished: false)
  let fast = FountainInk.widths(for: line(spacing: 12), base: 4, tip: tip, finished: false)
  let ratio = settledWidth(fast) / settledWidth(slow)
  #expect(abs(ratio - 1) < 0.02, "steady width at slow and fast speed: \(ratio)")
}

@Test func anOlderTipWithoutTheSwitchDecodesAsBefore() throws {
  let old = #"{"sharpness":0.5,"pressure":0.5,"flatness":0}"#
  let tip = try JSONDecoder().decode(PenTip.self, from: Data(old.utf8))
  #expect(tip.varyWithSpeed == nil)
  let standard = try JSONEncoder().encode(PenTip())
  #expect(!String(decoding: standard, as: UTF8.self).contains("varyWithSpeed"))
}
