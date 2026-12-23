import NoteCraftCore
import SwiftUI

// Collects the pen strokes of chosen documents into one file (`HandwritingSamples`). Everything runs off
// the main actor, one document after the other, so only one notebook is in memory at a time.
enum HandwritingExporter {
  struct Outcome: Equatable, Sendable {
    var file: URL
    var strokes = 0
    var pages = 0
    // Documents that could not be read.
    var unread = 0
  }

  // Every document of the storage folder that may hold ink. A PDF does when it has been written on: its
  // ink is in the package beside it.
  static func documents(in root: URL, files: VaultFiles) async -> [VaultEntry] {
    var found: [VaultEntry] = []
    var folders = [root]
    while let folder = folders.popLast(), !Task.isCancelled {
      for entry in (try? await files.list(folder)) ?? [] {
        switch entry.kind {
        case .folder: folders.append(entry.url)
        case .notebook, .whiteboard: found.append(entry)
        case .pdf where FileManager.default.fileExists(atPath: package(of: entry.url).path): found.append(entry)
        default: break
        }
      }
    }
    return found.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
  }
  static func package(of url: URL) -> URL {
    guard url.pathExtension.lowercased() == "pdf" else { return url }
    return url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + ".notecraft")
  }

  static func export(
    _ documents: [URL], to folder: URL, progress: @escaping @Sendable (Int) async -> Void
  ) async throws -> Outcome {
    var samples: [HandwritingSamples] = []
    var outcome = Outcome(file: folder.appendingPathComponent("NotesCraft handwriting.zip"))
    for (i, url) in documents.enumerated() {
      try Task.checkCancellation()
      do {
        let written = HandwritingSamples(notebook: try NotebookPackage.notebook(at: package(of: url)))
        if !written.pages.isEmpty { samples.append(written) }
        outcome.strokes += written.strokeCount
        outcome.pages += written.pages.count
      } catch { outcome.unread += 1 }
      await progress(i + 1)
    }
    guard !samples.isEmpty else { return outcome }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try HandwritingSamples.archive(samples).write(to: outcome.file, options: .atomic)
    return outcome
  }
}

// Settings ▸ Storage ▸ Export handwriting: which documents, then one file to share.
struct HandwritingExportView: View {
  let vault: VaultController
  @State private var documents: [VaultEntry]?
  @State private var chosen: Set<URL> = []
  @State private var done: Int?
  @State private var outcome: HandwritingExporter.Outcome?
  @State private var failure: String?
  @State private var work: Task<Void, Never>?
  // The file is somebody's handwriting: it is gone when the screen is left.
  @State private var folder = FileManager.default.temporaryDirectory
    .appendingPathComponent("Handwriting-" + UUID().uuidString, isDirectory: true)

  var body: some View {
    Form {
      Section {
        if let outcome, outcome.strokes > 0 {
          Text("\(outcome.strokes) strokes on \(outcome.pages) pages")
            .accessibilityIdentifier("handwritingExported")
          ShareLink(item: outcome.file) { Label("Share handwriting", systemImage: "square.and.arrow.up") }
            .accessibilityIdentifier("shareHandwriting")
        } else if let done {
          ProgressView(value: Double(done), total: Double(max(1, chosen.count)))
        } else {
          Button("Export") { export() }.disabled(chosen.isEmpty)
            .accessibilityIdentifier("exportHandwritingStart")
        }
        if outcome?.strokes == 0 { Text("There is no handwriting in the chosen documents.") }
        if let unread = outcome?.unread, unread > 0 {
          Text("Documents that could not be read: \(unread)").foregroundStyle(.red)
        }
        if let failure { Text(failure).foregroundStyle(.red) }
      } footer: {
        Text(
          """
          Makes one file of the pen strokes in the documents you choose, to train the reading of \
          handwriting. Titles, typed text, pictures and PDF pages are left out. Whoever gets the file can \
          read what you wrote by hand, signatures too, so choose only what you want to give away. Nothing \
          is sent until you share it.
          """)
      }
      if let documents {
        Section {
          if documents.isEmpty {
            Text("No notebooks in this storage folder.")
          } else {
            Button(chosen.count == documents.count ? tr("Select none") : tr("Select all")) {
              choose(chosen.count == documents.count ? [] : Set(documents.map(\.url)))
            }.accessibilityIdentifier("handwritingSelectAll")
            ForEach(documents) { row($0) }
          }
        } header: {
          Text("Documents")
        }
        .disabled(done != nil)
      } else {
        ProgressView()
      }
    }
    .navigationTitle(tr("Export handwriting"))
    #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
    #endif
    .task {
      guard documents == nil, let root = vault.root else { return }
      documents = await HandwritingExporter.documents(in: root, files: vault.files)
    }
    .onDisappear {
      work?.cancel()
      try? FileManager.default.removeItem(at: folder)
    }
  }

  private func row(_ entry: VaultEntry) -> some View {
    Button {
      choose(chosen.symmetricDifference([entry.url]))
    } label: {
      HStack {
        VStack(alignment: .leading, spacing: 2) {
          Text(entry.title)
          Text(entry.modified.formatted(date: .abbreviated, time: .omitted))
            .font(.theme(.caption)).opacity(0.7)
        }
        Spacer()
        if chosen.contains(entry.url) { Symbol("checkmark").foregroundStyle(Color.theme(.accent)) }
      }.contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(chosen.contains(entry.url) ? .isSelected : [])
  }

  // Another choice needs another file.
  private func choose(_ urls: Set<URL>) {
    chosen = urls
    outcome = nil
    failure = nil
  }

  private func export() {
    let urls = (documents ?? []).map(\.url).filter(chosen.contains)
    done = 0
    failure = nil
    outcome = nil
    work = Task {
      defer { done = nil }
      do {
        outcome = try await HandwritingExporter.export(urls, to: folder) { count in
          await MainActor.run { done = count }
        }
      } catch is CancellationError {
      } catch { failure = error.localizedDescription }
    }
  }
}
