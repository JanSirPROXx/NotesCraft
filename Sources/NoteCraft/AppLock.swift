import LocalAuthentication
import NoteCraftCore
import Observation
import SwiftUI
#if os(iOS)
  import UIKit
#endif

// The name of the check the device asks for. `.deviceOwnerAuthentication` is biometry with the
// passcode as its fallback, so the device's own name is used and the passcode is always there.
enum LockMethod: Equatable {
  case faceID, touchID, passcode

  var toggleTitle: String {
    switch self {
    case .faceID: tr("Require Face ID")
    case .touchID: tr("Require Touch ID")
    case .passcode: tr("Require passcode")
    }
  }
}

extension AppLockDelay {
  var title: String {
    switch self {
    case .immediately: tr("Immediately")
    case .oneMinute: tr("After 1 minute")
    case .fiveMinutes: tr("After 5 minutes")
    case .fifteenMinutes: tr("After 15 minutes")
    }
  }
}

// The app lock as the app runs it. The rules of when it locks are `AppLockPolicy` (Core, tested); this
// class connects them to the scene, the settings and the device. The lock is a cover and nothing more:
// it hides the content, and the app keeps saving underneath it, so nothing here pauses a save.
//
// The cover is a window of its own at the level of alerts. It is not a view of the document: a sheet
// that is open, or the picture the system takes for the app switcher, is covered too.
@MainActor @Observable final class AppLock {
  static let shared = AppLock()
  static let enabledKey = "appLockEnabled"
  static let delayKey = "appLockDelayMinutes"

  private(set) var policy: AppLockPolicy
  // What the person chose and what the organisation requires. Stored (and so observed) so that Settings
  // redraws when it changes; refreshed by `syncPolicy`.
  private(set) var settings: AppLockSettings
  private(set) var method: LockMethod = .passcode
  // False when the device has no passcode: the lock cannot be turned on then.
  private(set) var passcodeAvailable = true

  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private let managed: ManagedSettings
  @ObservationIgnored private var authenticating = false
  #if os(iOS)
    @ObservationIgnored private var cover: UIWindow?
  #endif

  init(defaults: UserDefaults = .standard, managed: ManagedSettings = .shared) {
    self.defaults = defaults
    self.managed = managed
    // A cold start with the lock on starts locked: the content is not shown before the device has
    // checked the person (AppLockPolicy.init).
    let current = Self.settings(defaults: defaults, managed: managed.configuration)
    settings = current
    policy = AppLockPolicy(enabled: current.enabled && !Self.uiTesting, delay: current.delay)
    refreshAvailability()
  }

  private static func settings(defaults: UserDefaults, managed: ManagedConfiguration) -> AppLockSettings {
    let chosenDelay = AppLockDelay(rawValue: defaults.integer(forKey: delayKey)) ?? .immediately
    return AppLockSettings.resolve(
      chosenEnabled: defaults.bool(forKey: enabledKey), chosenDelay: chosenDelay, managed: managed)
  }

  // UI tests start with a storage folder of their own; a lock would stand between them and the library.
  static var uiTesting: Bool {
    #if DEBUG
      CommandLine.arguments.contains { $0.hasPrefix("--ui-test-storage=") }
    #else
      false
    #endif
  }

  func refreshAvailability() {
    syncPolicy()
    let context = LAContext()
    var error: NSError?
    passcodeAvailable = context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    switch context.biometryType {
    case .faceID: method = .faceID
    case .touchID: method = .touchID
    default: method = .passcode
    }
  }

  // Asks the device. Only one check at a time; a second request while one is shown is refused.
  func authenticate(reason: String) async -> Bool {
    guard !authenticating else { return false }
    authenticating = true
    defer { authenticating = false }
    do {
      try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
      return true
    } catch {
      return false
    }
  }

  // Switching the lock on or off needs one successful check; without a passcode it cannot be on.
  func setEnabled(_ on: Bool) async -> Bool {
    guard !settings.enabledIsManaged, passcodeAvailable else { return false }
    let reason = on ? tr("Turn on app lock") : tr("Turn off app lock")
    guard await authenticate(reason: reason) else { return false }
    defaults.set(on, forKey: Self.enabledKey)
    syncPolicy()
    applyCover()
    return true
  }

  func setDelay(_ delay: AppLockDelay) {
    defaults.set(delay.rawValue, forKey: Self.delayKey)
    syncPolicy()
  }

  // Called with every scene change, and once when the window appears (a cold start is already active,
  // so no change is reported for it).
  func scenePhaseChanged(_ phase: ScenePhase, now: Date = .now) {
    syncPolicy()
    switch phase {
    case .active:
      policy.didBecomeActive(at: now)
      applyCover()
      if policy.locked { Task { await unlockIfNeeded() } }
    case .inactive, .background:
      // The cover must be up before the system takes the picture for the app switcher.
      policy.didResignActive(at: now)
      applyCover()
    @unknown default:
      break
    }
  }

  func unlockIfNeeded() async {
    guard policy.locked else { return }
    guard await authenticate(reason: tr("Unlock NotesCraft")) else { return }
    policy.unlock()
    applyCover()
  }

  // The lock follows what is set now (a profile may have changed it while the app ran).
  private func syncPolicy() {
    settings = Self.settings(defaults: defaults, managed: managed.configuration)
    policy.setEnabled(settings.enabled && !Self.uiTesting)
    policy.setDelay(settings.delay)
  }

  private func applyCover() {
    #if os(iOS)
      if policy.covering {
        if cover == nil, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
          let window = UIWindow(windowScene: scene)
          window.windowLevel = .alert + 1
          let host = UIHostingController(rootView: ThemedRoot { LockCover() })
          host.view.backgroundColor = .clear
          window.rootViewController = host
          cover = window
        }
        cover?.isHidden = false
      } else {
        cover?.isHidden = true
      }
    #endif
  }
}

// What is shown instead of the notes. It is opaque: nothing of the document shows through it.
struct LockCover: View {
  var body: some View {
    VStack(spacing: 20) {
      Symbol("lock.fill").font(.theme(54, .light)).foregroundStyle(Color.theme(.secondaryAccent))
      Text("NotesCraft is locked").font(.theme(.title2)).foregroundStyle(Color.theme(.textPrimary))
      Button {
        Task { await AppLock.shared.unlockIfNeeded() }
      } label: {
        Label("Unlock", systemImage: Icon.name("lock.open")).font(.theme(.headline))
      }
      .buttonStyle(.themedProminent(horizontal: 24, vertical: 14))
      .accessibilityIdentifier("appLockUnlock")
    }
    .padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Color.theme(.background))
  }
}
