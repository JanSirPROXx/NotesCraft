import Foundation

// The order of one sitting of study: the due cards, in turn. A card answered "Again" is not done yet: it comes
// back a few cards later (at the end when fewer are left), so the relearning step happens in the same sitting
// and the card is asked again until it gets Hard, Good or Easy. The sitting is over when nothing is left.
public struct StudySitting: Equatable, Sendable {
  // How many cards later a card answered "Again" comes back.
  public static let relearnGap = 4

  public private(set) var queue: [StudyCard]
  public private(set) var position = 0
  // Answers given so far, repeats included.
  public private(set) var reviewed = 0

  public init(queue: [StudyCard]) { self.queue = queue }

  public var current: StudyCard? { position < queue.count ? queue[position] : nil }
  // Cards still to be asked, the one on the screen included.
  public var remaining: Int { max(0, queue.count - position) }
  public var finished: Bool { !queue.isEmpty && position >= queue.count }

  // Records a grade for the current card and moves on. `again` puts the card back into the sitting.
  public mutating func next(again: Bool) {
    guard let card = current else { return }
    reviewed += 1
    if again {
      queue.insert(card, at: min(position + Self.relearnGap, queue.count))
    }
    position += 1
  }
}
