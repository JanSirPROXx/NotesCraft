import AVFoundation
import Foundation
import NoteCraftCore
import Testing

@testable import NoteCraft

// A tone of the length asked for, as the synthetic source makes it; nothing here touches a microphone.
private func tone(seconds: Double, rate: Double = 48_000) -> AVAudioPCMBuffer {
  let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
  let frames = AVAudioFrameCount(seconds * rate)
  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
  buffer.frameLength = frames
  let samples = buffer.floatChannelData![0]
  for index in 0..<Int(frames) {
    samples[index] = Float(0.2 * sin(2 * .pi * 330 * Double(index) / rate))
  }
  return buffer
}

private func scratch() throws -> URL {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  return root
}

@Test func writerProducesAReadableFileOfTheRecordedLength() async throws {
  let root = try scratch()
  defer { try? FileManager.default.removeItem(at: root) }
  let url = root.appendingPathComponent("a.aac")
  let writer = try RecordingWriter(url: url)
  for _ in 0..<10 { writer.append(tone(seconds: 0.1)) }
  let seconds = await writer.finish()
  #expect(abs(seconds - 1.0) < 0.05)
  let file = try AVAudioFile(forReading: url)
  // AAC adds about 70 ms of encoder priming to the file; the marks count the audio given to it.
  #expect(abs(Double(file.length) / file.processingFormat.sampleRate - 1.0) < 0.1)
  #expect(!writer.hasFailed)
}

// The crash case: the app is ended before `finish`. The packets written so far must still open, so a
// recording survives up to the last second it had.
@Test func unfinishedFileStillOpensWithTheAudioWritten() async throws {
  let root = try scratch()
  defer { try? FileManager.default.removeItem(at: root) }
  let url = root.appendingPathComponent("crash.aac")
  let writer = try RecordingWriter(url: url)
  for _ in 0..<30 { writer.append(tone(seconds: 0.1)) }
  // Let the writer's queue catch up without finishing the file.
  try await Task.sleep(for: .milliseconds(800))
  let written = writer.seconds
  #expect(written > 2.5)
  let copy = root.appendingPathComponent("copy.aac")
  try FileManager.default.copyItem(at: url, to: copy)
  let file = try AVAudioFile(forReading: copy)
  #expect(file.length > 0)
  #expect(Double(file.length) / file.processingFormat.sampleRate > 2.0)
  _ = await writer.finish()
}

@Test func writerConvertsOtherRatesToOneFormat() async throws {
  let root = try scratch()
  defer { try? FileManager.default.removeItem(at: root) }
  let url = root.appendingPathComponent("rate.aac")
  let writer = try RecordingWriter(url: url)
  writer.append(tone(seconds: 0.5, rate: 16_000))
  writer.append(tone(seconds: 0.5, rate: 48_000))
  let seconds = await writer.finish()
  #expect(abs(seconds - 1.0) < 0.05)
  let file = try AVAudioFile(forReading: url)
  #expect(file.processingFormat.sampleRate == RecordingWriter.rate)
}

@MainActor @Test func syntheticSourceStartsAndStopsWithoutAMicrophone() async throws {
  let source = SyntheticSource()
  let counter = BufferCounter()
  try source.start { _ in counter.bump() }
  try await Task.sleep(for: .milliseconds(350))
  source.stop()
  #expect(counter.value >= 2)
}

private final class BufferCounter: @unchecked Sendable {
  private let lock = NSLock()
  private var count = 0
  func bump() { lock.withLock { count += 1 } }
  var value: Int { lock.withLock { count } }
}

@Test func playbackClockReadsMinutesAndHours() {
  #expect(RecordingPill.clock(5) == "00:05")
  #expect(RecordingPill.clock(65.9) == "01:05")
  #expect(RecordingPill.clock(3_725) == "1:02:05")
}

@Test func speedLabelsAreReadable() {
  #expect(PlaybackControls.speedLabel(1) == "1×")
  #expect(PlaybackControls.speedLabel(0.5) == "0.5×")
  #expect(PlaybackControls.speedLabel(1.5) == "1.5×")
}
