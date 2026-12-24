import Foundation
import NoteCraftCore
import Testing

@testable import NoteCraft

@MainActor @Test func theTimerRingsOnceWhenItIsOverAndRemembersItsLength() async throws {
  let preferences = try #require(UserDefaults(suiteName: UUID().uuidString))
  var rings = 0
  let timer = NoteTimer(preferences: preferences) { rings += 1 }
  timer.show()
  #expect(timer.countdown?.length == 1500.0)
  timer.set(minutes: 5)
  // Started almost five minutes ago.
  timer.toggle(at: Date().addingTimeInterval(-299.8))
  #expect(timer.countdown?.isRunning == true && !timer.isOver)
  try await eventually { timer.isOver }
  #expect(rings == 1)
  timer.toggle()
  #expect(!timer.isOver && timer.countdown?.isRunning == true, "started again from the beginning")
  timer.toggle()
  #expect(timer.countdown?.isRunning == false)
  timer.close()
  #expect(timer.countdown == nil)
  let next = NoteTimer(preferences: preferences) {}
  next.show()
  #expect(next.countdown?.length == 300.0)
}
