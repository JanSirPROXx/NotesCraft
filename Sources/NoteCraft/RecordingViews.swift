import AVFoundation
#if os(iOS)
  import UIKit
#endif
import NoteCraftCore
import SwiftUI

// The recording controls of a notebook: the microphone in the top bar, the calm pill while it records,
// the one-time line about others, the prompt for interrupted recordings, and the list with playback.

enum RecordingTitle {
  /// "Recording 24 Dec 2026, 18:00", the name a new recording gets.
  static func new(at date: Date = Date()) -> String {
    let stamp = date.formatted(date: .abbreviated, time: .shortened)
    return tr("Recording \(stamp)")
  }
}

/// The notebook's edit to its recordings. Recordings are not part of the undo history: an undo of ink
/// keeps the audio that was recorded meanwhile, and a recording is only removed by its own delete.
@MainActor
enum RecordingEdit {
  static func update(_ document: Binding<NoteDocument>, _ body: (inout [Recording]) -> Void) {
    var list = document.wrappedValue.package.notebook.recordings ?? []
    body(&list)
    document.wrappedValue.package.notebook.recordings = list.isEmpty ? nil : list
    document.wrappedValue.package.notebook.revision += 1
  }
}

/// The microphone in the top bar. Tapping it starts a recording; while one runs the same button opens
/// the list, and the pill at the bottom holds pause and stop.
struct RecordingButton: View {
  let recorder: RecordingController
  let document: Binding<NoteDocument>
  let fileURL: URL?
  let onPlay: (Recording) -> Void
  var available: Bool = true
  @State private var listing = false

  var body: some View {
    let recording = recorder.isActive
    Button {
      if recording {
        listing = true
      } else {
        start()
      }
    } label: {
      Symbol(recording ? "record.circle.fill" : "mic")
        .font(.theme(19))
        .foregroundStyle(recording ? Color.red : Color.theme(.toolBarText))
        .hitTarget(width: 44)
    }
    .buttonStyle(.plain)
    .disabled(!available || fileURL == nil || ManagedSettings.shared.recordingDisabled)
    .help(available ? "" : tr("Recording is not available in PDF documents yet."))
    .accessibilityLabel(recording ? tr("Recording") : tr("Record audio"))
    .accessibilityHint(recording ? tr("Shows the recordings of this notebook") : tr("Starts a recording in this notebook"))
    .accessibilityIdentifier("recordingButton")
    .contextMenu {
      Button(tr("Recordings")) { listing = true }
    }
    .sheet(isPresented: $listing) {
      RecordingsSheet(
        document: document, fileURL: fileURL, recorderActive: recorder.isActive, onPlay: onPlay)
    }
  }

  private func start() {
    let notebook = document.wrappedValue.package.notebook
    Task {
      await recorder.start(
        notebookID: notebook.id, package: fileURL, title: RecordingTitle.new())
    }
  }
}

/// What the document view adds for recordings: the pill while one runs, the one-time line about others,
/// and the question what to do with recordings that never reached their notebook.
struct RecordingHost: ViewModifier {
  let recorder: RecordingController
  let document: Binding<NoteDocument>
  let fileURL: URL?
  @AppStorage(Preferences.recordingNoticeSeen) private var noticeSeen = false
  @State private var leftovers: [RecordingLeftover] = []
  @State private var askingToDelete = false

  func body(content: Content) -> some View {
    content
      .overlay(alignment: .bottom) {
        if recorder.isActive {
          RecordingPill(
            recorder: recorder, showsNotice: !noticeSeen,
            acknowledge: { noticeSeen = true }
          )
          .accessibilityElement(children: .contain)
          .accessibilityIdentifier("recordingPill")
          .padding(.bottom, 18)
          .transition(.move(edge: .bottom).combined(with: .opacity))
        }
      }
      .animation(.easeInOut(duration: 0.2), value: recorder.isActive)
      .onAppear {
        // Leaving the notebook does not stop the recording: it belongs to the session, which stops it
        // when the notebook is closed. The finished recording goes into the notebook it was made in.
        recorder.onFinished = { recording in
          RecordingEdit.update(document) { $0.append(recording) }
        }
      }
      .alert(
        tr("The recording could not be saved"),
        isPresented: Binding(
          get: { !recorder.isActive && recorder.failure != nil },
          set: { if !$0 { recorder.acknowledgeFailure() } })
      ) {
        if recorder.failure == .microphoneDenied {
          Button(tr("Open Settings")) {
            recorder.acknowledgeFailure()
            #if os(iOS)
              if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
              }
            #endif
          }
        }
        Button(tr("OK"), role: .cancel) { recorder.acknowledgeFailure() }
      } message: {
        Text(recorder.failure?.message ?? "")
      }
      .task(id: document.wrappedValue.package.notebook.id) { await findLeftovers() }
      .alert(
        tr("Recordings were not saved into this notebook"),
        isPresented: Binding(get: { !leftovers.isEmpty }, set: { if !$0 { leftovers = [] } })
      ) {
        Button(tr("Keep them")) { Task { await keepLeftovers() } }
        Button(tr("Delete them"), role: .destructive) { askingToDelete = true }
        Button(tr("Not now"), role: .cancel) { leftovers = [] }
      } message: {
        Text(
          "\(leftovers.count) recordings were made while the app stopped or the iPad ran out of battery. Keep them in this notebook?"
        )
      }
      .alert(tr("Delete the recordings?"), isPresented: $askingToDelete) {
        Button(tr("Delete"), role: .destructive) { deleteLeftovers() }
        Button(tr("Cancel"), role: .cancel) {}
      } message: {
        Text("They cannot be recovered after this.")
      }
  }

  private func findLeftovers() async {
    guard let fileURL else { return }
    let notebook = document.wrappedValue.package.notebook
    let journals = recorder.leftovers(for: notebook.id)
    let listed = notebook.recordings ?? []
    let unlisted = await Task.detached(priority: .utility) {
      RecordingFiles.unlisted(in: fileURL, known: listed)
    }.value
    leftovers = journals.map { RecordingLeftover.journal($0) } + unlisted.map { .file($0) }
  }

  private func keepLeftovers() async {
    guard let fileURL else { return }
    var kept: [Recording] = []
    for item in leftovers {
      switch item {
      case .journal(let journal):
        if let recording = await recorder.keep(journal, in: fileURL) { kept.append(recording) }
      case .file(let name):
        let duration = await RecordingFileActions.duration(of: name, in: fileURL) ?? 0
        kept.append(
          Recording(
            title: RecordingTitle.new(at: Date()), fileName: name, startedAt: Date(),
            duration: duration))
      }
    }
    leftovers = []
    guard !kept.isEmpty else { return }
    RecordingEdit.update(document) { $0.append(contentsOf: kept) }
  }

  private func deleteLeftovers() {
    for item in leftovers {
      switch item {
      case .journal(let journal):
        recorder.discard(journal)
      case .file(let name):
        if let fileURL { try? RecordingFiles.delete(name, in: fileURL) }
      }
    }
    leftovers = []
  }
}

enum RecordingLeftover: Equatable {
  case journal(RecordingJournal)
  case file(String)
}

/// The small pill that floats over the page while a recording runs: time, level, pause and stop.
struct RecordingPill: View {
  let recorder: RecordingController
  let showsNotice: Bool
  let acknowledge: () -> Void

  var body: some View {
    VStack(spacing: 8) {
      if showsNotice {
        HStack(spacing: 10) {
          Text("Others may have to agree before they are recorded.")
            .font(.theme(13))
            .fixedSize(horizontal: false, vertical: true)
          Button(tr("OK"), action: acknowledge)
            .font(.theme(13, .semibold)).frame(minHeight: 44)
            .contentShape(Rectangle())
            .accessibilityIdentifier("recordingNoticeOK")
        }
        .padding(.horizontal, 14)
        .accessibilityElement(children: .combine)
      }
      HStack(spacing: 6) {
        Circle().fill(Color.red).frame(width: 9, height: 9)
          .opacity(recorder.state == .paused ? 0.35 : 1)
        Text(Self.clock(recorder.elapsed))
          .font(.theme(15, .medium)).monospacedDigit()
          .accessibilityIdentifier("recordingElapsed")
        LevelMeter(level: recorder.state == .recording ? recorder.level : 0)
          .frame(width: 34, height: 20)
          .padding(.horizontal, 4)
        Button {
          if recorder.state == .recording { recorder.pause() } else { recorder.resume() }
        } label: {
          Symbol(recorder.state == .recording ? "pause.fill" : "play.fill")
            .font(.theme(16)).hitTarget(width: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(recorder.state == .recording ? tr("Pause recording") : tr("Resume recording"))
        .accessibilityIdentifier("recordingPause")
        Button {
          Task { await recorder.stop() }
        } label: {
          Symbol("stop.fill").font(.theme(16)).foregroundStyle(Color.red).hitTarget(width: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tr("Stop recording"))
        .accessibilityIdentifier("recordingStop")
      }
      if let failure = recorder.failure {
        Text(failure.message)
          .font(.theme(12))
          .foregroundStyle(Color.theme(.textSecondary))
          .multilineTextAlignment(.center)
          .padding(.horizontal, 14)
      }
    }
    .foregroundStyle(Color.theme(.quickBarText))
    .padding(.vertical, 6).padding(.horizontal, 8)
    .background(Color.theme(.quickBar), in: RoundedRectangle(cornerRadius: .corner(22)))
    .overlay(RoundedRectangle(cornerRadius: .corner(22)).stroke(Color.theme(.quickBarOutline)))
    .padding(.horizontal, 16)
    .accessibilityElement(children: .contain)
  }

  static func clock(_ seconds: Double) -> String {
    let total = Int(seconds.rounded(.down))
    let hours = total / 3600
    let minutes = (total % 3600) / 60
    let secs = total % 60
    if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, secs) }
    return String(format: "%02d:%02d", minutes, secs)
  }
}

/// Five bars that follow the loudness; quiet shows as a row of dots.
struct LevelMeter: View {
  let level: Float

  var body: some View {
    HStack(alignment: .center, spacing: 2) {
      ForEach(0..<5, id: \.self) { index in
        let threshold = Float(index + 1) / 5.5
        Capsule()
          .fill(level >= threshold ? Color.theme(.accent) : Color.theme(.textTertiary))
          .frame(width: 3, height: CGFloat(6 + index * 3))
      }
    }
    .accessibilityHidden(true)
  }
}

/// The list of the notebook's recordings: play (the controls open at the bottom), rename, share, delete.
struct RecordingsSheet: View {
  let document: Binding<NoteDocument>
  let fileURL: URL?
  // While a recording runs, the notebook's recordings cannot be played (the session is in use).
  let recorderActive: Bool
  let onPlay: (Recording) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var renaming: Recording?
  @State private var renameText = ""
  @State private var deleting: Recording?
  @State private var sharing: ShareFile?

  private var recordings: [Recording] { document.wrappedValue.package.notebook.recordings ?? [] }

  var body: some View {
    NavigationStack {
      Group {
        if recordings.isEmpty {
          ContentUnavailableView(
            tr("No recordings yet"), systemImage: "mic",
            description: Text("Tap the microphone in the top bar to record while you write."))
        } else {
          List {
            ForEach(recordings) { recording in
              row(recording)
            }
          }
        }
      }
      .navigationTitle(tr("Recordings"))
      #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button(tr("Done")) { dismiss() }
            .accessibilityIdentifier("recordingsDone")
        }
      }
      .alert(tr("Rename recording"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
        TextField(tr("Title"), text: $renameText)
        Button(tr("Save")) { commitRename() }
        Button(tr("Cancel"), role: .cancel) { renaming = nil }
      }
      .confirmationDialog(
        tr("Delete this recording?"),
        isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
        titleVisibility: .visible
      ) {
        Button(tr("Delete recording"), role: .destructive) { commitDelete() }
      } message: {
        Text("The audio is removed from this notebook. It cannot be undone.")
      }
      .sheet(item: $sharing) { file in
        ActivityView(items: [file.url])
      }
    }
    .themedSheet()
  }

  @ViewBuilder
  private func row(_ recording: Recording) -> some View {
    let missing = fileURL.map { !RecordingFiles.exists(recording.fileName, in: $0) } ?? true
    HStack(spacing: 12) {
      Button {
        onPlay(recording)
        dismiss()
      } label: {
        HStack(spacing: 12) {
          Symbol("play.circle.fill")
            .font(.theme(28)).foregroundStyle(Color.theme(.accent))
          VStack(alignment: .leading, spacing: 3) {
            Text(recording.title).font(.theme(15, .medium)).lineLimit(1)
            Text(Self.detail(recording, missing: missing))
              .font(.theme(12)).foregroundStyle(missing ? Color.theme(.danger) : Color.theme(.textSecondary))
          }
          Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(missing || recorderActive)
      .accessibilityIdentifier("recordingRow")
      Menu {
        Button(tr("Rename")) {
          renameText = recording.title
          renaming = recording
        }
        if !ManagedSettings.shared.exportDisabled, !missing {
          Button(tr("Share audio")) { share(recording) }
        }
        Button(tr("Delete"), role: .destructive) { deleting = recording }
      } label: {
        Symbol("ellipsis.circle").font(.theme(19)).hitTarget(width: 44)
      }
      .accessibilityLabel(tr("More"))
    }
    .frame(minHeight: 44)
    .swipeActions {
      Button(tr("Delete"), role: .destructive) { deleting = recording }
    }
  }

  private static func detail(_ recording: Recording, missing: Bool) -> String {
    if missing { return tr("The audio is missing from this notebook.") }
    let length = PlaybackControls.clock(recording.duration)
    let date = recording.startedAt.formatted(date: .abbreviated, time: .shortened)
    // The title of a recording nobody renamed is its date already.
    return recording.title.contains(date) ? length : "\(date) · \(length)"
  }

  private func commitRename() {
    guard let renaming else { return }
    let title = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
    self.renaming = nil
    guard !title.isEmpty else { return }
    RecordingEdit.update(document) { list in
      if let index = list.firstIndex(where: { $0.id == renaming.id }) { list[index].title = title }
    }
  }

  private func commitDelete() {
    guard let deleting else { return }
    self.deleting = nil
    RecordingEdit.update(document) { $0.removeAll { $0.id == deleting.id } }
    if let fileURL {
      let name = deleting.fileName
      Task.detached(priority: .utility) { try? RecordingFiles.delete(name, in: fileURL) }
    }
  }

  private func share(_ recording: Recording) {
    guard let fileURL else { return }
    Task {
      if let url = try? await RecordingFileActions.shareCopy(of: recording, in: fileURL) {
        sharing = ShareFile(url: url)
      }
    }
  }
}

struct ShareFile: Identifiable {
  let url: URL
  var id: URL { url }
}

/// Play and pause, scrubbing, 10 second jumps and the speed. It sits at the bottom of the list.
struct PlaybackControls: View {
  let player: RecordingPlayer
  let title: String?

  var body: some View {
    VStack(spacing: 6) {
      if let title { Text(title).font(.theme(13, .medium)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading) }
      if player.failed {
        Text("This recording cannot be played.").font(.theme(12)).foregroundStyle(Color.theme(.danger))
      } else {
        Slider(
          value: Binding(get: { player.position }, set: { player.seek(to: $0) }),
          in: 0...max(player.duration, 0.1)
        )
        .accessibilityLabel(tr("Position"))
        .accessibilityValue(Self.clock(player.position))
        .accessibilityIdentifier("playbackSlider")
        HStack(spacing: 28) {
          Text(Self.clock(player.position)).font(.theme(12)).monospacedDigit()
          Button { player.skip(by: -10) } label: {
            Symbol("gobackward.10").font(.theme(22)).hitTarget(width: 44)
          }
          .accessibilityLabel(tr("Back 10 seconds"))
          .accessibilityIdentifier("playbackBack")
          Button { player.togglePlaying() } label: {
            Symbol(player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
              .font(.theme(44)).hitTarget(width: 56)
          }
          .accessibilityLabel(player.isPlaying ? tr("Pause") : tr("Play"))
          .accessibilityIdentifier("playbackPlay")
          Button { player.skip(by: 10) } label: {
            Symbol("goforward.10").font(.theme(22)).hitTarget(width: 44)
          }
          .accessibilityLabel(tr("Forward 10 seconds"))
          .accessibilityIdentifier("playbackForward")
          Text(Self.clock(player.duration)).font(.theme(12)).monospacedDigit()
          Menu {
            ForEach(RecordingPlayer.speeds, id: \.self) { speed in
              Button(Self.speedLabel(speed)) { player.setSpeed(speed) }
            }
          } label: {
            Text(Self.speedLabel(player.speed)).font(.theme(13, .semibold)).frame(minWidth: 44, minHeight: 44)
          }
          .accessibilityLabel(tr("Speed"))
          .accessibilityValue(Self.speedLabel(player.speed))
          .accessibilityIdentifier("playbackSpeed")
        }
      }
    }
    .buttonStyle(.plain)

  }

  static func clock(_ seconds: Double) -> String { RecordingPill.clock(seconds) }

  static func speedLabel(_ speed: Float) -> String {
    let text = speed.formatted(.number.precision(.fractionLength(0...2)))
    return "\(text)×"
  }
}

// The system share sheet. macOS keeps the sheet only where UIKit exists; the Mac build is Catalyst.
struct ActivityView: View {
  let items: [URL]
  var body: some View {
    #if os(iOS)
      ActivityControllerRepresentable(items: items)
    #else
      ShareLink(items: items) { Text("Share audio") }
    #endif
  }
}

#if os(iOS)
  import UIKit

  private struct ActivityControllerRepresentable: UIViewControllerRepresentable {
    let items: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController {
      UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
  }
#endif
