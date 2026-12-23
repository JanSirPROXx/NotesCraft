import Foundation

// Which touch is writing, and what becomes of its stroke when it does not end the ordinary way. The
// one rule: what Pencil has put on the paper stays there. A stroke can be cut short from outside (a
// system gesture claims the touch, the hand on the glass looks like a multi-finger gesture, the end
// of one stroke is only delivered after the next has begun), and none of that is a reason to throw
// away ink that was already on screen.
public struct StrokeCapture<ID: Hashable> {
  public enum Outcome: Equatable, Sendable { case keep, discard }

  public private(set) var active: ID?
  public private(set) var isPencil = false
  // When a stroke began where a swipe of Pencil is a command of the system; nil for any other.
  private var cornerStart: Double?
  // The system takes such a swipe at once. What has been written for longer than this is writing.
  public static var cornerSwipe: Double { 0.6 }

  public init() {}

  public var isWriting: Bool { active != nil }
  public var pencilIsWriting: Bool { isPencil && active != nil }

  // A touch takes over. The result says what to do first with the stroke that was still open, nil
  // when there was none. A finger that was down when Pencil came is the hand, so its stroke goes.
  // `time` is in seconds, on the clock of the touches.
  public mutating func begin(
    _ id: ID, pencil: Bool, fromCorner: Bool = false, at time: Double = 0
  ) -> Outcome? {
    let open: Outcome? = active == nil ? nil : isPencil ? .keep : .discard
    active = id
    isPencil = pencil
    cornerStart = fromCorner ? time : nil
    return open
  }

  // The touch lifted. False when it is not the one that writes.
  public mutating func end(_ id: ID) -> Bool {
    guard active == id else { return false }
    clear()
    return true
  }

  // The touch was taken away. nil when it is not the one that writes. A finger's stroke is given up:
  // it turned out to be a scroll or a pinch. So is a quick Pencil swipe out of a corner of the
  // screen, which is how the system takes a screenshot or opens a Quick Note.
  public mutating func cancel(_ id: ID, at time: Double = 0) -> Outcome? {
    guard active == id else { return nil }
    let swipe = cornerStart.map { time - $0 <= Self.cornerSwipe } ?? false
    let outcome: Outcome = isPencil && !swipe ? .keep : .discard
    clear()
    return outcome
  }

  private mutating func clear() {
    active = nil
    isPencil = false
    cornerStart = nil
  }

  // Whether a point is in one of the bottom corners of the screen, where Pencil swipes belong to
  // the system.
  public static func isSystemCorner(_ point: Point, screen: Point, reach: Double = 24) -> Bool {
    point.y >= screen.y - reach && (point.x <= reach || point.x >= screen.x - reach)
  }
}

// What was added to a page while a picture of it was still being drawn. Drawing a full page takes
// longer than the pause between two strokes; started over for each of them it would never be ready,
// and the writing would stay invisible until the pen rests. So a picture that arrives late is
// finished with the strokes it lacks instead of being thrown away.
public struct InkJournal {
  private var added: [(generation: Int, stroke: Stroke)] = []
  // The newest generation that changed more than adding a stroke. A picture from before it is wrong.
  private var rewritten = Int.min

  public init() {}

  public var isEmpty: Bool { added.isEmpty }

  public mutating func add(_ stroke: Stroke, generation: Int) {
    added.append((generation, stroke))
  }
  public mutating func rewrite(generation: Int) {
    rewritten = generation
    added.removeAll()
  }
  // The strokes a picture of `generation` lacks, in the order they were written; nil when it cannot
  // be completed.
  public func missing(since generation: Int) -> [Stroke]? {
    guard generation >= rewritten else { return nil }
    return added.lazy.filter { $0.generation > generation }.map(\.stroke)
  }
  // Every picture is up to date: nothing has to be caught up with.
  public mutating func settle() { added.removeAll() }
}

// What happened to the touches of Pencil since the app was started, for the check in Settings: the
// feel of a pen can only be judged on the device, and this tells a stroke that never reached the
// app from one the app lost.
public struct InkTally: Equatable, Sendable {
  // Pencil touched the notebook.
  public var touches = 0
  // Strokes and gestures that ended the ordinary way.
  public var finished = 0
  // Strokes that would have been lost: cut short by the system, overtaken by the next one, or
  // begun on paper that was not ready to be written on.
  public var keptAfterCancel = 0
  public var keptAfterOverlap = 0
  public var rerouted = 0
  // The touch went to a button or a bar that lies over the page, or beside the paper.
  public var onControls = 0
  // The system took the touch for one of its corner gestures.
  public var systemGestures = 0
  public init() {}

  public var rescued: Int { keptAfterCancel + keptAfterOverlap + rerouted }
  // Touches nothing is known about. While Pencil is down there is one that has not ended yet.
  public var unexplained: Int {
    max(0, touches - finished - keptAfterCancel - keptAfterOverlap - onControls - systemGestures)
  }
}
