import Foundation
import Testing

@testable import NoteCraftCore

private let start = Date(timeIntervalSinceReferenceDate: 0)

@Test func aColdStartWithTheLockOnIsLocked() {
  let policy = AppLockPolicy(enabled: true, delay: .fifteenMinutes)
  #expect(policy.locked)
  #expect(policy.covering)
}

@Test func aColdStartWithoutTheLockIsOpen() {
  let policy = AppLockPolicy(enabled: false)
  #expect(!policy.locked)
  #expect(!policy.covering)
}

@Test func theCoverComesAtOnceWhenTheAppLeavesTheForeground() {
  var policy = AppLockPolicy(enabled: true, delay: .fifteenMinutes)
  policy.unlock()
  #expect(!policy.covering)
  // The app switcher takes its picture at this step: the content must already be hidden.
  policy.didResignActive(at: start)
  #expect(policy.covering)
  #expect(!policy.locked)
}

@Test func returningWithinTheDelayOnlyRemovesTheCover() {
  var policy = AppLockPolicy(enabled: true, delay: .fiveMinutes)
  policy.unlock()
  policy.didResignActive(at: start)
  policy.didBecomeActive(at: start.addingTimeInterval(60))
  #expect(!policy.locked)
  #expect(!policy.covering)
}

@Test func returningAfterTheDelayLocks() {
  var policy = AppLockPolicy(enabled: true, delay: .fiveMinutes)
  policy.unlock()
  policy.didResignActive(at: start)
  policy.didBecomeActive(at: start.addingTimeInterval(5 * 60))
  #expect(policy.locked)
  #expect(policy.covering)
}

@Test func immediatelyLocksOnReturnFromAnyAbsence() {
  var policy = AppLockPolicy(enabled: true, delay: .immediately)
  policy.unlock()
  policy.didResignActive(at: start)
  policy.didBecomeActive(at: start.addingTimeInterval(1))
  #expect(policy.locked)
}

@Test func aSecondStepOutOfTheForegroundDoesNotRestartTheDelay() {
  var policy = AppLockPolicy(enabled: true, delay: .oneMinute)
  policy.unlock()
  policy.didResignActive(at: start)
  policy.didResignActive(at: start.addingTimeInterval(50))
  #expect(!policy.locked)
  policy.didBecomeActive(at: start.addingTimeInterval(61))
  #expect(policy.locked)
}

@Test func aLockedAppStaysLockedUntilUnlocked() {
  var policy = AppLockPolicy(enabled: true, delay: .fifteenMinutes)
  policy.unlock()
  policy.didResignActive(at: start)
  policy.didBecomeActive(at: start.addingTimeInterval(1))
  #expect(!policy.locked)
  policy.didResignActive(at: start.addingTimeInterval(2))
  policy.didBecomeActive(at: start.addingTimeInterval(3600))
  #expect(policy.locked)
  policy.didResignActive(at: start.addingTimeInterval(3601))
  policy.didBecomeActive(at: start.addingTimeInterval(3602))
  #expect(policy.locked)
}

@Test func withTheLockOffNothingIsCoveredOrLocked() {
  var policy = AppLockPolicy(enabled: false, delay: .immediately)
  policy.didResignActive(at: start)
  #expect(!policy.covering)
  policy.didBecomeActive(at: start.addingTimeInterval(9999))
  #expect(!policy.locked)
}

@Test func switchingOffClearsTheLock() {
  var policy = AppLockPolicy(enabled: true, delay: .immediately)
  policy.setEnabled(false)
  #expect(!policy.locked)
  #expect(!policy.covering)
}

@Test func delayChoicesRoundDownToTheLongestAllowedValue() {
  #expect(AppLockDelay(atMostMinutes: 0) == .immediately)
  #expect(AppLockDelay(atMostMinutes: 1) == .oneMinute)
  #expect(AppLockDelay(atMostMinutes: 3) == .oneMinute)
  #expect(AppLockDelay(atMostMinutes: 10) == .fiveMinutes)
  #expect(AppLockDelay(atMostMinutes: 60) == .fifteenMinutes)
  #expect(AppLockDelay.fiveMinutes.seconds == 300)
}

@Test func withoutManagementTheChosenSettingsApply() {
  let settings = AppLockSettings.resolve(
    chosenEnabled: true, chosenDelay: .oneMinute, managed: .none)
  #expect(
    settings == AppLockSettings(
      enabled: true, delay: .oneMinute, enabledIsManaged: false, delayIsManaged: false,
      longestDelay: .fifteenMinutes))
}

@Test func aRequiredLockCannotBeSwitchedOff() {
  let settings = AppLockSettings.resolve(
    chosenEnabled: false, chosenDelay: .immediately, managed: ManagedConfiguration(requireAppLock: true))
  #expect(settings.enabled)
  #expect(settings.enabledIsManaged)
}

@Test func anOrganisationCanSwitchTheLockOffToo() {
  let settings = AppLockSettings.resolve(
    chosenEnabled: true, chosenDelay: .immediately, managed: ManagedConfiguration(requireAppLock: false))
  #expect(!settings.enabled)
  #expect(settings.enabledIsManaged)
}

@Test func aManagedDelayIsNeverLaxerThanTheOrganisationAsked() {
  let managed = ManagedConfiguration(appLockDelay: 5)
  let shorter = AppLockSettings.resolve(chosenEnabled: true, chosenDelay: .oneMinute, managed: managed)
  #expect(shorter.delay == .oneMinute)
  #expect(shorter.delayIsManaged)
  #expect(shorter.longestDelay == .fiveMinutes)
  let stricter = AppLockSettings.resolve(chosenEnabled: true, chosenDelay: .immediately, managed: managed)
  #expect(stricter.delay == .immediately)
  let laxer = AppLockSettings.resolve(chosenEnabled: true, chosenDelay: .fifteenMinutes, managed: managed)
  #expect(laxer.delay == .fiveMinutes)
}

@Test func thePersonsStricterDelayIsKeptAndALaxerOneIsNot() {
  // The organisation asks for one minute; the person may choose less, never more.
  let managed = ManagedConfiguration(appLockDelay: 1)
  #expect(AppLockSettings.resolve(chosenEnabled: true, chosenDelay: .fifteenMinutes, managed: managed).delay == .oneMinute)
  #expect(AppLockSettings.resolve(chosenEnabled: true, chosenDelay: .immediately, managed: managed).delay == .immediately)
  // Fifteen minutes from the organisation does not let the person have one minute less than that.
  let fifteen = ManagedConfiguration(appLockDelay: 15)
  #expect(AppLockSettings.resolve(chosenEnabled: true, chosenDelay: .oneMinute, managed: fifteen).delay == .oneMinute)
}

@Test func aManagedDelayBelowAChoiceRoundsDown() {
  #expect(AppLockSettings.resolve(chosenEnabled: true, chosenDelay: .fifteenMinutes, managed: ManagedConfiguration(appLockDelay: 3)).delay == .oneMinute)
  #expect(AppLockSettings.resolve(chosenEnabled: true, chosenDelay: .fifteenMinutes, managed: ManagedConfiguration(appLockDelay: 3)).delayIsManaged)
}
