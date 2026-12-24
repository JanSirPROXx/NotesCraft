import AppIntents
import NoteCraftCore
import SwiftUI

// A quick note is a notebook without questions: it is made in the folder in front, on the paper chosen last,
// named by its day, and opens for writing. It is asked for in the New menu, with ⌥⌘N, or by the system's
// shortcuts, which may start the app for it.
enum QuickNote {
  private static let paperKey = "quickNotePaper"

  @MainActor static func title(on date: Date) -> String {
    let day = date.formatted(
      Date.FormatStyle(locale: LanguageStore.shared.locale).day().month(.abbreviated).year())
    return "\(tr("Quick note")) \(day)"
  }

  // The paper of the notebook that was created last.
  static func paper(in preferences: UserDefaults = .standard) -> Paper {
    preferences.data(forKey: paperKey).flatMap { try? JSONDecoder().decode(Paper.self, from: $0) }
      ?? Paper(pattern: .ruled)
  }
  static func remember(_ paper: Paper, in preferences: UserDefaults = .standard) {
    preferences.set(try? JSONEncoder().encode(paper), forKey: paperKey)
  }
}

// A quick note the system asked for. The app may just be starting, without its storage folder, or be locked: the
// wish waits for both, but not for long, so that no notebook appears out of nowhere later.
@MainActor @Observable final class QuickNoteRequest {
  static let shared = QuickNoteRequest()
  static let patience: TimeInterval = 60
  private(set) var asked: Date?

  func ask(at now: Date = Date()) { asked = now }

  // One window answers, once.
  func answer(in vault: VaultController, locked: Bool, at now: Date = Date()) async {
    guard let asked else { return }
    guard now.timeIntervalSince(asked) < Self.patience else {
      self.asked = nil
      return
    }
    guard !locked, vault.root != nil, vault.shared.front === vault else { return }
    self.asked = nil
    await vault.quickNote(on: now)
  }
}

extension VaultController {
  func quickNote(on date: Date = Date(), paper: Paper = QuickNote.paper()) async {
    guard folder != nil else {
      error = tr("Choose a storage folder first.")
      return
    }
    guard !busy, !managing else { return }
    await create(title: QuickNote.title(on: date), paper: paper)
  }
}

struct NewQuickNoteIntent: AppIntent {
  static let title: LocalizedStringResource = "New quick note"
  static let description = IntentDescription("Creates a notebook in the storage folder and opens it for writing.")
  static let openAppWhenRun = true

  @MainActor func perform() async throws -> some IntentResult {
    QuickNoteRequest.shared.ask()
    return .result()
  }
}

struct NotesCraftShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: NewQuickNoteIntent(),
      phrases: ["New quick note in \(.applicationName)", "Quick note in \(.applicationName)"],
      shortTitle: "Quick note", systemImageName: "square.and.pencil")
  }
}
