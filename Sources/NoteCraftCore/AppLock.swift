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
// The app leaves the foreground in two steps, and they mean different things. `inactive` is the app
// switcher, Control Centre, a system question, and also the device's own check: the cover is shown,
// because the system takes its picture of the app at that moment, but nothing is locked, or the check
// itself would lock the app again as soon as it has succeeded. `background` is an absence: the delay is
// measured from its start, and the lock is decided when the app is back.
public struct AppLockPolicy: Equatable, Sendable {
  public private(set) var enabled: Bool
  public private(set) var delay: AppLockDelay
  // True while the content is hidden until the person authenticates.
  public private(set) var locked: Bool
  // Whether the app is not in front, and since when it is in the background.
  private var away = false
  private var leftAt: Date?
  // The device is asked once for each absence. A check the person cancels ends with the app in front
  // again: asking then would put the same question on the screen for ever. The cover has a button.
  private var asked = false

  public init(enabled: Bool = false, delay: AppLockDelay = .immediately) {
    self.enabled = enabled
    self.delay = delay
    // A cold start with the lock on always starts locked: nothing is shown before the person has
    // authenticated.
    locked = enabled
  }

  // Whether the cover must be on the screen now.
  public var covering: Bool { enabled && (locked || away) }

  // The same for one window. With several, one can leave the screen while the app goes on in another:
  // its picture in the app switcher must not show the notes either.
  public func covers(windowInFront: Bool) -> Bool { covering || (enabled && !windowInFront) }

  public mutating func setEnabled(_ on: Bool) {
    enabled = on
    if !on {
      locked = false
      away = false
      leftAt = nil
    }
  }

  public mutating func setDelay(_ delay: AppLockDelay) {
    self.delay = delay
  }

  // The app is not in front, but has not left the screen (or has not left it yet).
  public mutating func didResignActive() {
    guard enabled else { return }
    away = true
  }

  // The app has left the screen. Only the first step records the time.
  public mutating func didEnterBackground(at now: Date) {
    guard enabled else { return }
    away = true
    asked = false
    if leftAt == nil { leftAt = now }
  }

  // The app is in front again. It locks if it was in the background for at least the delay, also when
  // the clock was set back meanwhile. Returns whether to ask the device now.
  public mutating func didBecomeActive(at now: Date) -> Bool {
    away = false
    if enabled, let leftAt {
      let absence = now.timeIntervalSince(leftAt)
      if absence >= delay.seconds || absence < 0 { locked = true }
    }
    leftAt = nil
    guard enabled, locked, !asked else { return false }
    asked = true
    return true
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
