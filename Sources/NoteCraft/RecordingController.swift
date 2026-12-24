@preconcurrency import AVFoundation
import Foundation
import NoteCraftCore
import Observation

// Writes the buffers of one recording into an ADTS AAC file in the app's container. Every frame of an
// ADTS stream carries its own header, so a recording that never reached `finish` (a crash, a flat battery)
// still opens with the audio written so far. A CAF or M4A file keeps its index until it is closed and reads
// as empty without it, which is why those are not used here.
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

/// Owns the recording of the open notebook: from the first tap on the microphone to the audio being
/// in the notebook's package. It is the only place that touches the microphone, the session and the
/// container's journal.
@MainActor @Observable final class RecordingController {
  enum State: Equatable, Sendable {
    case idle
    case recording
    case paused
  }

  private(set) var state: State = .idle
  /// Seconds of audio in the current recording, as the file holds them.
  private(set) var elapsed: Double = 0
  /// Loudness 0 to 1, updated ten times a second while recording.
  private(set) var level: Float = 0
  /// Why the recording stopped by itself or could not start; shown until the next action.
  private(set) var failure: RecordingFailure?
  /// Set when the notebook is in use by the controller; the notebook's stroke marks are kept here.
  private(set) var notebookID: UUID?
  var isActive: Bool { state != .idle }

  /// Called on the main actor with the finished recording, once its audio is in the notebook's package.
  @ObservationIgnored var onFinished: (@MainActor (Recording) -> Void)?
  @ObservationIgnored private let makeSource: @MainActor () -> any RecordingSource
  @ObservationIgnored private let journalDirectory: URL
  @ObservationIgnored private var source: (any RecordingSource)?
  @ObservationIgnored private var writer: RecordingWriter?
  @ObservationIgnored private var recording: Recording?
  @ObservationIgnored private var package: URL?
  @ObservationIgnored private var journaledMarks = 0
  @ObservationIgnored private var ticker: Task<Void, Never>?

  init(
    journalDirectory: URL = RecordingController.defaultJournalDirectory,
    makeSource: @escaping @MainActor () -> any RecordingSource = { makeRecordingSource() }
  ) {
    self.journalDirectory = journalDirectory
    self.makeSource = makeSource
    _ = AudioSessionControl.observeInterruptions { [weak self] in self?.interrupted() }
  }

  /// `Application Support/Recordings`: journals and audio of recordings that are not in a notebook yet.
  static var defaultJournalDirectory: URL {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    return base.appendingPathComponent("Recordings", isDirectory: true)
  }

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
    guard await AudioSessionControl.microphoneAllowed() else {
      failure = .microphoneDenied
      return
    }
    let id = UUID()
    let started = Date()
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
      self.package = package
      recording = Recording(
        id: id, title: title, fileName: RecordingFiles.fileName(for: id), startedAt: started,
        duration: 0)
      journaledMarks = 0
      state = .recording
      try journal()
      startTicker()
    } catch let error as RecordingFailure {
      failure = error
      abandon()
    } catch {
      failure = .noInput
      abandon()
    }
  }

  func pause() {
    guard state == .recording else { return }
    source?.stop()
    state = .paused
    try? journal()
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

  /// Notes that these strokes were written now. A stroke keeps the first moment it was noted.
  func noteStrokes(_ ids: [UUID]) {
    guard state != .idle, let writer, !ids.isEmpty else { return }
    recording?.mark(ids, at: writer.seconds)
  }

  /// Ends the recording and moves its audio into the notebook. The audio stays in the journal
  /// directory until it is in the package, so a failure here loses nothing.
  func stop() async {
    guard state != .idle, let writer, var finished = recording, let package, let source = self.source
    else { return }
    source.stop()
    self.source = nil
    ticker?.cancel()
    ticker = nil
    let seconds = await writer.finish()
    finished.duration = seconds
    self.writer = nil
    recording = nil
    state = .idle
    elapsed = 0
    level = 0
    let audio = RecordingJournal.audioURL(for: finished.id, in: journalDirectory)
    let journal = RecordingJournal(notebookID: notebookID ?? UUID(), recording: finished)
    try? journal.write(in: journalDirectory)
    notebookID = nil
    if writer.hasFailed { failure = .couldNotWrite }
    do {
      try await Self.attach(audio, as: finished.fileName, to: package)
      journal.remove(in: journalDirectory)
      onFinished?(finished)
    } catch {
      failure = .couldNotSave
    }
    deactivateSession()
  }

  /// A recording that did not reach its notebook (a crash, a flat battery, a failed save). Offered when
  /// the notebook is opened again.
  func leftovers(for notebookID: UUID) -> [RecordingJournal] {
    RecordingJournal.pending(in: journalDirectory).filter { $0.notebookID == notebookID }
  }

  /// Puts a leftover recording into the notebook at `package`. The length comes from the file, which
  /// is readable up to the last packet written.
  func keep(_ journal: RecordingJournal, in package: URL) async -> Recording? {
    let audio = RecordingJournal.audioURL(for: journal.recording.id, in: journalDirectory)
    var recording = journal.recording
    // A file the crash left without its header reads as empty: the journal's length then stands.
    if let file = try? AVAudioFile(forReading: audio), file.length > 0 {
      recording.duration = Double(file.length) / file.processingFormat.sampleRate
    }
    do {
      try await Self.attach(audio, as: recording.fileName, to: package)
    } catch {
      failure = .couldNotSave
      return nil
    }
    journal.remove(in: journalDirectory)
    return recording
  }

  func discard(_ journal: RecordingJournal) {
    journal.remove(in: journalDirectory)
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
    try? journal()
  }

  private func abandon() {
    source?.stop()
    source = nil
    writer = nil
    recording = nil
    notebookID = nil
    state = .idle
    deactivateSession()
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

  private func tick() {
    guard let writer else { return }
    elapsed = writer.seconds
    level = state == .recording ? writer.level : 0
    if writer.hasFailed, state == .recording {
      stopByItself(.couldNotWrite)
    }
    // Marks reach the journal every few strokes, so a crash keeps them.
    if let recording, recording.marks.count >= journaledMarks + 8 {
      try? journal()
    }
  }

  private func journal() throws {
    guard let recording, let notebookID else { return }
    try RecordingJournal(notebookID: notebookID, recording: recording).write(in: journalDirectory)
    journaledMarks = recording.marks.count
  }

  private func deactivateSession() {
    AudioSessionControl.deactivate()
  }

  // Moves the audio into the package off the main actor: coordinated file work can wait on iCloud.
  private static func attach(_ audio: URL, as name: String, to package: URL) async throws {
    try await Task.detached(priority: .utility) {
      try RecordingFiles.attach(audio, named: name, to: package)
    }.value
  }
}
