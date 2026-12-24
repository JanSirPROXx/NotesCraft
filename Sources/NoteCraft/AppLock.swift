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
// The cover is a window of its own at the level of alerts, one in every window scene of the app. It is
// not a view of the document: a sheet that is open, or the picture the system takes for the app
// switcher, is covered too.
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
    private struct Cover {
      let window: UIWindow
      weak var under: UIWindow?
    }
    @ObservationIgnored private var covers: [ObjectIdentifier: Cover] = [:]
    // Scenes that are not in front, though the app may be, in another window.
    @ObservationIgnored private var away: Set<ObjectIdentifier> = []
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
    #if os(iOS)
      followScenes()
    #endif
  }

  private static func settings(defaults: UserDefaults, managed: ManagedConfiguration) -> AppLockSettings {
    let chosenDelay = AppLockDelay(rawValue: defaults.integer(forKey: delayKey)) ?? .immediately
    return AppLockSettings.resolve(
      chosenEnabled: defaults.bool(forKey: enabledKey), chosenDelay: chosenDelay, managed: managed)
  }

  // UI tests start with a storage folder of their own; a lock would stand between them and the library.
  // `--ui-test-lock` is the test of the lock itself.
  static var uiTesting: Bool {
    #if DEBUG
      CommandLine.arguments.contains { $0.hasPrefix("--ui-test-storage=") }
        && !CommandLine.arguments.contains("--ui-test-lock")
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

  // Called with every scene change, and once when the window appears (a cold start may be active
  // already, so no change is reported for it).
  func scenePhaseChanged(_ phase: ScenePhase, now: Date = .now) {
    syncPolicy()
    var asks = false
    switch phase {
    case .active: asks = policy.didBecomeActive(at: now)
    case .inactive:
      // On the Mac a window is inactive whenever another app is used, next to it: that is not leaving.
      // On iPhone and iPad the cover must be up before the system takes the app switcher's picture.
      #if !targetEnvironment(macCatalyst)
        policy.didResignActive()
      #endif
    case .background: policy.didEnterBackground(at: now)
    @unknown default: break
    }
    applyCover()
    if asks { Task { await unlock() } }
  }

  func unlock() async {
    guard policy.locked else { return }
    // Without a passcode there is nothing to check against; the cover says what to do.
    refreshAvailability()
    guard passcodeAvailable, await authenticate(reason: tr("Unlock NotesCraft")) else { return }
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
      for case let scene as UIWindowScene in UIApplication.shared.connectedScenes { applyCover(to: scene) }
    #endif
  }

  #if os(iOS)
    private func applyCover(to scene: UIWindowScene) {
      let id = ObjectIdentifier(scene)
      guard policy.covers(windowInFront: !away.contains(id)) else {
        guard let cover = covers.removeValue(forKey: id) else { return }
        // The keyboard goes back to what is under the cover.
        if cover.window.isKeyWindow { cover.under?.makeKey() }
        cover.window.isHidden = true
        return
      }
      guard covers[id] == nil, scene.session.role == .windowApplication else { return }
      let window = UIWindow(windowScene: scene)
      window.windowLevel = .alert + 1
      window.rootViewController = UIHostingController(rootView: ThemedRoot { LockCover() })
      covers[id] = Cover(window: window, under: scene.keyWindow)
      // The key window gets the keys of a keyboard: they must not write into the notes under the cover.
      window.makeKeyAndVisible()
    }

    // A window that opens while the app is locked is covered before it shows anything, and one that
    // leaves the screen is covered though the app stays in front with another window.
    private func followScenes() {
      func follow(_ name: Notification.Name, _ change: @escaping @MainActor (AppLock, UIWindowScene) -> Void) {
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
          // Delivered on the main queue, where the scene belongs.
          nonisolated(unsafe) let note = note
          MainActor.assumeIsolated {
            guard let self, let scene = note.object as? UIWindowScene else { return }
            change(self, scene)
          }
        }
      }
      follow(UIScene.willConnectNotification) { lock, scene in lock.applyCover(to: scene) }
      follow(UIScene.didActivateNotification) { lock, scene in
        lock.away.remove(ObjectIdentifier(scene))
        lock.applyCover(to: scene)
      }
      // On the Mac a window is inactive whenever another one is used, next to it: that is not leaving.
      #if !targetEnvironment(macCatalyst)
        follow(UIScene.willDeactivateNotification) { lock, scene in
          lock.away.insert(ObjectIdentifier(scene))
          lock.applyCover(to: scene)
        }
      #endif
      follow(UIScene.didDisconnectNotification) { lock, scene in
        lock.away.remove(ObjectIdentifier(scene))
        lock.covers[ObjectIdentifier(scene)] = nil
      }
    }
  #endif
}

// What is shown instead of the notes. It is opaque: nothing of the document shows through it. While the
// app is only covered (the app switcher, Control Centre) there is nothing to unlock.
struct LockCover: View {
  var body: some View {
    let lock = AppLock.shared
    VStack(spacing: 20) {
      Symbol("lock.fill").font(.theme(54, .light)).foregroundStyle(Color.theme(.secondaryAccent))
      if lock.policy.locked {
        Text("NotesCraft is locked").font(.theme(.title2)).foregroundStyle(Color.theme(.textPrimary))
        if lock.passcodeAvailable {
          Button {
            Task { await lock.unlock() }
          } label: {
            Label("Unlock", systemImage: Icon.name("lock.open")).font(.theme(.headline))
          }
          .buttonStyle(.themedProminent(horizontal: 24, vertical: 14))
          .accessibilityIdentifier("appLockUnlock")
        } else {
          Text("Set a passcode on this device to use app lock.")
            .font(.theme(.callout)).foregroundStyle(Color.theme(.textSecondary))
            .multilineTextAlignment(.center)
        }
      }
    }
    .padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Color.theme(.background).ignoresSafeArea())
  }
}
