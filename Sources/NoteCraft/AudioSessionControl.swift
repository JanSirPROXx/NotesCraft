import AVFoundation
import Foundation

// The audio session exists on iPhone, iPad and Mac Catalyst. The macOS build of the package (which only
// hosts `swift test`) has none, so every session call lives here, behind the same platform check.
enum AudioSessionControl {
  static func activateRecording() throws {
    #if os(iOS)
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(
        .playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
      try session.setActive(true)
    #endif
  }

  static func activatePlayback() throws {
    #if os(iOS)
      try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
      try AVAudioSession.sharedInstance().setActive(true)
    #endif
  }

  static func deactivate() {
    #if os(iOS)
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    #endif
  }

  /// Asks for the microphone the first time only. A refusal is answered from the system's record.
  static func microphoneAllowed() async -> Bool {
    #if os(iOS)
      switch AVAudioApplication.shared.recordPermission {
      case .granted: return true
      case .denied: return false
      default:
        return await withCheckedContinuation { continuation in
          AVAudioApplication.requestRecordPermission { granted in
            continuation.resume(returning: granted)
          }
        }
      }
    #else
      return true
    #endif
  }

  /// Calls `began` on the main actor when a phone call, Siri or another app takes the audio. The
  /// returned observer lives as long as the caller keeps it.
  @MainActor
  static func observeInterruptions(_ began: @escaping @MainActor () -> Void) -> NSObjectProtocol? {
    #if os(iOS)
      return NotificationCenter.default.addObserver(
        forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
      ) { note in
        let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        if type == AVAudioSession.InterruptionType.began.rawValue {
          MainActor.assumeIsolated { began() }
        }
      }
    #else
      return nil
    #endif
  }
}
