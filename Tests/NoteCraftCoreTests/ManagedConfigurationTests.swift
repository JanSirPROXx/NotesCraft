import Foundation
import Testing

@testable import NoteCraftCore

@Test func absentManagedConfigurationSetsNothing() {
  #expect(ManagedConfiguration(dictionary: nil) == .none)
  #expect(ManagedConfiguration(dictionary: [:]).isEmpty)
}

@Test func readsEveryKnownKey() {
  let config = ManagedConfiguration(dictionary: [
    "disableMarketplace": true,
    "marketplaceAddress": "https://packs.example.com/notecraft/",
    "disableExport": false,
    "requireAppLock": true,
    "appLockDelay": 5,
  ])
  #expect(config.disableMarketplace == true)
  #expect(config.marketplaceAddress == "https://packs.example.com/notecraft/")
  #expect(config.disableExport == false)
  #expect(config.requireAppLock == true)
  #expect(config.appLockDelay == 5)
}

@Test func wrongTypesAreIgnored() {
  let config = ManagedConfiguration(dictionary: [
    "disableMarketplace": "yes",
    "disableExport": 1,
    "requireAppLock": 0,
    "appLockDelay": "5",
    "marketplaceAddress": 42,
  ])
  #expect(config == .none)
}

@Test func integerIsNotReadAsBooleanAndBooleanNotAsMinutes() {
  let config = ManagedConfiguration(dictionary: ["appLockDelay": true, "requireAppLock": NSNumber(value: 1)])
  #expect(config.appLockDelay == nil)
  #expect(config.requireAppLock == nil)
}

@Test func unknownKeysAreIgnored() {
  let config = ManagedConfiguration(dictionary: ["someFutureKey": true, "disableExport": true])
  #expect(config == ManagedConfiguration(disableExport: true))
}

@Test func marketplaceAddressMustBeHttpsWithAHost() {
  #expect(ManagedConfiguration(dictionary: ["marketplaceAddress": "http://packs.example.com/"]).marketplaceAddress == nil)
  #expect(ManagedConfiguration(dictionary: ["marketplaceAddress": "https://"]).marketplaceAddress == nil)
  #expect(ManagedConfiguration(dictionary: ["marketplaceAddress": "file:///tmp/catalog"]).marketplaceAddress == nil)
  #expect(ManagedConfiguration(dictionary: ["marketplaceAddress": "  "]).marketplaceAddress == nil)
  #expect(
    ManagedConfiguration(dictionary: ["marketplaceAddress": " HTTPS://packs.example.com/x/ "]).marketplaceAddress
      == "HTTPS://packs.example.com/x/")
}

@Test func negativeOrFractionalMinutesAreIgnored() {
  #expect(ManagedConfiguration(dictionary: ["appLockDelay": -1]).appLockDelay == nil)
  #expect(ManagedConfiguration(dictionary: ["appLockDelay": 2.5]).appLockDelay == nil)
  #expect(ManagedConfiguration(dictionary: ["appLockDelay": 0]).appLockDelay == 0)
  #expect(ManagedConfiguration(dictionary: ["appLockDelay": 2.0]).appLockDelay == 2)
}
