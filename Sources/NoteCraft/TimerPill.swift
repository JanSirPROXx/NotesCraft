import AudioToolbox
import NoteCraftCore
import SwiftUI

// One timer for the app: it goes on while documents and windows change. Nothing about it is stored but the
// length that was chosen last.
@MainActor @Observable final class NoteTimer {
  static let shared = NoteTimer()
  static let lengths = [5, 10, 15, 25, 45, 60, 90]

  private(set) var countdown: Countdown?
  private(set) var isOver = false
  @ObservationIgnored private var alarm: Task<Void, Never>?
  @ObservationIgnored private let preferences: UserDefaults
  @ObservationIgnored private let ring: @MainActor () -> Void

  init(preferences: UserDefaults = .standard, ring: @escaping @MainActor () -> Void = NoteTimer.ringDevice) {
    self.preferences = preferences
    self.ring = ring
  }

  func show() {
    guard countdown == nil else { return }
    let last = preferences.integer(forKey: "timerMinutes")
    countdown = Countdown(minutes: last > 0 ? last : 25)
    isOver = false
  }
  func set(minutes: Int) {
    preferences.set(minutes, forKey: "timerMinutes")
    alarm?.cancel()
    countdown = Countdown(minutes: minutes)
    isOver = false
  }
  func toggle(at now: Date = Date()) {
    guard countdown != nil else { return }
    if countdown?.isRunning == true, !isOver {
      countdown?.pause(at: now)
      alarm?.cancel()
    } else {
      countdown?.start(at: now)
      isOver = false
      waitForTheEnd()
    }
  }
  func reset() {
    alarm?.cancel()
    countdown?.reset()
    isOver = false
  }
  func close() {
    alarm?.cancel()
    countdown = nil
    isOver = false
  }

  private func waitForTheEnd() {
    alarm?.cancel()
    alarm = Task { [weak self] in
      // The clock on the wall goes on while the app is suspended; the sleep does not have to.
      while let end = self?.countdown?.endsAt, end.timeIntervalSinceNow > 0 {
        do { try await Task.sleep(for: .seconds(min(30, max(0.02, end.timeIntervalSinceNow)))) } catch { return }
      }
      guard let self, !Task.isCancelled, countdown?.isRunning == true else { return }
      isOver = true
      ring()
    }
  }

  // No sound into a recording that is running.
  static func ringDevice() {
    #if os(iOS)
      UINotificationFeedbackGenerator().notificationOccurred(.success)
    #endif
    if RecordingRegistry.shared.active == nil { AudioServicesPlaySystemSound(1005) }
  }
}

// The timer over the page. It is a view of its own, so that a second that passes draws the clock again and
// nothing of the editor.
struct TimerPill: View {
  var timer = NoteTimer.shared

  var body: some View {
    if let countdown = timer.countdown {
      HStack(spacing: 2) {
        Menu {
          ForEach(NoteTimer.lengths, id: \.self) { minutes in
            Button("\(minutes) min") { timer.set(minutes: minutes) }
          }
        } label: {
          TimelineView(.periodic(from: countdown.endsAt ?? .now, by: countdown.isRunning ? 1 : 3600)) { context in
            clock(countdown, at: context.date)
          }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tr("Timer"))
        .accessibilityHint(tr("Sets the time"))
        .accessibilityIdentifier("timerClock")
        button(
          countdown.isRunning && !timer.isOver ? "pause.fill" : "play.fill",
          countdown.isRunning && !timer.isOver ? tr("Pause timer") : tr("Start timer"), id: "timerToggle"
        ) { timer.toggle() }
        if !countdown.isFresh {
          button("arrow.counterclockwise", tr("Reset timer"), id: "timerReset") { timer.reset() }
        }
        button("xmark", tr("Close timer"), id: "timerClose") { timer.close() }
      }
      .foregroundStyle(timer.isOver ? Color.theme(.background) : Color.theme(.quickBarText))
      .padding(.leading, 12).padding(.trailing, 4)
      .background(timer.isOver ? Color.theme(.accent) : Color.theme(.quickBar), in: Capsule())
      .overlay(Capsule().stroke(Color.theme(.quickBarOutline)))
      .shadow(color: .black.opacity(0.12), radius: 5, y: 2)
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("timerPill")
    }
  }

  private func clock(_ countdown: Countdown, at now: Date) -> some View {
    HStack(spacing: 8) {
      ZStack {
        Circle().stroke(lineWidth: 2.5).opacity(0.25)
        Circle().trim(from: 0, to: 1 - countdown.fraction(at: now))
          .stroke(style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
      }
      .frame(width: 16, height: 16)
      Text(Countdown.text(countdown.remaining(at: now))).font(.theme(15, .medium)).monospacedDigit()
    }
    .frame(minHeight: 44).contentShape(Rectangle())
    .accessibilityElement(children: .ignore)
    .accessibilityValue(Countdown.text(countdown.remaining(at: now)))
  }

  private func button(_ symbol: String, _ label: String, id: String, action: @escaping () -> Void) -> some View {
    Button(action: action) { Symbol(symbol).font(.theme(14)).hitTarget(width: 40) }
      .buttonStyle(.plain).accessibilityLabel(label).accessibilityIdentifier(id)
  }
}
