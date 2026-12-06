import Foundation

/// Reconstructs the surviving ink in its stored order. Distance along the path gives
/// unevenly spaced samples a steady pace without adding timestamps to the file format.
public struct InkReplay: Sendable {
  private struct Entry: Sendable {
    let stroke: Stroke
    let start: Double
    let end: Double
    let distances: [Double]

    func partial(at time: Double) -> Stroke {
      let target = distances[distances.count - 1] * ((time - start) / (end - start))
      let next = InkReplay.firstIndex(count: distances.count) { distances[$0] > target }
      var stroke = stroke
      stroke.samples = Array(stroke.samples.prefix(next))
      stroke.fillColor = nil  // A fill would close the unfinished outline across its middle.
      if next > 0, next < distances.count, target > distances[next - 1] {
        let a = stroke.samples[next - 1]
        let b = self.stroke.samples[next]
        let fraction = (target - distances[next - 1]) / (distances[next] - distances[next - 1])
        stroke.samples.append(Sample(
          point: Point(
            a.point.x + (b.point.x - a.point.x) * fraction,
            a.point.y + (b.point.y - a.point.y) * fraction),
          pressure: a.pressure + (b.pressure - a.pressure) * fraction,
          altitude: a.altitude + (b.altitude - a.altitude) * fraction))
      }
      return stroke
    }
  }

  private let page: Page
  private let entries: [Entry]
  private let tape: [Stroke]
  private let textRevealTimes: [Double]
  public let duration: Double

  public init(page: Page) {
    var entries: [Entry] = []
    var tape: [Stroke] = []
    var ends: [UUID: Double] = [:]
    var start = 0.0
    for stroke in page.strokes {
      if stroke.isTape {
        tape.append(stroke)
        continue
      }
      guard let first = stroke.samples.first else { continue }
      var previous = first.point
      var length = 0.0
      var distances: [Double] = []
      distances.reserveCapacity(stroke.samples.count)
      for sample in stroke.samples {
        length += previous.distance(to: sample.point)
        distances.append(length)
        previous = sample.point
      }
      let end = start + min(1.8, max(0.10, length / 380))
      entries.append(Entry(stroke: stroke, start: start, end: end, distances: distances))
      ends[stroke.id] = end
      start = end + 0.065
    }
    self.page = page
    self.entries = entries
    self.tape = tape
    self.textRevealTimes = page.texts.map { text in
      text.calculation?.strokeIDs.compactMap { ends[$0] }.max() ?? 0
    }
    self.duration = entries.last?.end ?? 0
  }

  public func frame(at time: Double) -> Page {
    let time = max(0, time)
    if time >= duration { return page }
    let completed = Self.firstIndex(count: entries.count) { entries[$0].end > time }
    var frame = page
    frame.strokes = entries.prefix(completed).map(\.stroke)
    if time > entries[completed].start {
      frame.strokes.append(entries[completed].partial(at: time))
    }
    frame.strokes.append(contentsOf: tape)
    frame.texts = zip(page.texts, textRevealTimes).compactMap { $0.1 <= time ? $0.0 : nil }
    return frame
  }

  private static func firstIndex(count: Int, where predicate: (Int) -> Bool) -> Int {
    var lower = 0
    var upper = count
    while lower < upper {
      let middle = lower + (upper - lower) / 2
      if predicate(middle) { upper = middle } else { lower = middle + 1 }
    }
    return lower
  }
}
