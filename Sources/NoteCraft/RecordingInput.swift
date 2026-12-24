import AVFoundation
import Foundation

// Where recorded sound comes from. The microphone is the only real source. The simulator and the UI
// tests get a generated tone instead: a simulator's "microphone" is this Mac's, and a test must never
// record a room.
@MainActor
protocol RecordingSource: AnyObject {
  /// Starts delivering buffers. `deliver` is called on an audio thread; a buffer is only valid during
  /// the call, so the receiver copies what it keeps (the microphone source hands out copies already).
  func start(deliver: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws
  func stop()
  /// Called on the main actor when the source stops by itself (the route changed, the engine stopped).
  var onStopped: (@MainActor (RecordingFailure) -> Void)? { get set }
}

enum RecordingFailure: Error, Equatable, Sendable {
  case noInput
  case interrupted
  case inputChanged
  case microphoneDenied
  case couldNotWrite
  case disabled
  case noNotebook
  case couldNotSave
  case anotherRecording

  var message: String {
    switch self {
    case .anotherRecording: tr("A recording is already running in another window. Stop it first.")
    case .disabled: tr("Recording is turned off by your organization.")
    case .noNotebook: tr("Save the notebook before recording in it.")
    case .couldNotSave:
      tr("The recording could not be added to the notebook. It is kept and offered again the next time you open it.")
    case .noInput: tr("No microphone is available.")
    case .interrupted: tr("The recording was interrupted. It is paused and kept.")
    case .inputChanged: tr("The audio input changed. The recording is paused and kept.")
    case .microphoneDenied: tr("NotesCraft needs the microphone to record. Allow it in Settings.")
    case .couldNotWrite: tr("The recording could not be written. The audio so far is kept.")
    }
  }
}

/// The microphone through AVAudioEngine. Buffers are copied before they leave the engine's thread.
@MainActor
final class MicrophoneSource: RecordingSource {
  var onStopped: (@MainActor (RecordingFailure) -> Void)?
  private var engine: AVAudioEngine?
  private var observer: NSObjectProtocol?

  func start(deliver: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws {
    stop()
    try AudioSessionControl.activateRecording()
    let engine = AVAudioEngine()
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else { throw RecordingFailure.noInput }
    Self.installTap(on: input, format: format, deliver: deliver)
    engine.prepare()
    try engine.start()
    self.engine = engine
    // A route change (headphones pulled out, a Bluetooth headset connected) stops the engine. The
    // recording pauses, keeps what it has, and the person resumes it.
    observer = NotificationCenter.default.addObserver(
      forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.stopByItself(.inputChanged) }
    }
  }

  func stop() {
    if let observer { NotificationCenter.default.removeObserver(observer) }
    observer = nil
    guard let engine else { return }
    engine.inputNode.removeTap(onBus: 0)
    engine.stop()
    self.engine = nil
  }

  private func stopByItself(_ failure: RecordingFailure) {
    stop()
    onStopped?(failure)
  }

  // Built outside the main actor and with an explicitly @Sendable block: the engine calls it on its own
  // thread, and a closure formed in a main-actor method would be isolated to the main actor there.
  nonisolated static func installTap(
    on input: AVAudioInputNode, format: AVAudioFormat,
    deliver: @escaping @Sendable (AVAudioPCMBuffer) -> Void
  ) {
    let block: @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void = { buffer, _ in
      if let copy = MicrophoneSource.copy(buffer) { deliver(copy) }
    }
    input.installTap(onBus: 0, bufferSize: 4096, format: format, block: block)
  }

  nonisolated static func copy(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
    guard let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength)
    else { return nil }
    copy.frameLength = buffer.frameLength
    guard let source = buffer.floatChannelData, let target = copy.floatChannelData else { return nil }
    for channel in 0..<Int(buffer.format.channelCount) {
      target[channel].update(from: source[channel], count: Int(buffer.frameLength))
    }
    return copy
  }
}

// The tone's position. Only the timer's queue touches it.
private final class ToneState: @unchecked Sendable {
  var phase = 0.0
  var sample = 0
}

/// A quiet, steady tone with a soft pulse, generated in real time. Used on the simulator and in the
/// UI tests (`--ui-test-audio`), so no sound from a real room is ever recorded there.
@MainActor
final class SyntheticSource: RecordingSource {
  var onStopped: (@MainActor (RecordingFailure) -> Void)?
  private var timer: DispatchSourceTimer?
  private let queue = DispatchQueue(label: "app.notecraft.synthetic-audio", qos: .userInitiated)

  func start(deliver: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws {
    stop()
    guard let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1) else {
      throw RecordingFailure.noInput
    }
    let timer = Self.makeTimer(format: format, queue: queue, deliver: deliver)
    timer.resume()
    self.timer = timer
  }

  // Built outside the main actor: the timer's handler runs on `queue`, and an isolated closure would
  // trap there.
  nonisolated static func makeTimer(
    format: AVAudioFormat, queue: DispatchQueue,
    deliver: @escaping @Sendable (AVAudioPCMBuffer) -> Void
  ) -> DispatchSourceTimer {
    let chunk: AVAudioFrameCount = 4_800  // 100 ms
    let tone = ToneState()
    let timer = DispatchSource.makeTimerSource(queue: queue)
    timer.schedule(deadline: .now(), repeating: .milliseconds(100))
    timer.setEventHandler {
      guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk),
        let channel = buffer.floatChannelData?[0]
      else { return }
      buffer.frameLength = chunk
      for index in 0..<Int(chunk) {
        // One pulse every two seconds, a 330 Hz tone under it.
        let within = Double(tone.sample % 96_000) / 48_000
        let envelope = within < 0.2 ? sin(within / 0.2 * .pi) : 0
        channel[index] = Float(0.2 * envelope * sin(tone.phase))
        tone.phase += 2 * .pi * 330 / 48_000
        tone.sample += 1
      }
      deliver(buffer)
    }
    return timer
  }

  func stop() {
    timer?.cancel()
    timer = nil
  }
}

/// The source a recording uses in this build and launch.
@MainActor
func makeRecordingSource() -> any RecordingSource {
  #if targetEnvironment(simulator)
    return SyntheticSource()
  #else
    #if DEBUG
      if CommandLine.arguments.contains("--ui-test-audio") { return SyntheticSource() }
    #endif
    return MicrophoneSource()
  #endif
}
