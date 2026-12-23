import Foundation

// How long the app may be out of the foreground before it asks for the device's authentication again.
public enum AppLockDelay: Int, CaseIterable, Sendable {
  case immediately = 0, oneMinute = 1, fiveMinutes = 5, fifteenMinutes = 15

  // The longest choice that is not longer than the minutes the organisation asked for: a lock is never
  // laxer than requested (3 minutes is one minute, 60 is fifteen, 0 is immediately).
  public init(atMostMinutes minutes: Int) {
    self = AppLockDelay.allCases.last { $0.rawValue <= minutes } ?? .immediately
  }

  public var seconds: TimeInterval { TimeInterval(rawValue * 60) }
}

// When the app locks. The lock is only a cover over the content (the app keeps saving underneath it,
// which is why nothing here stops a save), so this decides when the cover comes and goes, and nothing
// else. It is pure so that the rules can be tested without a device.
//
// The app leaves the foreground in two steps: `inactive` (the app switcher, Control Centre, a system
// sheet) and `background`. The cover is shown from the first step on, because the system takes its
// picture of the app at that moment and the content must not be in it. The lock itself is decided
// when the app is back: after the delay, measured from the first time it left.
public struct AppLockPolicy: Equatable, Sendable {
  public private(set) var enabled: Bool
  public private(set) var delay: AppLockDelay
  // True while the content is hidden until the person authenticates.
  public private(set) var locked: Bool
  // When the app first left the foreground in the current absence; nil while it is in front.
  private var leftAt: Date?

  public init(enabled: Bool = false, delay: AppLockDelay = .immediately) {
    self.enabled = enabled
    self.delay = delay
    // A cold start with the lock on always starts locked: nothing is shown before the person has
    // authenticated.
    locked = enabled
  }

  // Whether the cover must be on the screen now.
  public var covering: Bool { enabled && (locked || leftAt != nil) }

  public mutating func setEnabled(_ on: Bool) {
    enabled = on
    if !on {
      locked = false
      leftAt = nil
    }
  }

  public mutating func setDelay(_ delay: AppLockDelay) {
    self.delay = delay
  }

  // The app has left the foreground. Only the first step records the time, so a move from inactive
  // to background does not restart the delay.
  public mutating func didResignActive(at now: Date) {
    guard enabled, leftAt == nil else { return }
    leftAt = now
  }

  // The app is in front again. It locks if it was away for at least the delay.
  public mutating func didBecomeActive(at now: Date) {
    defer { leftAt = nil }
    guard enabled, let leftAt else { return }
    if delay == .immediately || now.timeIntervalSince(leftAt) >= delay.seconds {
      locked = true
    }
  }

  // The device authenticated the person (or the lock was switched off by them).
  public mutating func unlock() {
    locked = false
  }
}

// The lock as the person has chosen it and as the organisation requires it. A managed value wins over
// the person's own choice, and it is never laxer than what the organisation asked for.
public struct AppLockSettings: Equatable, Sendable {
  public var enabled: Bool
  public var delay: AppLockDelay
  // Set by the organisation: the switch is shown disabled with "Set by your organization".
  public var enabledIsManaged: Bool
  public var delayIsManaged: Bool
  // The longest delay the person may choose: the organisation's, or the longest choice.
  public var longestDelay: AppLockDelay

  public static func resolve(
    chosenEnabled: Bool, chosenDelay: AppLockDelay, managed: ManagedConfiguration
  ) -> AppLockSettings {
    let managedEnabled = managed.requireAppLock
    let enabled = managedEnabled ?? chosenEnabled
    let managedDelay = managed.appLockDelay.map { AppLockDelay(atMostMinutes: $0) }
    // The shorter of the two wins: the person may be stricter than the organisation, never laxer.
    let delay: AppLockDelay
    if let managedDelay {
      delay = AppLockDelay(rawValue: min(chosenDelay.rawValue, managedDelay.rawValue)) ?? managedDelay
    } else {
      delay = chosenDelay
    }
    return AppLockSettings(
      enabled: enabled, delay: delay, enabledIsManaged: managedEnabled != nil,
      delayIsManaged: managedDelay != nil, longestDelay: managedDelay ?? .fifteenMinutes)
  }
}
