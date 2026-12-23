import Foundation
import NoteCraftCore
import Testing

@testable import NoteCraft

@Test func theActivityIsBusyUnderThePenAndForAMomentAfter() async throws {
  let pen = InkActivity()
  #expect(!pen.isBusy(grace: .milliseconds(50)))
  pen.began()
  #expect(pen.isBusy(grace: .milliseconds(50)))
  pen.ended()
  #expect(pen.isBusy(grace: .seconds(60)), "the next stroke of a word follows within the grace")
  try await Task.sleep(for: .milliseconds(150))
  #expect(!pen.isBusy(grace: .milliseconds(80)))
}

// On a busy machine a task can wait most of a minute for its turn, so these tests do not say how soon
// `idle` returns: they give it an hour, which the time limit would show, and look at the pen after.
@Test(.timeLimit(.minutes(5))) func idleReturnsAtOnceWhenNobodyIsWriting() async {
  let pen = InkActivity()
  await pen.idle(grace: .seconds(3600), maxWait: .seconds(3600))
  #expect(!pen.isBusy(grace: .seconds(3600)), "no waiting for a grace that nobody started")
}

@Test(.timeLimit(.minutes(5))) func idleWaitsForThePenToBeUpAndNeverLongerThanItIsToldTo() async throws {
  let clock = ContinuousClock()
  let pen = InkActivity()
  pen.began()
  async let lifted: Void = {
    try? await Task.sleep(for: .milliseconds(200))
    pen.ended()
  }()
  let waited = await clock.measure { await pen.idle(grace: .milliseconds(100), maxWait: .seconds(3600)) }
  await lifted
  #expect(waited >= .milliseconds(280), "up for the grace after the lift")

  // A pen that stays down for ever holds nothing back for longer than `maxWait`: the wait is over
  // with the pen still down. (After 30 s a pen no longer counts as down, so a turn that came later
  // than that says nothing, and it is tried again.)
  var gaveUpUnderThePen = false
  for _ in 0..<4 where !gaveUpUnderThePen {
    pen.began()
    let capped = await clock.measure {
      await pen.idle(grace: .milliseconds(100), maxWait: .milliseconds(300))
    }
    #expect(capped >= .milliseconds(280))
    gaveUpUnderThePen = pen.isBusy(grace: .zero)
  }
  #expect(gaveUpUnderThePen)
}

@Test func theBlockingWaitForABackgroundThreadFollowsTheSameRules() {
  let clock = ContinuousClock()
  let pen = InkActivity()
  #expect(clock.measure { pen.waitUntilIdle(grace: .seconds(30), maxWait: .seconds(30)) } < .seconds(10))
  pen.began()
  let capped = clock.measure { pen.waitUntilIdle(grace: .milliseconds(50), maxWait: .milliseconds(200)) }
  #expect(capped >= .milliseconds(180) && capped < .seconds(10))
}

@MainActor @Test func theAutosaveWaitsUntilThePenIsUp() async throws {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  let url = folder.appendingPathComponent("Note.md")
  try Data("# Lecture\n".utf8).write(to: url)
  let vault = VaultController(preferences: try #require(UserDefaults(suiteName: UUID().uuidString)))
  let pen = InkActivity()
  vault.inkActivity = pen
  await vault.choose(folder)
  await vault.open(try #require(vault.entries.first))
  let session = try #require(vault.active)

  pen.began()
  session.markdown += "written under the pen\n"
  vault.changed(session)
  // The debounce alone is 0.6 s: after 1.2 s a save that did not wait would long be done.
  try await Task.sleep(for: .milliseconds(1_200))
  #expect(session.dirty, "nothing is written while the pen is down")
  #expect(try String(contentsOf: url, encoding: .utf8) == "# Lecture\n")

  pen.ended()
  try await eventually { !session.dirty }
  #expect(!session.dirty, "saved once the pen has been up for a moment")
  #expect(try String(contentsOf: url, encoding: .utf8) == session.markdown)
}

@MainActor @Test func aBackgroundSaveLeavesWhatWasWrittenMeanwhileToTheNextScheduledOne() async throws {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  try Data("# Lecture\n".utf8).write(to: folder.appendingPathComponent("Note.md"))
  let vault = VaultController(preferences: try #require(UserDefaults(suiteName: UUID().uuidString)))
  vault.inkActivity = InkActivity()
  await vault.choose(folder)
  await vault.open(try #require(vault.entries.first))
  let session = try #require(vault.active)

  session.markdown += "first\n"
  vault.changed(session)
  session.saveTask?.cancel()
  let saving = Task { @MainActor in await vault.save(session, background: true) }
  // The save is suspended in the write; an edit that lands now moves the generation on.
  await Task.yield()
  session.markdown += "second\n"
  vault.changed(session)
  await saving.value
  #expect(session.dirty, "the second edit is still to be saved, not saved by a second pass at once")
  #expect(session.saveTask != nil, "a later save is scheduled for it")
  session.saveTask?.cancel()
  await vault.save(session)
  #expect(!session.dirty)
}
