import Foundation
import NoteCraftCore
import Testing

@Test func aCountdownRunsPausesAndEndsByTheClock() {
  let start = Date(timeIntervalSinceReferenceDate: 1000)
  var timer = Countdown(minutes: 5)
  #expect(timer.isFresh && !timer.isRunning)
  #expect(timer.remaining(at: start) == 300)
  timer.start(at: start)
  #expect(timer.isRunning && !timer.isFresh)
  #expect(timer.remaining(at: start + 60) == 240)
  #expect(abs(timer.fraction(at: start + 60) - 0.2) < 1e-9)
  timer.pause(at: start + 60)
  #expect(timer.remaining(at: start + 4000) == 240, "it stands still")
  timer.start(at: start + 100)
  timer.start(at: start + 200)
  #expect(timer.remaining(at: start + 200) == 140, "starting a timer that runs changes nothing")
  #expect(!timer.isOver(at: start + 339) && timer.isOver(at: start + 340))
  #expect(timer.remaining(at: start + 900) == 0)
  timer.start(at: start + 900)
  #expect(timer.remaining(at: start + 900) == 300, "from the beginning")
  timer.reset()
  #expect(timer.isFresh)
}

@Test func theClockOfACountdownReadsLikeAClock() {
  #expect(Countdown.text(300) == "5:00")
  #expect(Countdown.text(299.2) == "5:00")
  #expect(Countdown.text(65) == "1:05")
  #expect(Countdown.text(0.4) == "0:01")
  #expect(Countdown.text(0) == "0:00")
  #expect(Countdown.text(5400) == "1:30:00")
}
