#if os(iOS)
  import NoteCraftCore
  import UIKit

  // The hand resting on the glass while Pencil writes must never scroll, zoom, turn a page, scrub
  // or tap anything. `TouchObserver` reports every contact over the notebook here; the recognizers
  // that move the paper or act on a tap ask `allowsGesture` before they begin (`PalmRejection`).
  @MainActor final class PalmGuard {
    static let shared = PalmGuard()
    private var model = PalmRejection<ObjectIdentifier>()
    private struct Contact { weak var touch: UITouch? }
    private var contacts: [ObjectIdentifier: Contact] = [:]

    private static func isFinger(_ touch: UITouch) -> Bool {
      touch.type == .direct || touch.type == .indirectPointer
    }

    func began(_ touches: Set<UITouch>) {
      for touch in touches {
        let id = ObjectIdentifier(touch)
        if touch.type == .pencil {
          model.pencilBegan(id)
        } else if Self.isFinger(touch) {
          model.fingerBegan(id, radius: Double(touch.majorRadius), at: touch.timestamp)
        } else {
          continue
        }
        contacts[id] = Contact(touch: touch)
      }
    }
    func moved(_ touches: Set<UITouch>) {
      for touch in touches where Self.isFinger(touch) {
        model.fingerMoved(ObjectIdentifier(touch), radius: Double(touch.majorRadius))
      }
    }
    func ended(_ touches: Set<UITouch>) {
      for touch in touches {
        let id = ObjectIdentifier(touch)
        guard contacts.removeValue(forKey: id) != nil else { continue }
        model.ended(id, at: touch.timestamp)
      }
    }
    // A contact whose end was never reported (its view went away mid-touch) must not block the
    // paper for good.
    private func prune() {
      guard !contacts.isEmpty else { return }
      let now = ProcessInfo.processInfo.systemUptime
      for (id, contact) in contacts {
        guard let touch = contact.touch else {
          contacts[id] = nil
          model.ended(id, at: now)
          continue
        }
        if touch.phase == .ended || touch.phase == .cancelled {
          contacts[id] = nil
          model.ended(id, at: touch.timestamp)
        }
      }
      if contacts.isEmpty { model.reset() }
    }

    var pencilIsDown: Bool {
      prune()
      return model.pencilIsDown
    }
    // Set while a finger holds the ruler: the paper does not move under it.
    var rulerIsHeld = false
    // Whether a finger may start to scroll, zoom, tap or hold now.
    func allowsGesture() -> Bool {
      prune()
      if rulerIsHeld { return false }
      return model.allowsGesture(at: ProcessInfo.processInfo.systemUptime)
    }
    // Whether this finger contact is part of the writing hand.
    func isHand(_ touch: UITouch) -> Bool {
      guard Self.isFinger(touch) else { return false }
      if Double(touch.majorRadius) > PalmRejection<ObjectIdentifier>.handRadius { return true }
      prune()
      return model.isHand(ObjectIdentifier(touch))
        ?? model.isHand(radius: Double(touch.majorRadius), beganAt: touch.timestamp)
    }
  }

  // What became of the touches of Pencil, shown in Settings (`InkTally`).
  @MainActor final class InkLog {
    static let shared = InkLog()
    var tally = InkTally()
  }

  // Sees every touch over the view it is added to and recognizes nothing: it never delays,
  // cancels or prevents a touch or another recognizer, so the ink and the scroll view behave as
  // without it.
  @MainActor final class TouchObserver: UIGestureRecognizer {
    // Pencil came down (true) or lifted (false) somewhere over the view.
    var onPencil: ((Bool) -> Void)?
    // Pencil came down on something that is neither a page nor a control (a page that is still being
    // built, a blank page that is not part of the notebook yet): the page that takes the stroke. The
    // touch is then passed on from here, since UIKit never moves a touch to another view.
    var route: ((UITouch) -> DrawingView?)?
    private var routed: (touch: UITouch, canvas: DrawingView)?
    private var live = 0

    init() {
      super.init(target: nil, action: nil)
      cancelsTouchesInView = false
      delaysTouchesBegan = false
      delaysTouchesEnded = false
      // A hand comes down first, then Pencil: both must be seen.
      requiresExclusiveTouchType = false
    }
    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
      false
    }
    override func shouldRequireFailure(of otherGestureRecognizer: UIGestureRecognizer) -> Bool {
      false
    }
    override func shouldBeRequiredToFail(by otherGestureRecognizer: UIGestureRecognizer) -> Bool {
      false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
      live += touches.count
      PalmGuard.shared.began(touches)
      guard let pencil = touches.first(where: { $0.type == .pencil }) else { return }
      InkLog.shared.tally.touches += 1
      onPencil?(true)
      guard !Self.isOnPage(pencil) else { return }
      if let canvas = route?(pencil) {
        routed = (pencil, canvas)
        if canvas.penBegan(pencil, with: event) { InkLog.shared.tally.rerouted += 1 }
      } else {
        InkLog.shared.tally.onControls += 1
      }
    }
    private static func isOnPage(_ touch: UITouch) -> Bool {
      var view = touch.view
      while let current = view {
        if current is DrawingView { return true }
        view = current.superview
      }
      return false
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
      PalmGuard.shared.moved(touches)
      if let routed, touches.contains(routed.touch) {
        routed.canvas.touchesMoved([routed.touch], with: event)
      }
    }
    override func touchesEstimatedPropertiesUpdated(_ touches: Set<UITouch>) {
      // Force and tilt of a stroke that was passed on; the canvas knows its own samples.
      routed?.canvas.touchesEstimatedPropertiesUpdated(touches)
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
      if let routed, touches.contains(routed.touch) {
        self.routed = nil
        routed.canvas.touchesEnded([routed.touch], with: event)
      }
      finish(touches)
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
      if let routed, touches.contains(routed.touch) {
        self.routed = nil
        routed.canvas.touchesCancelled([routed.touch], with: event)
      }
      finish(touches)
    }
    private func finish(_ touches: Set<UITouch>) {
      PalmGuard.shared.ended(touches)
      if touches.contains(where: { $0.type == .pencil }) { onPencil?(false) }
      live -= touches.count
      if live <= 0 {
        live = 0
        state = .failed
      }
    }
    override func reset() {
      super.reset()
      live = 0
      // Taken out of the touch sequence without a word: the stroke it passed on is closed.
      if let routed {
        self.routed = nil
        routed.canvas.touchesCancelled([routed.touch], with: nil)
      }
    }
  }
#endif
