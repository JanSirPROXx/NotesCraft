import NoteCraftCore
import SwiftUI

// The study screen: one card at a time, the page around its strip large and calm. A tap or "Show answer"
// peels the strip back; then four answers, each with the day it comes back. Space and 1 to 4 do the same on a
// keyboard. It ends with a short, kind summary. `load` makes the sitting (the notebook's own, or all due cards).
struct StudySheet: View {
  let title: LocalizedStringKey
  let load: @MainActor (Bool) async -> StudySession

  @Environment(\.dismiss) private var dismiss
  @State private var session: StudySession?
  @State private var cramming = false

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text(title).font(.theme(.title2).bold())
        Spacer()
        if let session, !session.finished, !session.queue.isEmpty {
          Text("\(session.remaining) left")
            .font(.theme(.body)).foregroundStyle(Color.theme(.sheetSecondaryText))
            .monospacedDigit()
        }
        Button { dismiss() } label: {
          Text("Done").font(.theme(.body)).hitTarget(width: 72)
        }
        .buttonStyle(.plain).foregroundStyle(Color.theme(.accent))
      }
      .padding(.horizontal, 16)
      .padding(.top, 8)
      Divider()
      content
    }
    .frame(idealWidth: 680, idealHeight: 760)
    .themedSheet()
    .task(id: cramming) {
      session = nil
      session = await load(cramming)
    }
  }

  @ViewBuilder private var content: some View {
    if let session {
      if session.queue.isEmpty {
        emptyState(session)
      } else if session.finished {
        summary(session)
      } else {
        card(session)
      }
    } else {
      ProgressView()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  private func emptyState(_ session: StudySession) -> some View {
    VStack(spacing: 16) {
      Symbol("rectangle.on.rectangle.angled")
        .font(.theme(40)).foregroundStyle(Color.theme(.sheetSecondaryText))
      if !session.hasStrips {
        Text("Nothing to study yet")
          .font(.theme(.title3).bold())
        Text("Cover something with the tape tool and it becomes a card: the question is what the tape hides.")
          .font(.theme(.body)).multilineTextAlignment(.center)
          .foregroundStyle(Color.theme(.sheetSecondaryText))
      } else {
        Text("Nothing is due now")
          .font(.theme(.title3).bold())
        Text("Every card comes back when it is due. You can go through all of them anyway.")
          .font(.theme(.body)).multilineTextAlignment(.center)
          .foregroundStyle(Color.theme(.sheetSecondaryText))
        Button("Study everything anyway") { cramming = true }
          .buttonStyle(.themedProminent)
          .accessibilityIdentifier("studyEverything")
      }
    }
    .padding(32)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private func card(_ session: StudySession) -> some View {
    VStack(spacing: 20) {
      if session.saveFailed {
        Text("Couldn’t save this answer. Your progress may not be kept.")
          .font(.theme(.caption)).foregroundStyle(Color.theme(.danger))
          .accessibilityIdentifier("studySaveFailed")
      }
      ZStack {
        Color.theme(.editorSurround)
        if let picture = session.picture {
          Image(decorative: session.revealed ? picture.revealed : picture.covered, scale: 1)
            .resizable()
            .scaledToFit()
            .frame(maxWidth: 760)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
            .padding(24)
            .contentShape(Rectangle())
            .onTapGesture { session.reveal() }
            .accessibilityLabel(session.revealed ? Text("The answer") : Text("The question. Tap to show the answer."))
            .accessibilityIdentifier("studyCard")
        } else if session.pictureFailed {
          VStack(spacing: 12) {
            Text("Couldn’t draw this card.").font(.theme(.body))
            Button("Skip") { session.skipGrading() }.buttonStyle(.plain)
              .foregroundStyle(Color.theme(.accent))
          }
          .padding()
        } else {
          ProgressView()
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      controls(session)
        .padding(.horizontal, 16)
        .padding(.bottom, 20)
    }
    .padding(.top, 12)
  }

  @ViewBuilder private func controls(_ session: StudySession) -> some View {
    if !session.revealed {
      Button("Show answer") { session.reveal() }
        .buttonStyle(.themedProminent)
        .keyboardShortcut(.space, modifiers: [])
        .frame(minHeight: 44)
        .accessibilityIdentifier("studyShowAnswer")
    } else if session.cramming {
      Button("Next") { session.skipGrading() }
        .buttonStyle(.themedProminent)
        .keyboardShortcut(.space, modifiers: [])
        .frame(minHeight: 44)
        .accessibilityIdentifier("studyNext")
    } else {
      HStack(spacing: 10) {
        answerButton(session, .again, key: "1")
        answerButton(session, .hard, key: "2")
        answerButton(session, .good, key: "3")
        answerButton(session, .easy, key: "4")
      }
    }
  }

  private func answerButton(_ session: StudySession, _ grade: StudyAnswer, key: Character) -> some View {
    Button {
      session.answer(grade)
    } label: {
      VStack(spacing: 2) {
        Text(Self.gradeTitle(grade)).font(.theme(.headline))
        Text(StudyTiming.label(until: session.due(for: grade), now: Date()))
          .font(.theme(.caption)).foregroundStyle(Color.theme(.sheetSecondaryText))
      }
      .frame(maxWidth: .infinity, minHeight: 56)
      .contentShape(Rectangle())
    }
    .buttonStyle(.bordered)
    .keyboardShortcut(KeyEquivalent(key), modifiers: [])
    .accessibilityIdentifier("studyAnswer-\(grade.quality)")
  }

  private static func gradeTitle(_ grade: StudyAnswer) -> LocalizedStringKey {
    switch grade {
    case .again: "Again"
    case .hard: "Hard"
    case .good: "Good"
    case .easy: "Easy"
    }
  }

  private func summary(_ session: StudySession) -> some View {
    VStack(spacing: 14) {
      Symbol("checkmark.circle")
        .font(.theme(44)).foregroundStyle(Color.theme(.accent))
      Text("Well done. You went through \(session.reviewed) cards.")
        .font(.theme(.title3).bold()).multilineTextAlignment(.center)
      if !session.cramming, let next = session.nextDue() {
        Text("The next card comes back \(StudyTiming.phrase(for: next)).")
          .font(.theme(.body)).foregroundStyle(Color.theme(.sheetSecondaryText))
          .multilineTextAlignment(.center)
      }
    }
    .padding(32)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .accessibilityIdentifier("studySummary")
  }
}

// How long until a card comes back, in the language of the device. Within a day it is hours or minutes ("10 min",
// "8 h"); from the next calendar day on it is the day ("tomorrow", "in 4 days"). Cards are due from 04:00, so a
// card answered in the evening is "tomorrow" and not "8 h".
enum StudyTiming {
  static func label(until due: Date, now: Date, calendar: Calendar = .current) -> String {
    let interval = due.timeIntervalSince(now)
    let days = calendar.dateComponents(
      [.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: due)
    ).day ?? 0
    if days >= 1 {
      let formatter = RelativeDateTimeFormatter()
      formatter.unitsStyle = .short
      formatter.dateTimeStyle = .numeric
      return formatter.localizedString(from: DateComponents(day: days))
    }
    let formatter = DateComponentsFormatter()
    formatter.unitsStyle = .short
    formatter.maximumUnitCount = 1
    formatter.allowedUnits = interval < 3570 ? [.minute] : [.hour]
    return formatter.string(from: whole(interval)) ?? ""
  }

  // The nearest whole minute or hour, at least one: ten minutes that began a moment ago are not nine.
  private static func whole(_ interval: TimeInterval) -> TimeInterval {
    let unit: TimeInterval = interval < 3570 ? 60 : 3600
    return max(1, (interval / unit).rounded()) * unit
  }

  // "tomorrow", "in 4 days", "in 10 min": for a sentence about the next card.
  static func phrase(for due: Date, now: Date = Date()) -> String {
    let formatter = RelativeDateTimeFormatter()
    formatter.unitsStyle = .full
    formatter.dateTimeStyle = .numeric
    let interval = due.timeIntervalSince(now)
    return formatter.localizedString(fromTimeInterval: interval < 86_400 ? whole(interval) : interval)
  }
}

// The number of cards due in a document, as a small pill in the library; nothing when none is due.
struct StudyBadge: View {
  let count: Int

  var body: some View {
    if count > 0 {
      Text("\(count) to study")
        .font(.theme(.caption).bold())
        .padding(.horizontal, 7).padding(.vertical, 2)
        .background(Capsule().fill(Color.theme(.accent).opacity(0.2)))
        .foregroundStyle(Color.theme(.accent))
        .accessibilityLabel(Text("\(count) cards to study"))
    }
  }
}
