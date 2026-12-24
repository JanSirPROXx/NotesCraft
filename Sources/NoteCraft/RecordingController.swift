@preconcurrency import AVFoundation
import Foundation
import NoteCraftCore
import Observation

// Writes the buffers of one recording into an ADTS AAC file in the app's container. Every frame of an
// ADTS stream carries its own header, so a recording that never reached `finish` (a crash, a flat battery)
// still opens with the audio written so far. A CAF or M4A file keeps its index until it is closed and reads
// as empty without it, which is why those are not used here.
final class RecordingWriter: @unchecked Sendable {
  static let rate = 44_100.0
  let url: URL
  private let queue = DispatchQueue(label: "app.notecraft.recording-writer", qos: .userInitiated)
  private let output = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
  private let lock = NSLock()
  // Guarded by `lock`: what the controller reads on the main actor, ten times a second.
  private var frames: AVAudioFramePosition = 0
  private var levelValue: Float = 0
  private var failed = false
  // Only touched on `queue`.
  private var file: AVAudioFile?
  private var converter: AVAudioConverter?
  private var converterSource: AVAudioFormat?

  init(url: URL) throws {
    self.url = url
    file = try AVAudioFile(
      forWriting: url,
      settings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: Self.rate,
        AVNumberOfChannelsKey: 1,
        AVEncoderBitRateKey: 48_000,
      ],
      commonFormat: .pcmFormatFloat32, interleaved: false)
  }

  /// Seconds of audio written so far. Marks take this value, so they line up with the file.
  var seconds: Double {
    lock.withLock { Double(frames) / Self.rate }
  }

  /// The loudness of the last buffer, 0 to 1, for the level meter.
  var level: Float { lock.withLock { levelValue } }

  var hasFailed: Bool { lock.withLock { failed } }

  func append(_ buffer: AVAudioPCMBuffer) {
    let handed = HandedBuffer(buffer: buffer)
    queue.async { self.write(handed.buffer) }
  }

  /// Writes what is still queued, closes the file and returns the length in seconds.
  func finish() async -> Double {
    await withCheckedContinuation { continuation in
      queue.async {
        if let converter = self.converter { self.drain(converter) }
        self.file = nil
        continuation.resume(returning: self.seconds)
      }
    }
  }

  private func write(_ buffer: AVAudioPCMBuffer) {
    guard let file, !hasFailed else { return }
    let source = buffer.format
    if converterSource != source {
      // The old converter still holds the end of the previous input: write it out before it goes.
      if let converter { drain(converter) }
      converterSource = source
      converter = source == output ? nil : AVAudioConverter(from: source, to: output)
    }
    var pcm: AVAudioPCMBuffer? = buffer
    if let converter {
      let capacity = AVAudioFrameCount(Double(buffer.frameLength) * output.sampleRate / source.sampleRate) + 64
      guard let converted = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return }
      let supply = SupplyOnce(buffer: buffer)
      var error: NSError?
      let status = converter.convert(to: converted, error: &error) { _, outStatus in
        guard let next = supply.next() else {
          outStatus.pointee = .noDataNow
          return nil
        }
        outStatus.pointee = .haveData
        return next
      }
      guard status != .error, error == nil else {
        lock.withLock { failed = true }
        return
      }
      pcm = converted
    }
    guard let pcm, pcm.frameLength > 0 else { return }
    do {
      try file.write(from: pcm)
    } catch {
      lock.withLock { failed = true }
      return
    }
    let level = Self.loudness(pcm)
    lock.withLock {
      frames += AVAudioFramePosition(pcm.frameLength)
      levelValue = level
    }
  }

  // Ends the converter's stream: what it still holds (its resampling tail) is written, not dropped.
  private func drain(_ converter: AVAudioConverter) {
    guard let file else { return }
    while let out = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: 4_096) {
      var error: NSError?
      let status = converter.convert(to: out, error: &error) { _, outStatus in
        outStatus.pointee = .endOfStream
        return nil
      }
      guard status != .error, error == nil, out.frameLength > 0 else { break }
      do {
        try file.write(from: out)
      } catch {
        lock.withLock { failed = true }
        break
      }
      lock.withLock { frames += AVAudioFramePosition(out.frameLength) }
    }
  }

  private static func loudness(_ buffer: AVAudioPCMBuffer) -> Float {
    guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
    var sum: Float = 0
    for index in 0..<Int(buffer.frameLength) { sum += samples[index] * samples[index] }
    let rms = (sum / Float(buffer.frameLength)).squareRoot()
    // Speech sits around -30 to -10 dB: scale that range onto the meter.
    let decibels = 20 * log10(max(rms, 1e-6))
    return min(1, max(0, (decibels + 60) / 50))
  }
}

// A buffer handed from the audio thread to the writer's queue. The engine does not reuse it before the
// copy made by the source has been written, so the hand-over is safe.
private struct HandedBuffer: @unchecked Sendable {
  let buffer: AVAudioPCMBuffer
}

// Gives the converter its one buffer per call, from the writer's queue only.
private final class SupplyOnce: @unchecked Sendable {
  private var buffer: AVAudioPCMBuffer?
  init(buffer: AVAudioPCMBuffer) { self.buffer = buffer }
  func next() -> AVAudioPCMBuffer? {
    defer { buffer = nil }
    return buffer
  }
}

/// The one recording the app runs, across windows: a second one cannot start, and the leftovers of the
/// running one are not offered as interrupted ones.
@MainActor
final class RecordingRegistry {
  static let shared = RecordingRegistry()
  private(set) weak var active: RecordingController?

  func claim(_ controller: RecordingController) -> Bool {
    if let active, active !== controller { return false }
    active = controller
    return true
  }

  func release(_ controller: RecordingController) {
    if active === controller { active = nil }
  }
}

/// Owns the recording of one open notebook, from the first tap on the microphone to the audio being in
/// the notebook's package. It lives in the document's session, so leaving the notebook (a tab, the
/// library) does not end it, and it is the only place that touches the microphone and the journal.
@MainActor @Observable final class RecordingController {
  enum State: Equatable, Sendable {
    case idle
    case recording
    case paused
    /// The microphone is off and the file is being closed: no more marks, no pause, no second stop.
    case finishing
  }

  private(set) var state: State = .idle
  /// Seconds of audio in the current recording, as the file holds them. Ticks ten times a second: only
  /// the pill and the level meter read it.
  private(set) var elapsed: Double = 0
  /// Loudness 0 to 1, updated ten times a second while recording.
  private(set) var level: Float = 0
  /// Why a recording stopped or could not start; shown as an alert while idle, in the pill while active.
  private(set) var failure: RecordingFailure?
  /// The notebook the running recording belongs to (`Notebook.id`).
  private(set) var notebookID: UUID?
  var isActive: Bool { state != .idle }

  /// Called on the main actor with the finished recording, once its audio is in the notebook's package.
  @ObservationIgnored var onFinished: (@MainActor (Recording) -> Void)?
  @ObservationIgnored private let makeSource: @MainActor () -> any RecordingSource
  // Where the notebook is now (asked at the end, so a rename or move during the recording is followed).
  // The app's one recording across windows (`.shared`); a test gives its own.
  @ObservationIgnored let registry: RecordingRegistry
  @ObservationIgnored var currentPackage: @MainActor () -> URL? = { nil }
  // Makes sure there is a package before the first recording: a PDF may not have one yet.
  @ObservationIgnored var preparePackage: @MainActor () async -> Void = {}
  @ObservationIgnored private let journalDirectory: URL
  @ObservationIgnored private var source: (any RecordingSource)?
  @ObservationIgnored private var writer: RecordingWriter?
  @ObservationIgnored private var recording: Recording?
  // The strokes that already have a mark, so a stroke is marked once.
  @ObservationIgnored private var marked: Set<UUID> = []
  @ObservationIgnored private var journaledMarks = 0
  @ObservationIgnored private var lastJournal = Date.distantPast
  @ObservationIgnored private var ticker: Task<Void, Never>?
  @ObservationIgnored private var interruption: NSObjectProtocol?
  // Journals are encoded and written here, never on the main actor.
  @ObservationIgnored private let journalQueue = DispatchQueue(
    label: "app.notecraft.recording-journal", qos: .utility)

  init(
    journalDirectory: URL = RecordingController.defaultJournalDirectory,
    registry: RecordingRegistry = .shared,
    makeSource: @escaping @MainActor () -> any RecordingSource = { makeRecordingSource() }
  ) {
    self.journalDirectory = journalDirectory
    self.registry = registry
    self.makeSource = makeSource
  }

  /// `Application Support/Recordings`: journals and audio of recordings that are not in a notebook yet.
  static var defaultJournalDirectory: URL {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    return base.appendingPathComponent("Recordings", isDirectory: true)
  }

  /// The id of the recording that is running or paused in this controller.
  var recordingID: UUID? { recording?.id }

  /// Starts a recording in the notebook at `package`. Asks for the microphone the first time.
  func start(notebookID: UUID, package: URL?, title: String) async {
    guard state == .idle else { return }
    failure = nil
    guard !ManagedSettings.shared.recordingDisabled else {
      failure = .disabled
      return
    }
    guard let package else {
      failure = .noNotebook
      return
    }
    guard registry.active == nil else {
      failure = .anotherRecording
      return
    }
    guard await AudioSessionControl.microphoneAllowed() else {
      failure = .microphoneDenied
      return
    }
    await preparePackage()
    // A second tap while the first was still being asked.
    guard state == .idle else { return }
    // Asked for the microphone while another window started one: that one wins.
    guard registry.claim(self) else {
      failure = .anotherRecording
      return
    }
    let id = UUID()
    let audio = RecordingJournal.audioURL(for: id, in: journalDirectory)
    do {
      try FileManager.default.createDirectory(at: journalDirectory, withIntermediateDirectories: true)
      let writer = try RecordingWriter(url: audio)
      let source = makeSource()
      source.onStopped = { [weak self] failure in self?.stopByItself(failure) }
      try source.start { [writer] buffer in writer.append(buffer) }
      self.writer = writer
      self.source = source
      self.notebookID = notebookID
      recording = Recording(
        id: id, title: title, fileName: RecordingFiles.fileName(for: id), startedAt: Date(),
        duration: 0)
      marked = []
      journaledMarks = 0
      state = .recording
      observeInterruptions()
      journal(force: true)
      startTicker()
    } catch {
      failure = error as? RecordingFailure ?? .noInput
      abandon()
      RecordingJournal.remove(id, in: journalDirectory)
    }
  }

  func pause() {
    guard state == .recording else { return }
    source?.stop()
    state = .paused
    journal(force: true)
  }

  func resume() {
    guard state == .paused, let source, let writer else { return }
    do {
      try source.start { [writer] buffer in writer.append(buffer) }
      failure = nil
      state = .recording
    } catch {
      failure = .noInput
    }
  }

  /// Notes that these strokes were written now. A stroke keeps the first moment it was noted. Cheap per
  /// stroke: an append, and a set lookup.
  func noteStrokes(_ ids: [UUID]) {
    guard state == .recording || state == .paused, let writer, recording != nil else { return }
    let seconds = writer.seconds
    for id in ids where !marked.contains(id) {
      marked.insert(id)
      recording?.append(stroke: id, at: seconds)
    }
  }

  /// Writing of this recording that the eraser cut: the pieces keep the moment it was written.
  func noteCut(_ cut: StrokePieces) {
    guard state == .recording || state == .paused, !cut.isEmpty else { return }
    if let pieces = recording?.carryMarks(cut) { marked.formUnion(pieces) }
  }

  /// Recordings that the open notebook lists and its file does not yet. Their journals stay until the save that
  /// writes them: if the app ends before it, they are offered again, with their title and every moment.
  @ObservationIgnored private(set) var awaitingSave: Set<UUID> = []

  /// False while the package beside a PDF belongs to an earlier version of it.
  @ObservationIgnored var offersLeftovers = true

  /// The notebook lists these now.
  func listed(_ recordings: [Recording]) { awaitingSave.formUnion(recordings.map(\.id)) }

  /// A save that began with `ids` waiting for it has succeeded.
  func saved(_ ids: Set<UUID>) {
    for id in ids { RecordingJournal.remove(id, in: journalDirectory) }
    awaitingSave.subtract(ids)
  }

  /// Ends the recording and moves its audio into the notebook. The audio stays in the journal
  /// directory until it is in the package, so a failure here loses nothing.
  func stop() async {
    guard state == .recording || state == .paused, let writer, var finished = recording,
      let source, let notebookID
    else { return }
    state = .finishing
    source.stop()
    self.source = nil
    ticker?.cancel()
    ticker = nil
    finished.duration = await writer.finish()
    let audio = RecordingJournal.audioURL(for: finished.id, in: journalDirectory)
    // The journal is written before the audio moves, so a crash in between keeps both.
    journal(force: true, snapshot: RecordingJournal(notebookID: notebookID, recording: finished), wait: true)
    // Where the notebook is at this moment: it may have been renamed or moved while recording. Without
    // it the recording stays in the journal and is offered again when the notebook opens.
    let package = currentPackage()
    teardown()
    if writer.hasFailed { failure = .couldNotWrite }
    guard let package else {
      failure = .couldNotSave
      return
    }
    do {
      try await Self.attach(audio, as: finished.fileName, to: package)
      // The journal stays until the notebook is saved with the recording in it (`awaitingSave`), and when
      // nothing takes the recording.
      if let onFinished {
        onFinished(finished)
        listed([finished])
      }
    } catch {
      failure = .couldNotSave
    }
  }

  /// Ends the recording without a notebook to put it in (the document is gone). Its journal and audio
  /// stay where they are and are offered when the notebook opens again.
  func suspendKeepingJournal() async {
    guard state == .recording || state == .paused, let writer, let source, let notebookID,
      var finished = recording
    else { return }
    state = .finishing
    source.stop()
    self.source = nil
    ticker?.cancel()
    finished.duration = await writer.finish()
    journal(force: true, snapshot: RecordingJournal(notebookID: notebookID, recording: finished), wait: true)
    teardown()
  }

  /// A recording that did not reach its notebook (a crash, a flat battery, a failed save), except the
  /// one this app is running in any window. Offered when the notebook is opened. A journal whose recording the
  /// notebook lists already is done with: the app ended right after the save.
  func leftovers(for notebook: Notebook) -> [RecordingJournal] {
    let running = registry.active?.recordingID
    let known = Set((notebook.recordings ?? []).map(\.id))
    return RecordingJournal.pending(in: journalDirectory).filter { journal in
      guard journal.notebookID == notebook.id, journal.recording.id != running else { return false }
      guard known.contains(journal.recording.id) else { return true }
      if !awaitingSave.contains(journal.recording.id) { journal.remove(in: journalDirectory) }
      return false
    }
  }

  /// Puts a leftover recording into the notebook at `package`. The length comes from the file, which
  /// is readable up to the last packet written.
  func keep(_ journal: RecordingJournal, in package: URL) async -> Recording? {
    var recording = journal.recording
    // The app ended after the sound was in the notebook and before the notebook was saved.
    let waiting = RecordingJournal.audioURL(for: journal.recording.id, in: journalDirectory)
    let there = !FileManager.default.fileExists(atPath: waiting.path)
      && RecordingFiles.exists(recording.fileName, in: package)
    let audio = there ? RecordingFiles.file(recording.fileName, in: package) : waiting
    // A file the crash left without its header reads as empty: the journal's length then stands.
    if let file = try? AVAudioFile(forReading: audio), file.length > 0 {
      recording.duration = Double(file.length) / file.processingFormat.sampleRate
    }
    guard !there else { return recording }
    do {
      try await Self.attach(audio, as: recording.fileName, to: package)
    } catch {
      failure = .couldNotSave
      return nil
    }
    return recording
  }

  func discard(_ journal: RecordingJournal, in package: URL?) {
    journal.remove(in: journalDirectory)
    // The sound of a recording that was cut off late is in the notebook already.
    if let package { try? RecordingFiles.delete(journal.recording.fileName, in: package) }
  }

  /// Clears the failure shown in the alert.
  func acknowledgeFailure() {
    failure = nil
  }

  private func interrupted() {
    guard state == .recording else { return }
    pause()
    failure = .interrupted
  }

  private func stopByItself(_ failure: RecordingFailure) {
    guard state == .recording else { return }
    source?.stop()
    state = .paused
    self.failure = failure
    journal(force: true)
  }

  private func abandon() {
    source?.stop()
    source = nil
    writer = nil
    recording = nil
    notebookID = nil
    state = .idle
    teardown()
  }

  // Everything a running recording holds is given back: the microphone, the session, the observer and
  // the claim on the app's one recording.
  private func teardown() {
    if let interruption { NotificationCenter.default.removeObserver(interruption) }
    interruption = nil
    registry.release(self)
    writer = nil
    recording = nil
    notebookID = nil
    state = .idle
    elapsed = 0
    level = 0
    AudioSessionControl.deactivate()
  }

  private func observeInterruptions() {
    if let interruption { NotificationCenter.default.removeObserver(interruption) }
    interruption = AudioSessionControl.observeInterruptions { [weak self] in self?.interrupted() }
  }

  private func startTicker() {
    ticker?.cancel()
    ticker = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(100))
        guard let self else { return }
        self.tick()
      }
    }
  }

  // Only the pill reads `elapsed` and `level`; nothing else in the workspace depends on them.
  private func tick() {
    guard let writer else { return }
    elapsed = writer.seconds
    level = state == .recording ? writer.level : 0
    if writer.hasFailed, state == .recording {
      stopByItself(.couldNotWrite)
      return
    }
    // Marks reach the journal every few seconds, so a crash keeps them.
    if let recording, recording.marks.count != journaledMarks,
      Date().timeIntervalSince(lastJournal) > 3
    {
      journal(force: false)
    }
  }

  // Writes the journal off the main actor. A throttled write skips when it was done a moment ago;
  // `wait` is for the end of a recording, when the journal must be on disk before the audio moves.
  private func journal(force: Bool, snapshot: RecordingJournal? = nil, wait: Bool = false) {
    let value: RecordingJournal?
    if let snapshot {
      value = snapshot
    } else if let recording, let notebookID {
      value = RecordingJournal(notebookID: notebookID, recording: recording)
    } else {
      value = nil
    }
    guard let value else { return }
    if !force, Date().timeIntervalSince(lastJournal) <= 3 { return }
    lastJournal = Date()
    journaledMarks = value.recording.marks.count
    let directory = journalDirectory
    if wait {
      journalQueue.sync { try? value.write(in: directory) }
    } else {
      journalQueue.async { try? value.write(in: directory) }
    }
  }

  // Moves the audio into the package off the main actor: coordinated file work can wait on iCloud.
  private static func attach(_ audio: URL, as name: String, to package: URL) async throws {
    try await Task.detached(priority: .utility) {
      try RecordingFiles.attach(audio, named: name, to: package)
    }.value
  }
}
