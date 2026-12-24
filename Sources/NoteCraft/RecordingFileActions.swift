import AVFoundation
import Foundation
import NoteCraftCore

// File work for recordings that is not playback: the length of a file found again, and a copy to share.
// Everything here runs off the main actor and reads the package through file coordination.
enum RecordingFileActions {
  /// Seconds of audio in a file of the package, or nil when it cannot be read.
  static func duration(of name: String, in package: URL) async -> Double? {
    let file = RecordingFiles.file(name, in: package)
    return await Task.detached(priority: .utility) { () -> Double? in
      var coordinationError: NSError?
      var length: Double?
      NSFileCoordinator().coordinate(readingItemAt: file, options: [], error: &coordinationError) {
        location in
        if let opened = try? AVAudioFile(forReading: location), opened.length > 0 {
          length = Double(opened.length) / opened.processingFormat.sampleRate
        }
      }
      return length
    }.value
  }

  /// A copy of the recording as an AAC file in the temporary folder, ready to share. The copy is made
  /// from the audio itself, so the file is an ordinary M4A anybody can open. A recording whose audio
  /// is missing or unreadable cannot be shared.
  static func shareCopy(of recording: Recording, in package: URL) async throws -> URL {
    let source = RecordingFiles.file(recording.fileName, in: package)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
      "Sharing", isDirectory: true)
    let base = recording.title.filter { $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" }
    let name = base.isEmpty ? "Recording" : base
    return try await Task.detached(priority: .utility) { () throws -> URL in
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let target = folder.appendingPathComponent("\(name)-\(recording.id.uuidString.prefix(8)).m4a")
      try? FileManager.default.removeItem(at: target)
      var coordinationError: NSError?
      var result: Result<Void, Error>?
      NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) {
        location in
        result = Result { try Self.transcode(location, to: target) }
      }
      if let coordinationError { throw coordinationError }
      guard let result else { throw PackageError.invalidPackage }
      try result.get()
      return target
    }.value
  }

  private static func transcode(_ source: URL, to target: URL) throws {
    let input = try AVAudioFile(forReading: source)
    let format = input.processingFormat
    let output = try AVAudioFile(
      forWriting: target,
      settings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: format.sampleRate,
        AVNumberOfChannelsKey: format.channelCount,
        AVEncoderBitRateKey: 64_000,
      ],
      commonFormat: .pcmFormatFloat32, interleaved: false)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8_192) else {
      throw PackageError.invalidPackage
    }
    while input.framePosition < input.length {
      try input.read(into: buffer, frameCount: 8_192)
      if buffer.frameLength == 0 { break }
      try output.write(from: buffer)
    }
  }
}
