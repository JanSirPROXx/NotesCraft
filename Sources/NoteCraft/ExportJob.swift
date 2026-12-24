import NoteCraftCore
import SwiftUI

// A PDF of a whole notebook is minutes of PDFKit work on a full one, so it never runs on the main
// actor and not on `DocumentRenderWorker` either: that one also saves PDFs and makes the library's
// covers, which would wait behind an export.
actor ExportWorker {
  static let shared = ExportWorker()

  // Cancellation is looked at after every page and once more when the file is written: PDFKit
  // writes a document in one call that cannot be stopped, so a cancel that arrives during it is
  // answered when it returns, and the bytes are dropped.
  func render(
    _ package: NotebookPackage, flattened: Bool = false, text: TextLayer = .none,
    report: @escaping @Sendable (ExportProgress) -> Void
  ) throws -> Data {
    let data = try autoreleasepool {
      try PDFEditor.export(package, flattened: flattened, text: text) { progress in
        try Task.checkCancellation()
        report(progress)
      }
    }
    try Task.checkCancellation()
    return data
  }
}

// One export at a time; what the sheet shows while it runs.
@MainActor @Observable final class ExportJob {
  enum Phase: Equatable {
    case idle
    // Pages whose writing or scan was not read yet are read first (`TextLayer`).
    case reading(ExportProgress)
    case rendering(ExportProgress)
    case stopping
  }
  typealias Read =
    @Sendable (NotebookPackage, @escaping @Sendable (ExportProgress) -> Void) async throws -> TextLayer
  private(set) var phase = Phase.idle
  var isRunning: Bool { phase != .idle }
  private var task: Task<Void, Never>?

  // `read` gives the text that goes with the pages, off the main actor; without it none does.
  // `finished` is called on the main actor with the bytes or the reason it failed, and not at all
  // for an export that was cancelled.
  func start(
    _ package: NotebookPackage, plan: ExportPlan, read: Read? = nil,
    finished: @escaping @MainActor (Result<Data, any Error>) -> Void
  ) {
    guard !isRunning else { return }
    let cut: NotebookPackage
    do { cut = try plan.package(from: package) } catch {
      finished(.failure(error))
      return
    }
    let start = ExportProgress(completed: 0, total: plan.count)
    phase = read == nil ? .rendering(start) : .reading(start)
    task = Task { [weak self] in
      let result: Result<Data, any Error>
      do {
        var text = TextLayer.none
        if let read {
          text = try await read(cut) { progress in Task { @MainActor in self?.advanceReading(progress) } }
          try Task.checkCancellation()
          if case .reading = self?.phase { self?.phase = .rendering(start) }
        }
        result = .success(
          try await ExportWorker.shared.render(cut, flattened: plan.flattened, text: text) { progress in
            Task { @MainActor in self?.advance(progress) }
          })
      } catch { result = .failure(error) }
      guard let self else { return }
      let wasCancelled = phase == .stopping
      phase = .idle
      task = nil
      if !wasCancelled { finished(result) }
    }
  }

  func cancel() {
    guard isRunning else { return }
    phase = .stopping
    task?.cancel()
  }

  private func advanceReading(_ progress: ExportProgress) {
    guard case .reading(let shown) = phase, progress.completed > shown.completed else { return }
    phase = .reading(progress)
  }
  // Reports hop to the main actor one task each and may land late; a page count never goes down.
  private func advance(_ progress: ExportProgress) {
    guard case .rendering(let shown) = phase, progress.completed > shown.completed else { return }
    phase = .rendering(progress)
  }
}
