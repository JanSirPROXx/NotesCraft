import AVFoundation
import Foundation
import NoteCraftCore
import Observation

// Plays one recording from the notebook's package: play and pause, seeking, 10 and 15 second jumps and
// the speeds 0.5x to 2x. The file is read where it is; nothing is copied into memory with the document.
@MainActor @Observable final class RecordingPlayer {
  static let speeds: [Float] = [0.5, 0.75, 1, 1.5, 2]

  private(set) var isPlaying = false
  /// Seconds from the start of the recording.
  private(set) var position: Double = 0
  private(set) var duration: Double = 0
  private(set) var speed: Float = 1
  private(set) var loadedID: UUID?
  private(set) var failed = false

  @ObservationIgnored private var player: AVAudioPlayer?
  @ObservationIgnored private var scoped: URL?
  @ObservationIgnored private var ticker: Task<Void, Never>?

  /// Opens the audio of `recording` in the package at `package`. Replaces what was loaded.
  func load(_ recording: Recording, in package: URL?) {
    close()
    guard let package, RecordingFiles.exists(recording.fileName, in: package) else {
      failed = true
      loadedID = recording.id
      return
    }
    let file = RecordingFiles.file(recording.fileName, in: package)
    if package.startAccessingSecurityScopedResource() { scoped = package }
    do {
      try AudioSessionControl.activatePlayback()
      let player = try AVAudioPlayer(contentsOf: file)
      player.enableRate = true
      player.rate = speed
      player.prepareToPlay()
      self.player = player
      duration = player.duration
      position = 0
      failed = false
    } catch {
      failed = true
    }
    loadedID = recording.id
  }

  func togglePlaying() {
    guard let player else { return }
    if player.isPlaying {
      pause()
    } else {
      // A recording that ended starts again from the beginning.
      if player.currentTime >= player.duration - 0.05 { player.currentTime = 0 }
      player.play()
      isPlaying = true
      startTicker()
    }
  }

  func pause() {
    player?.pause()
    isPlaying = false
    ticker?.cancel()
    ticker = nil
    position = player?.currentTime ?? position
  }

  func seek(to seconds: Double) {
    guard let player else { return }
    let target = min(max(0, seconds), duration)
    player.currentTime = target
    position = target
  }

  func skip(by seconds: Double) {
    seek(to: position + seconds)
  }

  func setSpeed(_ value: Float) {
    speed = value
    player?.rate = value
  }

  func close() {
    pause()
    player?.stop()
    player = nil
    duration = 0
    position = 0
    loadedID = nil
    if let scoped { scoped.stopAccessingSecurityScopedResource() }
    scoped = nil
  }

  private func startTicker() {
    ticker?.cancel()
    ticker = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(100))
        guard let self else { return }
        guard let player = self.player else { return }
        self.position = player.currentTime
        if !player.isPlaying {
          // Reached the end (or the route ended playback).
          self.isPlaying = false
          self.position = min(player.currentTime, self.duration)
          return
        }
      }
    }
  }
}
