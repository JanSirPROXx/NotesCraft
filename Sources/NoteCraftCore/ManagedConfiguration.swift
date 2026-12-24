import Foundation

// What an organisation sets for the app through device management (managed app configuration). The
// system hands the values over as a dictionary under `ManagedConfiguration.key`; this reads them
// into typed fields. A key that is not known is ignored, and so is a value of the wrong type, so a
// newer or broken profile can never make the app refuse to start. A field that is nil was not set
// by the organisation, and the person's own choice in Settings applies.
public struct ManagedConfiguration: Equatable, Sendable {
  public static let key = "com.apple.configuration.managed"

  // Hides the Marketplace and makes no request to it at all.
  public var disableMarketplace: Bool?
  // The catalog address the Marketplace uses; it is locked to this value. https only.
  public var marketplaceAddress: String?
  // Hides Export, Share and Screenshot of documents wherever the app offers them.
  public var disableExport: Bool?
  // Requires the app lock; the person cannot switch it off.
  public var requireAppLock: Bool?
  // Minutes the app may be left before it locks again. The lock is never made laxer than this.
  public var appLockDelay: Int?
  // Switches sound recording off: no recording can be started, and existing recordings are only played.
  public var disableRecording: Bool?

  public init(
    disableMarketplace: Bool? = nil, marketplaceAddress: String? = nil, disableExport: Bool? = nil,
    requireAppLock: Bool? = nil, appLockDelay: Int? = nil, disableRecording: Bool? = nil
  ) {
    self.disableMarketplace = disableMarketplace
    self.marketplaceAddress = marketplaceAddress
    self.disableExport = disableExport
    self.requireAppLock = requireAppLock
    self.appLockDelay = appLockDelay
    self.disableRecording = disableRecording
  }

  public static let none = ManagedConfiguration()

  // `dictionary` is what `UserDefaults.standard.dictionary(forKey:)` returned for the managed key.
  public init(dictionary: [String: Any]?) {
    guard let dictionary else {
      self = .none
      return
    }
    disableMarketplace = Self.bool(dictionary["disableMarketplace"])
    marketplaceAddress = Self.httpsAddress(dictionary["marketplaceAddress"])
    disableExport = Self.bool(dictionary["disableExport"])
    requireAppLock = Self.bool(dictionary["requireAppLock"])
    appLockDelay = Self.minutes(dictionary["appLockDelay"])
    disableRecording = Self.bool(dictionary["disableRecording"])
  }

  public var isEmpty: Bool { self == .none }

  // Booleans arrive as CFBoolean. A number 0 or 1 is not a boolean here, so a profile that writes
  // an integer where a switch belongs is ignored rather than read as on or off.
  static func bool(_ value: Any?) -> Bool? {
    guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
      return nil
    }
    return number.boolValue
  }

  // Whole numbers only; a string such as "5" or a fraction is ignored.
  static func minutes(_ value: Any?) -> Int? {
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
      return nil
    }
    let whole = number.intValue
    guard Double(whole) == number.doubleValue, whole >= 0 else { return nil }
    return whole
  }

  // The address must be https with a host; the same rule the Marketplace applies to what a person types.
  static func httpsAddress(_ value: Any?) -> String? {
    guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
      !text.isEmpty,
      let url = URL(string: text), url.scheme?.lowercased() == "https", url.host?.isEmpty == false
    else { return nil }
    return text
  }
}
