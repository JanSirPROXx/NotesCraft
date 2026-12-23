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

@Test func delayChoicesRoundUpToTheNearestAllowedValue() {
  #expect(AppLockDelay(atLeastMinutes: 0) == .immediately)
  #expect(AppLockDelay(atLeastMinutes: 1) == .oneMinute)
  #expect(AppLockDelay(atLeastMinutes: 2) == .fiveMinutes)
  #expect(AppLockDelay(atLeastMinutes: 10) == .fifteenMinutes)
  #expect(AppLockDelay(atLeastMinutes: 90) == .fifteenMinutes)
  #expect(AppLockDelay.fiveMinutes.seconds == 300)
}

@Test func withoutManagementTheChosenSettingsApply() {
  let settings = AppLockSettings.resolve(
    chosenEnabled: true, chosenDelay: .oneMinute, managed: .none)
  #expect(settings == AppLockSettings(enabled: true, delay: .oneMinute, enabledIsManaged: false, delayIsManaged: false))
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
  let lax = AppLockSettings.resolve(chosenEnabled: true, chosenDelay: .oneMinute, managed: managed)
  #expect(lax.delay == .fiveMinutes)
  #expect(lax.delayIsManaged)
  let stricter = AppLockSettings.resolve(chosenEnabled: true, chosenDelay: .immediately, managed: managed)
  #expect(stricter.delay == .fiveMinutes)
  let person = AppLockSettings.resolve(chosenEnabled: true, chosenDelay: .fifteenMinutes, managed: managed)
  #expect(person.delay == .fifteenMinutes)
  #expect(!person.delayIsManaged)
}
