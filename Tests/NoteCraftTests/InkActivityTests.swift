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
  #expect(pen.isBusy(grace: .milliseconds(80)), "the next stroke of a word follows within the grace")
  try await Task.sleep(for: .milliseconds(150))
  #expect(!pen.isBusy(grace: .milliseconds(80)))
}

@Test func idleReturnsAtOnceWhenNobodyIsWriting() async {
  let pen = InkActivity()
  let clock = ContinuousClock()
  let waited = await clock.measure { await pen.idle(grace: .seconds(30), maxWait: .seconds(30)) }
  #expect(waited < .seconds(10), "no waiting for a grace that nobody started")
}

@Test func idleWaitsForThePenToBeUpAndNeverLongerThanItIsToldTo() async throws {
  let clock = ContinuousClock()
  let pen = InkActivity()
  pen.began()
  async let lifted: Void = {
    try? await Task.sleep(for: .milliseconds(200))
    pen.ended()
  }()
  let waited = await clock.measure { await pen.idle(grace: .milliseconds(100), maxWait: .seconds(60)) }
  await lifted
  #expect(waited >= .milliseconds(280), "up for the grace after the lift")
  // Loose: the whole suite runs in parallel. It only has to be nowhere near `maxWait`.
  #expect(waited < .seconds(30))

  // A pen that stays down for ever holds nothing back for longer than `maxWait`.
  pen.began()
  let capped = await clock.measure { await pen.idle(grace: .milliseconds(100), maxWait: .milliseconds(300)) }
  #expect(capped >= .milliseconds(280) && capped < .seconds(30))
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
  for _ in 0..<80 where session.dirty { try await Task.sleep(for: .milliseconds(100)) }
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
