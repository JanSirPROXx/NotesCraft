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

// `#expect` cannot call what changes a value, and what these return is often beside the point.
private func leave(_ policy: inout AppLockPolicy, at seconds: TimeInterval) {
  policy.didResignActive()
  policy.didEnterBackground(at: start.addingTimeInterval(seconds))
}
@discardableResult private func comeBack(_ policy: inout AppLockPolicy, at seconds: TimeInterval) -> Bool {
  policy.didBecomeActive(at: start.addingTimeInterval(seconds))
}

@Test func theCoverComesAtOnceWhenTheAppLeavesTheForeground() {
  var policy = AppLockPolicy(enabled: true, delay: .fifteenMinutes)
  policy.unlock()
  #expect(!policy.covering)
  // The app switcher takes its picture at this step: the content must already be hidden.
  policy.didResignActive()
  #expect(policy.covering)
  #expect(!policy.locked)
}

@Test func returningWithinTheDelayOnlyRemovesTheCover() {
  var policy = AppLockPolicy(enabled: true, delay: .fiveMinutes)
  policy.unlock()
  leave(&policy, at: 0)
  let asks = comeBack(&policy, at: 60)
  #expect(!asks)
  #expect(!policy.locked)
  #expect(!policy.covering)
}

@Test func returningAfterTheDelayLocksAndAsks() {
  var policy = AppLockPolicy(enabled: true, delay: .fiveMinutes)
  policy.unlock()
  leave(&policy, at: 0)
  let asks = comeBack(&policy, at: 5 * 60)
  #expect(asks)
  #expect(policy.locked)
  #expect(policy.covering)
}

@Test func immediatelyLocksOnReturnFromAnyAbsence() {
  var policy = AppLockPolicy(enabled: true, delay: .immediately)
  policy.unlock()
  leave(&policy, at: 0)
  comeBack(&policy, at: 0)
  #expect(policy.locked)
}

// The device's check, Control Centre and a question such as "allow the camera?" make the app inactive.
// None of them is an absence.
@Test func theDevicesOwnCheckDoesNotLockTheAppAgain() {
  var policy = AppLockPolicy(enabled: true, delay: .immediately)
  let asks = comeBack(&policy, at: 0)
  #expect(asks)
  policy.didResignActive()  // Face ID is on the screen.
  policy.unlock()
  let again = comeBack(&policy, at: 2)
  #expect(!again)
  #expect(!policy.locked)
  #expect(!policy.covering)
}

@Test func aCancelledCheckIsNotAskedAgainUntilTheNextAbsence() {
  var policy = AppLockPolicy(enabled: true, delay: .immediately)
  let first = comeBack(&policy, at: 0)
  policy.didResignActive()
  // The person cancelled: the app is in front again and still locked, with its button.
  let second = comeBack(&policy, at: 2)
  #expect(first)
  #expect(!second)
  #expect(policy.covering)
  leave(&policy, at: 10)
  let third = comeBack(&policy, at: 20)
  #expect(third)
}

@Test func aSecondStepOutOfTheForegroundDoesNotRestartTheDelay() {
  var policy = AppLockPolicy(enabled: true, delay: .oneMinute)
  policy.unlock()
  leave(&policy, at: 0)
  leave(&policy, at: 50)
  #expect(!policy.locked)
  comeBack(&policy, at: 61)
  #expect(policy.locked)
}

@Test func settingTheClockBackDoesNotAvoidTheLock() {
  var policy = AppLockPolicy(enabled: true, delay: .fifteenMinutes)
  policy.unlock()
  leave(&policy, at: 0)
  comeBack(&policy, at: -3600)
  #expect(policy.locked)
}

@Test func aLockedAppStaysLockedUntilUnlocked() {
  var policy = AppLockPolicy(enabled: true, delay: .fifteenMinutes)
  policy.unlock()
  leave(&policy, at: 0)
  comeBack(&policy, at: 1)
  #expect(!policy.locked)
  leave(&policy, at: 2)
  comeBack(&policy, at: 3600)
  #expect(policy.locked)
  leave(&policy, at: 3601)
  comeBack(&policy, at: 3602)
  #expect(policy.locked)
}

@Test func withTheLockOffNothingIsCoveredOrLocked() {
  var policy = AppLockPolicy(enabled: false, delay: .immediately)
  leave(&policy, at: 0)
  #expect(!policy.covering)
  let asks = comeBack(&policy, at: 9999)
  #expect(!asks)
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

// With several windows one can leave the screen while the app goes on in another.
@Test func aWindowThatIsNotInFrontIsCoveredWhileTheAppGoesOn() {
  var policy = AppLockPolicy(enabled: true, delay: .fiveMinutes)
  #expect(policy.covers(windowInFront: true), "locked: every window")
  policy.unlock()
  #expect(!policy.covers(windowInFront: true))
  #expect(policy.covers(windowInFront: false))
  policy.setEnabled(false)
  #expect(!policy.covers(windowInFront: false), "no lock, no cover")
}
