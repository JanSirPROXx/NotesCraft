import NoteCraftCore
import Testing
import UIKit

@testable import NoteCraft

@MainActor @Suite(.serialized) struct SignaturePadTests {
  private func pad() -> (SignaturePad, UIWindow) {
    let window = UIWindow(frame: UIScreen.main.bounds)
    let pad = SignaturePad(frame: CGRect(x: 0, y: 0, width: 400, height: 240))
    window.addSubview(pad)
    return (pad, window)
  }
  private func sign(_ pad: SignaturePad, from x: Double, lift: Bool = true) -> PenTouch {
    let touch = PenTouch(CGPoint(x: x, y: 50), at: x, on: pad)
    pad.touchesBegan([touch], with: nil)
    touch.place.x += 40
    pad.touchesMoved([touch], with: nil)
    if lift { pad.touchesEnded([touch], with: nil) }
    return touch
  }

  @Test func aPencilWithoutAForceSensorSignsAtFullWeight() throws {
    let (pad, window) = pad()
    _ = sign(pad, from: 20)
    let samples = try #require(pad.committed.first).samples
    #expect(samples.allSatisfy { $0.pressure == 1 })
    #expect(window.subviews.contains(pad))
  }

  @Test func theHandThatTouchesFirstDoesNotKeepPencilFromSigning() {
    let (pad, window) = pad()
    #expect(pad.isMultipleTouchEnabled, "otherwise UIKit only reports the hand")
    let hand = PenTouch(CGPoint(x: 300, y: 200), at: 1, on: pad)
    hand.kind = .direct
    pad.touchesBegan([hand], with: nil)
    _ = sign(pad, from: 20)
    pad.touchesEnded([hand], with: nil)
    #expect(pad.committed.count == 1, "the hand leaves no ink")
    #expect(window.subviews.contains(pad))
  }

  @Test func quickStrokesOfASignatureAreAllKept() {
    let (pad, window) = pad()
    let first = sign(pad, from: 20, lift: false)
    let second = sign(pad, from: 120, lift: false)
    pad.touchesEnded([first], with: nil)
    pad.touchesCancelled([second], with: nil)
    #expect(pad.committed.count == 2)
    #expect(window.subviews.contains(pad))
  }
}
