import Foundation

// Tells the hand that writes from a finger that means to scroll, zoom or tap. A finger contact is
// part of the hand when it is broad (the heel or edge of a hand), when it lands while Pencil is on
// the glass or just after it lifted (between two words the hand stays down or comes straight back),
// and every contact already down when Pencil touches is taken as the hand too. A gesture may only
// begin while no hand and no Pencil is on the glass. Times are in seconds on the clock of the touches.
public struct PalmRejection<ID: Hashable> {
  // Wider than a fingertip pressed flat (contact radii come in steps of about 10.4 pt: a finger is
  // 20.8 or 31.2, the heel of a hand 41.6 and up).
  public static var handRadius: Double { 40 }
  // A finger that lands this soon after Pencil lifted belongs to the hand that is writing.
  public static var settle: Double { 0.5 }
  // A tap ends in the same event that lifts its contact, so a hand that just lifted still counts.
  public static var liftGrace: Double { 0.15 }

  private var pencils: Set<ID> = []
  private var fingers: Set<ID> = []
  private var hands: Set<ID> = []
  private var pencilLiftedAt = -Double.infinity
  private var handLiftedAt = -Double.infinity

  public init() {}

  public var pencilIsDown: Bool { !pencils.isEmpty }
  public var handIsDown: Bool { !hands.isEmpty }
  public var contacts: Int { pencils.count + fingers.count + hands.count }

  // For a contact that has not been reported yet.
  public func isHand(radius: Double, beganAt time: Double) -> Bool {
    radius > Self.handRadius || pencilIsDown || time - pencilLiftedAt < Self.settle
  }
  // nil for a contact that is not known (not reported, or not a finger).
  public func isHand(_ id: ID) -> Bool? {
    hands.contains(id) ? true : fingers.contains(id) ? false : nil
  }
  public func allowsGesture(at time: Double) -> Bool {
    pencils.isEmpty && hands.isEmpty && time - handLiftedAt >= Self.liftGrace
  }

  public mutating func pencilBegan(_ id: ID) {
    pencils.insert(id)
    hands.formUnion(fingers)
    fingers.removeAll()
  }
  public mutating func fingerBegan(_ id: ID, radius: Double, at time: Double) {
    guard !hands.contains(id) else { return }
    if isHand(radius: radius, beganAt: time) { hands.insert(id) } else { fingers.insert(id) }
  }
  // The contact of a hand grows as it settles; once broad it stays a hand.
  public mutating func fingerMoved(_ id: ID, radius: Double) {
    guard radius > Self.handRadius, fingers.remove(id) != nil else { return }
    hands.insert(id)
  }
  public mutating func ended(_ id: ID, at time: Double) {
    if pencils.remove(id) != nil { pencilLiftedAt = max(pencilLiftedAt, time) }
    fingers.remove(id)
    if hands.remove(id) != nil { handLiftedAt = max(handLiftedAt, time) }
  }
  // Every contact is gone (the touch sequence is over): forget them, keep when they lifted.
  public mutating func reset() {
    pencils.removeAll()
    fingers.removeAll()
    hands.removeAll()
  }
}
