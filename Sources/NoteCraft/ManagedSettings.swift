import Foundation
import NoteCraftCore
import Observation

// The organisation's settings as the app sees them now. The system writes the managed dictionary into
// the app's defaults and posts the defaults' change notification when an MDM profile changes, so the
// values are read again at each change and the screens that depend on them redraw.
@MainActor @Observable final class ManagedSettings {
  static let shared = ManagedSettings()

  private(set) var configuration: ManagedConfiguration

  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private var observer: NSObjectProtocol?

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    configuration = ManagedConfiguration(dictionary: defaults.dictionary(forKey: ManagedConfiguration.key))
    observer = NotificationCenter.default.addObserver(
      forName: UserDefaults.didChangeNotification, object: defaults, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.reload() }
    }
  }

  func reload() {
    let current = ManagedConfiguration(dictionary: defaults.dictionary(forKey: ManagedConfiguration.key))
    if current != configuration { configuration = current }
  }

  // The Marketplace is off for the organisation: no screen offers it and no request is made.
  var marketplaceDisabled: Bool { configuration.disableMarketplace == true }
  // Document export, share and screenshot are off for the organisation.
  var exportDisabled: Bool { configuration.disableExport == true }
  // Sound recording is off for the organisation: no recording starts, existing ones can still be played.
  var recordingDisabled: Bool { configuration.disableRecording == true }
}
