import Testing

@testable import NoteCraftCore

private typealias Palm = PalmRejection<Int>

@Test func aFingertipAloneMayScroll() {
  var palm = Palm()
  palm.fingerBegan(1, radius: 20.8, at: 10)
  #expect(palm.isHand(1) == false)
  #expect(palm.allowsGesture(at: 10.1))
}

@Test func aBroadContactIsAHandAndBlocksGesturesUntilItLifts() {
  var palm = Palm()
  palm.fingerBegan(1, radius: 52, at: 10)
  palm.fingerBegan(2, radius: 20.8, at: 10.2)
  #expect(palm.isHand(1) == true)
  #expect(!palm.allowsGesture(at: 10.3))
  palm.ended(1, at: 11)
  // A tap that ends in the same moment as the hand still counts as the hand.
  #expect(!palm.allowsGesture(at: 11.05))
  #expect(palm.allowsGesture(at: 11 + Palm.liftGrace))
}

@Test func aContactThatSpreadsBecomesAHand() {
  var palm = Palm()
  palm.fingerBegan(1, radius: 20.8, at: 10)
  palm.fingerMoved(1, radius: 31.2)
  #expect(palm.isHand(1) == false)
  palm.fingerMoved(1, radius: 41.6)
  #expect(palm.isHand(1) == true)
  // Once a hand, always a hand, even when the contact shrinks again as it lifts.
  palm.fingerMoved(1, radius: 10.4)
  #expect(palm.isHand(1) == true)
}

@Test func everythingDownWhenPencilTouchesIsTheHand() {
  var palm = Palm()
  palm.fingerBegan(1, radius: 20.8, at: 10)
  palm.pencilBegan(9)
  #expect(palm.isHand(1) == true)
  #expect(palm.pencilIsDown)
  #expect(!palm.allowsGesture(at: 10.2))
  // And it stays the hand between two words, while Pencil is up.
  palm.ended(9, at: 10.5)
  #expect(!palm.allowsGesture(at: 12))
}

@Test func aFingerThatLandsWhileOrJustAfterWritingIsTheHand() {
  var palm = Palm()
  palm.pencilBegan(9)
  palm.fingerBegan(1, radius: 10.4, at: 10)
  #expect(palm.isHand(1) == true)
  palm.ended(9, at: 10.2)
  palm.ended(1, at: 10.3)
  palm.fingerBegan(2, radius: 10.4, at: 10.2 + Palm.settle - 0.01)
  #expect(palm.isHand(2) == true)
  palm.ended(2, at: 11)
  palm.fingerBegan(3, radius: 10.4, at: 12)
  #expect(palm.isHand(3) == false)
  #expect(palm.allowsGesture(at: 12.1))
}

@Test func unreportedContactsAreJudgedTheSameWay() {
  var palm = Palm()
  #expect(!palm.isHand(radius: 20.8, beganAt: 5))
  #expect(palm.isHand(radius: 41.6, beganAt: 5))
  palm.pencilBegan(9)
  #expect(palm.isHand(radius: 10.4, beganAt: 5))
  #expect(palm.isHand(9) == nil)
}

@Test func resetForgetsContactsButNotWhenPencilLifted() {
  var palm = Palm()
  palm.pencilBegan(9)
  palm.fingerBegan(1, radius: 52, at: 10)
  palm.ended(9, at: 10)
  palm.reset()
  #expect(palm.contacts == 0)
  #expect(!palm.pencilIsDown)
  #expect(palm.isHand(radius: 10.4, beganAt: 10.2))
  #expect(palm.allowsGesture(at: 10.2))
}
