import Foundation

/// The marks of a recording in order, for playback. Everything is a binary search over the sorted
/// marks, so a tick of playback costs the strokes that cross the playhead, not the page.
public struct PlaybackIndex: Sendable {
  private let marks: [StrokeMark]

  public init(recording: Recording) {
    marks = recording.marks.sorted { $0.seconds < $1.seconds }
  }

  /// How many marks were written at or before `position`.
  public func count(upTo position: Double) -> Int {
    var low = 0
    var high = marks.count
    while low < high {
      let middle = (low + high) / 2
      if marks[middle].seconds <= position { low = middle + 1 } else { high = middle }
    }
    return low
  }

  /// Strokes written after `position`: the ones that are dimmed while playback sits there.
  public func written(after position: Double) -> Set<UUID> {
    Set(marks[count(upTo: position)...].map(\.stroke))
  }

  /// What changes when the playhead moves from `from` to `to`: strokes that come into view (were
  /// written in between, going forward) and strokes that go out of view (going back).
  public func crossing(from: Double, to: Double) -> (revealed: [UUID], hidden: [UUID]) {
    let before = count(upTo: from)
    let after = count(upTo: to)
    if after > before {
      return (marks[before..<after].map(\.stroke), [])
    }
    if after < before {
      return ([], marks[after..<before].map(\.stroke))
    }
    return ([], [])
  }

  /// The last stroke written at or before `position`, the one a follow should show.
  public func lastWritten(upTo position: Double) -> UUID? {
    let n = count(upTo: position)
    return n > 0 ? marks[n - 1].stroke : nil
  }
}

extension Recording {
  /// Appends one mark without searching for the stroke (the caller knows it is new). A mark that is
  /// not later than the last one goes in at its place, so the marks stay sorted.
  public mutating func append(stroke: UUID, at seconds: Double) {
    guard seconds.isFinite, seconds >= 0 else { return }
    let mark = StrokeMark(stroke: stroke, seconds: seconds)
    if let last = marks.last, last.seconds > seconds {
      var low = 0
      var high = marks.count
      while low < high {
        let middle = (low + high) / 2
        if marks[middle].seconds <= seconds { low = middle + 1 } else { high = middle }
      }
      marks.insert(mark, at: low)
    } else {
      marks.append(mark)
    }
  }
}

extension Notebook {
  /// Strokes that an edit cut into pieces take over the moment of the stroke they came from, so a
  /// piece does not show from the start of the recording. Only the strokes the edit removed are looked at.
  public mutating func carryMarks(from old: [Stroke], to new: [Stroke]) {
    guard recordings?.isEmpty == false else { return }
    carryMarks(StrokePieces(from: old, to: new))
  }
  public mutating func carryMarks(_ cut: StrokePieces) {
    guard let recordings, !cut.isEmpty else { return }
    self.recordings = recordings.map {
      var recording = $0
      recording.carryMarks(cut)
      return recording
    }
  }
}

extension Recording {
  /// The pieces take over the marks of the strokes they were cut from. Returns the pieces that got one.
  @discardableResult public mutating func carryMarks(_ cut: StrokePieces) -> [UUID] {
    let times = markTable
    return cut.origins(among: { times[$0] != nil }).map { piece, stroke in
      append(stroke: piece, at: times[stroke] ?? 0)
      return piece
    }
  }
}

/// What an edit cut: the strokes that are gone and the ones that are new.
public struct StrokePieces: Sendable {
  private let removed: [Stroke]
  private let pieces: [Stroke]

  public init(from old: [Stroke], to new: [Stroke]) {
    let oldIDs = Set(old.map(\.id))
    let newIDs = Set(new.map(\.id))
    pieces = new.filter { !oldIDs.contains($0.id) }
    removed = pieces.isEmpty ? [] : old.filter { !newIDs.contains($0.id) }
  }

  public var isEmpty: Bool { pieces.isEmpty || removed.isEmpty }

  /// Each piece with the stroke it was cut from. A piece begins and ends where the eraser cut, between two
  /// samples; it shares the samples in between with its stroke. One that lies between two samples has none of
  /// them, and belongs to the stroke it lies on.
  func origins(among counts: (UUID) -> Bool) -> [(piece: UUID, stroke: UUID)] {
    let removed = removed.filter { counts($0.id) }
    guard !removed.isEmpty else { return [] }
    var origin: [Point: UUID] = [:]
    for stroke in removed {
      for sample in stroke.samples { origin[sample.point] = stroke.id }
    }
    return pieces.compactMap { piece in
      if let shared = piece.samples.lazy.compactMap({ origin[$0.point] }).first { return (piece.id, shared) }
      guard let point = piece.samples.first?.point,
        let on = removed.first(where: { $0.passes(through: point) })
      else { return nil }
      return (piece.id, on.id)
    }
  }
}

extension Stroke {
  fileprivate func passes(through point: Point) -> Bool {
    guard bounds.inset(by: -1).contains(point) else { return false }
    return zip(samples, samples.dropFirst()).contains { a, b in
      let dx = b.point.x - a.point.x, dy = b.point.y - a.point.y
      let length = dx * dx + dy * dy
      guard length > 0 else { return false }
      let t = min(1, max(0, ((point.x - a.point.x) * dx + (point.y - a.point.y) * dy) / length))
      return point.distance(to: Point(a.point.x + dx * t, a.point.y + dy * t)) < 0.001
    }
  }
}

extension InkColor {
  /// The color of ink that is not yet played back: mixed toward white, so it reads as faded on paper
  /// (`amount` 0.75 is about a quarter of the ink's strength).
  public func faded(by amount: Double) -> InkColor {
    let t = min(1, max(0, amount))
    return InkColor(
      red: red + (1 - red) * t, green: green + (1 - green) * t, blue: blue + (1 - blue) * t)
  }
}
