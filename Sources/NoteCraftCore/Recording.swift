import Foundation

/// The moment a stroke was written, in seconds from the start of its recording.
public struct StrokeMark: Codable, Equatable, Sendable {
  public var stroke: UUID
  public var seconds: Double
  public init(stroke: UUID, seconds: Double) {
    self.stroke = stroke
    self.seconds = seconds
  }
}

/// A sound recording kept with a notebook (the optional `recordings` key of its manifest, docs/FORMAT.md).
/// The audio itself is a file in the package's `audio/` folder, never in memory with the document.
/// The ink gets no field of its own: the marks say when each stroke was written.
public struct Recording: Codable, Equatable, Sendable, Identifiable {
  public var id: UUID
  public var title: String
  /// The file name inside `audio/`, see `RecordingFiles.fileName(for:)`.
  public var fileName: String
  public var startedAt: Date
  /// Seconds of audio in the file.
  public var duration: Double
  /// Sorted by `seconds`. A stroke that was erased keeps its mark, so an undo brings back its moment.
  public var marks: [StrokeMark]

  public init(
    id: UUID = UUID(), title: String, fileName: String, startedAt: Date, duration: Double,
    marks: [StrokeMark] = []
  ) {
    self.id = id
    self.title = title
    self.fileName = fileName
    self.startedAt = startedAt
    self.duration = duration
    self.marks = marks
  }

  /// The second at which a stroke was written, if it was written while this recording ran.
  public func second(of stroke: UUID) -> Double? {
    marks.first { $0.stroke == stroke }?.seconds
  }

  /// Marks for strokes that have no mark yet. A stroke keeps the first moment it was marked, so a
  /// stroke that is undone and written again does not move. Quadratic in the marks: the recorder
  /// uses `append(stroke:at:)` with its own set of marked strokes instead.
  public mutating func mark(_ strokes: [UUID], at seconds: Double) {
    guard seconds.isFinite, seconds >= 0 else { return }
    var known = Set(marks.map(\.stroke))
    for stroke in strokes where !known.contains(stroke) {
      known.insert(stroke)
      append(stroke: stroke, at: seconds)
    }
  }

  /// The strokes that are on the page at `position`: those written at or before it, and those that
  /// have no mark (ink from before the recording started is always there).
  public func written(by position: Double, among strokes: [UUID]) -> Set<UUID> {
    let times = markTable
    var visible = Set<UUID>()
    visible.reserveCapacity(strokes.count)
    for stroke in strokes {
      guard let at = times[stroke] else {
        visible.insert(stroke)
        continue
      }
      if at <= position { visible.insert(stroke) }
    }
    return visible
  }

  /// Marks by stroke, built once per call. Look it up once for a page, not once per stroke.
  public var markTable: [UUID: Double] {
    Dictionary(marks.map { ($0.stroke, $0.seconds) }, uniquingKeysWith: { first, _ in first })
  }

  /// Drops what cannot be true (a negative or non-finite time, a file name with a path in it) rather
  /// than refusing the whole manifest, so a damaged entry never hides the others.
  public var sanitized: Recording? {
    guard RecordingFiles.validName(fileName), duration.isFinite, duration >= 0 else { return nil }
    var copy = self
    copy.marks = marks.filter { $0.seconds.isFinite && $0.seconds >= 0 }
    copy.marks.sort { $0.seconds < $1.seconds }
    return copy
  }
}

/// Files of recordings inside a notebook package. Every operation coordinates with the system, so a
/// package on iCloud Drive or OneDrive is written the way the document itself is.
public enum RecordingFiles {
  public static let folderName = "audio"

  // AAC in an ADTS stream: every frame carries its own header, so the file is readable while it is
  // still being written, which a CAF or M4A file is not.
  public static func fileName(for id: UUID) -> String { "\(id.uuidString).aac" }

  public static func validName(_ name: String) -> Bool {
    !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\\")
      && !name.hasPrefix(".")
  }

  public static func folder(in package: URL) -> URL {
    package.appendingPathComponent(folderName, isDirectory: true)
  }

  public static func file(_ name: String, in package: URL) -> URL {
    folder(in: package).appendingPathComponent(name)
  }

  /// Moves a finished recording from the app's container into the package. The copy is complete
  /// before the source is removed, so a failure leaves the recording where it was.
  public static func attach(_ source: URL, named name: String, to package: URL) throws {
    guard validName(name) else { throw PackageError.invalidAsset(name) }
    // A notebook that is gone (deleted, or moved away while recording) gets no audio folder created in its place.
    guard FileManager.default.fileExists(atPath: package.path) else {
      throw CocoaError(.fileNoSuchFile)
    }
    // Looked at before anything at the target is touched: it may be the only copy there is.
    guard FileManager.default.fileExists(atPath: source.path) else { throw CocoaError(.fileNoSuchFile) }
    try coordinate(package, writing: true) { _ in
      let folder = folder(in: package)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let target = folder.appendingPathComponent(name)
      if FileManager.default.fileExists(atPath: target.path) {
        try FileManager.default.removeItem(at: target)
      }
      try FileManager.default.copyItem(at: source, to: target)
    }
    try? FileManager.default.removeItem(at: source)
  }

  /// Removes one audio file. A file that is already gone is not an error.
  public static func delete(_ name: String, in package: URL) throws {
    guard validName(name) else { return }
    try coordinate(package, writing: true) { _ in
      let target = file(name, in: package)
      if FileManager.default.fileExists(atPath: target.path) {
        try FileManager.default.removeItem(at: target)
      }
    }
  }

  public static func exists(_ name: String, in package: URL) -> Bool {
    validName(name) && FileManager.default.fileExists(atPath: file(name, in: package).path)
  }

  /// Audio files in the package that no recording lists. An older build that saves the notebook
  /// drops the `recordings` key but leaves the audio alone; these are the recordings it left behind.
  public static func unlisted(in package: URL, known: [Recording]) -> [String] {
    let listed = Set(known.map(\.fileName))
    let names = (try? FileManager.default.contentsOfDirectory(atPath: folder(in: package).path)) ?? []
    return names.filter { $0.hasSuffix(".aac") && !listed.contains($0) && validName($0) }.sorted()
  }

  /// Copies the audio of one package into another (a copy of a notebook keeps its recordings).
  public static func copyAll(from source: URL, to destination: URL) throws {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: folder(in: source).path)) ?? []
    guard !names.isEmpty else { return }
    try coordinate(destination, writing: true) { _ in
      try FileManager.default.createDirectory(
        at: folder(in: destination), withIntermediateDirectories: true)
      for name in names where validName(name) {
        let target = file(name, in: destination)
        if !FileManager.default.fileExists(atPath: target.path) {
          try FileManager.default.copyItem(at: file(name, in: source), to: target)
        }
      }
    }
  }

  private static func coordinate(
    _ url: URL, writing: Bool, _ body: (URL) throws -> Void
  ) throws {
    var coordinationError: NSError?
    var result: Result<Void, Error>?
    NSFileCoordinator().coordinate(
      writingItemAt: url, options: writing ? .forMerging : [], error: &coordinationError
    ) { coordinated in
      result = Result { try body(coordinated) }
    }
    if let coordinationError { throw coordinationError }
    guard let result else { throw PackageError.invalidPackage }
    try result.get()
  }
}

/// What a recording needs to survive a crash, a flat battery or an interruption: written into the
/// app's own container beside the audio it describes, rewritten as the marks grow, and removed once
/// the recording is in its notebook. The audio is an ADTS AAC file, readable up to the last packet written.
public struct RecordingJournal: Codable, Equatable, Sendable {
  /// The notebook the recording belongs to (`Notebook.id`), which survives copies only as a new id.
  public var notebookID: UUID
  public var recording: Recording

  public init(notebookID: UUID, recording: Recording) {
    self.notebookID = notebookID
    self.recording = recording
  }

  public static func url(for id: UUID, in directory: URL) -> URL {
    directory.appendingPathComponent("\(id.uuidString).journal.json")
  }

  public static func audioURL(for id: UUID, in directory: URL) -> URL {
    directory.appendingPathComponent("\(id.uuidString).aac")
  }

  public func write(in directory: URL) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    try encoder.encode(self).write(
      to: Self.url(for: recording.id, in: directory), options: .atomic)
  }

  /// Every journal in the directory. A damaged one is skipped, its audio stays where it is.
  public static func pending(in directory: URL) -> [RecordingJournal] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return names.filter { $0.hasSuffix(".journal.json") }.sorted().compactMap { name in
      guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)),
        let journal = try? decoder.decode(RecordingJournal.self, from: data),
        journal.recording.sanitized != nil
      else { return nil }
      return journal
    }
  }

  /// Removes the journal and its audio. Only called once a saved notebook lists the recording or the person
  /// has chosen to discard it.
  public func remove(in directory: URL) { Self.remove(recording.id, in: directory) }

  public static func remove(_ id: UUID, in directory: URL) {
    try? FileManager.default.removeItem(at: url(for: id, in: directory))
    try? FileManager.default.removeItem(at: audioURL(for: id, in: directory))
  }
}
