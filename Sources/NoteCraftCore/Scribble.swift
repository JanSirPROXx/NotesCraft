import Foundation

// Scribble to erase. The pen's path becomes a zone: the path thickened by a radius that follows
// how tightly the scribble was drawn, so a small scrub is precise and a big, loose one reaches
// ink it did not touch exactly. Ink is then judged against that zone:
//   - a stroke with at least 80 % of its length inside the zone goes entirely, also the bit that
//     sticks out (letters, words);
//   - a stroke that is only partly inside but was deliberately scribbled over (long wires,
//     underlines, table borders) goes entirely too: a stroke is what the pen drew between
//     touching down and lifting, and erasing half of it leaves ink nobody asked to keep.
// Joined-up writing goes back and forth as well ("minimum", a resistor), so a path that travels
// along the line like writing only erases when there is writing under it: taking a word somebody
// has just written is worse than leaving one they wanted gone.
extension InkGestures {
  public struct ScratchOutcome: Equatable, Sendable {
    public enum Certainty: Sendable {
      case clear
      // A close call: the scribble could also have been a drawing (a symbol across a wire).
      case doubtful
    }
    public var strokes: [Stroke]
    public var certainty: Certainty
    // The strokes that disappear, for a live preview.
    public var affected: [Stroke]
  }

  // Share of a stroke's length that must lie inside the zone for the whole stroke to go.
  static let scratchCoverage = 0.8
  // Whole-stroke removals below this share count as close calls.
  static let scratchComfortableCoverage = 0.9
  // A scribble that only crosses long ink needs at least this many reversals, otherwise it
  // is more likely a symbol drawn across a wire than an eraser gesture.
  static let scratchDenseReversals = 5
  // Upright sweeps that move on sideways by more than this many times their own height read as
  // writing. An "m" does not get there, a scrub over one letter stays below it.
  static let writingAdvance = 0.9
  // Unless they lie this close together (as a share of their height): no letter is that narrow.
  static let writingPitch = 0.08
  // How much of the way such a path travels must have covered ink under it to be an eraser.
  static let writtenOverShare = 0.4

  private struct Scribble {
    var path: [Point]
    var reversals: Int
  }

  // Require several sharp reversals along a path much longer than its own extent. Thresholds
  // scale with the scribble so a small scrub over one letter counts as readily as a big one;
  // an ordinary loop or a stroke that does not double back must remain ink.
  public static func isScratch(_ points: [Point]) -> Bool { scribble(points) != nil }

  private static func scribble(_ points: [Point]) -> Scribble? {
    guard let first = points.first, points.count >= 6 else { return nil }
    let xs = points.map(\.x)
    let ys = points.map(\.y)
    let width = xs.max()! - xs.min()!
    let height = ys.max()! - ys.min()!
    let diagonal = hypot(width, height)
    guard max(width, height) >= 6 else { return nil }
    let step = min(8, max(2.5, diagonal * 0.1))
    var reduced = [first]
    for point in points.dropFirst() where point.distance(to: reduced.last!) >= step {
      reduced.append(point)
    }
    guard reduced.count >= 6 else { return nil }
    var reversals = 0
    var length = 0.0
    for i in 1..<reduced.count {
      let a = reduced[i - 1]
      let b = reduced[i]
      length += a.distance(to: b)
      if i > 1, cosine(reduced[i - 2], a, b) < -0.65 { reversals += 1 }
    }
    // Two quick passes back and forth (three reversals) are a scribble too, as long as the path
    // clearly doubles over itself; fewer reversals stay ink.
    let ratio = length / max(1, diagonal)
    guard length > 18, (reversals >= 4 && ratio > 3) || (reversals == 3 && ratio > 3.4) else {
      return nil
    }
    return Scribble(path: reduced, reversals: reversals)
  }

  private static func cosine(_ p: Point, _ a: Point, _ b: Point) -> Double {
    let ux = a.x - p.x
    let uy = a.y - p.y
    let vx = b.x - a.x
    let vy = b.y - a.y
    return (ux * vx + uy * vy) / max(1, hypot(ux, uy) * hypot(vx, vy))
  }

  // What a scribble does to the page: the strokes that remain, or nil when the gesture should
  // stay ink (not a scribble, nothing under it, or too ambiguous to take ink away).
  // `locked` is ink that cannot be seen (under a note): a scribble never takes it. It is only worked out for
  // a gesture that is a scribble, because this is asked after every stroke of the pen.
  public static func scratchOutcome(
    _ points: [Point], strokes: [Stroke], locked: @autoclosure () -> Set<UUID> = []
  ) -> ScratchOutcome? {
    guard let scribble = scribble(points), scribble.path.count >= 3 else { return nil }
    var zone = ScratchZone(scribble.path)
    var removed = false
    var crossed = false
    var closeCall = false
    var affected: [Stroke] = []
    var covered: [Rect] = []
    // What a covered strip of tape hides cannot be seen, so a scribble is not meant for it.
    let covers = strokes.filter(\.isCover)
    let locked = locked()
    for stroke in strokes where !locked.contains(stroke.id) {
      let verdict = zone.verdict(for: stroke)
      if case .keep = verdict { continue }
      if stroke.isHidden(under: covers) { continue }
      switch verdict {
      case .keep:
        break
      case .remove(let coverage):
        removed = true
        covered.append(stroke.bounds)
        affected.append(stroke)
        closeCall = closeCall || coverage < scratchComfortableCoverage
      case .crossed:
        crossed = true
        affected.append(stroke)
      }
    }
    guard removed || crossed else { return nil }
    if zone.runsLikeWriting, zone.share(of: covered) < writtenOverShare { return nil }
    // Only crossing long ink with a loose scribble: that is how a symbol drawn across a wire
    // looks, so it stays a drawing. A dense scrub is unmistakable and does erase the wire.
    if !removed && scribble.reversals < scratchDenseReversals { return nil }
    let doubtful = !removed || closeCall || scribble.reversals <= 3
    let gone = Set(affected.map(\.id))
    return ScratchOutcome(
      strokes: strokes.filter { !gone.contains($0.id) }, certainty: doubtful ? .doubtful : .clear,
      affected: affected)
  }

  private enum ScratchVerdict {
    case keep
    case remove(coverage: Double)
    // Mostly outside the zone, but scribbled over on several sweeps.
    case crossed
  }

  private struct ScratchZone {
    struct Segment {
      var a: Point
      var b: Point
      var sweep: Int
      var minX: Double { min(a.x, b.x) }
      var maxX: Double { max(a.x, b.x) }
      var minY: Double { min(a.y, b.y) }
      var maxY: Double { max(a.y, b.y) }
    }
    var segments: [Segment] = []
    var radius = 3.0
    var runsLikeWriting = false
    var minX = 0.0
    var maxX = 0.0
    var minY = 0.0
    var maxY = 0.0
    // Uniform grid over the zone: a page of handwriting has thousands of strokes and a big
    // scribble hundreds of segments, so testing every sample against every segment took seconds.
    // Each stroke only looks at the segments in the cells around it.
    private var cells: [[Int32]] = []
    private var cellSize = 16.0
    private var columns = 1
    private var rows = 1
    // Marks segments already collected for the current stroke, so a segment spanning several
    // cells is tested once.
    private var seen: [Int32] = []
    private var stamp: Int32 = 0

    init(_ path: [Point]) {
      minX = path.map(\.x).min()!
      maxX = path.map(\.x).max()!
      minY = path.map(\.y).min()!
      maxY = path.map(\.y).max()!
      // A sweep is a run between two reversals.
      var sweep = 0
      for i in 1..<path.count {
        if i > 1, InkGestures.cosine(path[i - 2], path[i - 1], path[i]) < -0.3 { sweep += 1 }
        segments.append(Segment(a: path[i - 1], b: path[i], sweep: sweep))
      }
      // The gap between neighbouring sweeps, measured across the direction they run in, says how
      // coarse the scribble is. The zone reaches 60 % of a gap to each side so neighbouring
      // sweeps overlap, with a floor so a scrub in place still has some reach.
      var dx = 0.0
      var dy = 0.0
      for segment in segments {
        var vx = segment.b.x - segment.a.x
        var vy = segment.b.y - segment.a.y
        if vx * dx + vy * dy < 0 {
          vx = -vx
          vy = -vy
        }
        dx += vx
        dy += vy
      }
      let norm = hypot(dx, dy)
      var gap = 0.0
      if norm > 0 {
        let across = path.map { ($0.x * -dy + $0.y * dx) / norm }
        let extent = across.max()! - across.min()!
        gap = extent / Double(max(1, sweep))
        let height = norm / Double(sweep + 1)
        runsLikeWriting =
          abs(dy) > abs(dx) * 0.8 && extent > height * InkGestures.writingAdvance
          && gap > height * InkGestures.writingPitch
      }
      radius = min(16, max(3, gap * 0.6))
      buildGrid()
    }

    // How much of the path's width has one of these boxes under it.
    func share(of boxes: [Rect]) -> Double {
      var total = 0.0
      var reached = minX
      for box in boxes.sorted(by: { $0.x < $1.x }) {
        let from = max(reached, box.x)
        let to = min(maxX, box.x + box.width)
        if to > from {
          total += to - from
          reached = to
        }
      }
      return total / max(1, maxX - minX)
    }

    private func cell(_ value: Double, origin: Double, count: Int) -> Int {
      min(count - 1, max(0, Int((value - origin) / cellSize)))
    }

    private mutating func buildGrid() {
      // Capped so a huge scribble does not allocate a huge grid; cells just get coarser.
      cellSize = max(16, max(maxX - minX, maxY - minY) / 96)
      columns = Int((maxX - minX) / cellSize) + 1
      rows = Int((maxY - minY) / cellSize) + 1
      cells = Array(repeating: [], count: columns * rows)
      seen = Array(repeating: 0, count: segments.count)
      for (index, segment) in segments.enumerated() {
        let c0 = cell(segment.minX, origin: minX, count: columns)
        let c1 = cell(segment.maxX, origin: minX, count: columns)
        let r0 = cell(segment.minY, origin: minY, count: rows)
        let r1 = cell(segment.maxY, origin: minY, count: rows)
        for r in r0...r1 {
          for c in c0...c1 { cells[r * columns + c].append(Int32(index)) }
        }
      }
    }

    // Segments whose cells overlap the box grown by `tolerance`: a superset of the segments
    // that can come within `tolerance` of any point inside the box.
    private mutating func candidates(near box: Rect, tolerance: Double) -> [Int] {
      stamp += 1
      let c0 = cell(box.x - tolerance, origin: minX, count: columns)
      let c1 = cell(box.x + box.width + tolerance, origin: minX, count: columns)
      let r0 = cell(box.y - tolerance, origin: minY, count: rows)
      let r1 = cell(box.y + box.height + tolerance, origin: minY, count: rows)
      var found: [Int] = []
      for r in r0...r1 {
        for c in c0...c1 {
          for index in cells[r * columns + c] where seen[Int(index)] != stamp {
            seen[Int(index)] = stamp
            found.append(Int(index))
          }
        }
      }
      return found
    }

    mutating func verdict(for stroke: Stroke) -> ScratchVerdict {
      guard stroke.tool != .highlighter, !stroke.isTape, !stroke.samples.isEmpty else {
        return .keep
      }
      let box = stroke.bounds
      // A dot or i-point is hard to hit precisely with a small scrub, so it gets a wider reach.
      let isDot = box.width <= stroke.width + 4 && box.height <= stroke.width + 4
      let tolerance = radius + stroke.width / 2 + (isDot ? 2 : 0)
      guard box.x - tolerance <= maxX, box.x + box.width + tolerance >= minX,
        box.y - tolerance <= maxY, box.y + box.height + tolerance >= minY
      else { return .keep }
      let near = candidates(near: box, tolerance: tolerance)
      guard !near.isEmpty else { return .keep }
      let dense = InkGestures.densified(stroke.samples, spacing: max(1, min(2.5, radius / 2)))
      var count = 0
      var lowest = Int.max
      var highest = Int.min
      for sample in dense {
        let p = sample.point
        var hit = false
        for index in near {
          let segment = segments[index]
          guard segment.maxX + tolerance >= p.x, segment.minX - tolerance <= p.x,
            segment.maxY + tolerance >= p.y, segment.minY - tolerance <= p.y,
            Editing.distance(p, toSegmentFrom: segment.a, to: segment.b) <= tolerance
          else { continue }
          if !hit {
            hit = true
            count += 1
          }
          lowest = min(lowest, segment.sweep)
          highest = max(highest, segment.sweep)
        }
      }
      guard count > 0 else { return .keep }
      let coverage = Double(count) / Double(dense.count)
      if coverage >= InkGestures.scratchCoverage { return .remove(coverage: coverage) }
      // Taking a whole stroke on partial contact is the more destructive guess, so it needs a
      // deliberate back and forth over the stroke: two sweeps that are not neighbours. A tip
      // that merely grazes it does not count.
      return highest - lowest >= 2 ? .crossed : .keep
    }
  }

  // Samples every `spacing` points along the stroke with pressure and tilt interpolated, so
  // coverage is measured by length and a cut can fall between the original samples.
  fileprivate static func densified(_ samples: [Sample], spacing: Double) -> [Sample] {
    guard samples.count > 1, let last = samples.last else { return samples }
    var length = 0.0
    for (a, b) in zip(samples, samples.dropFirst()) { length += a.point.distance(to: b.point) }
    let step = max(spacing, length / 4000)
    var dense: [Sample] = []
    for (a, b) in zip(samples, samples.dropFirst()) {
      let steps = max(1, Int(ceil(a.point.distance(to: b.point) / step)))
      for i in 0..<steps {
        let t = Double(i) / Double(steps)
        dense.append(
          Sample(
            point: Point(
              a.point.x + (b.point.x - a.point.x) * t, a.point.y + (b.point.y - a.point.y) * t),
            pressure: a.pressure + (b.pressure - a.pressure) * t,
            altitude: a.altitude + (b.altitude - a.altitude) * t))
      }
    }
    dense.append(last)
    return dense
  }
}
