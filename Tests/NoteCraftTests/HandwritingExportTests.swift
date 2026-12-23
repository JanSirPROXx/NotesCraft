import Foundation
import NoteCraftCore
import Testing

@testable import NoteCraft

private func written(_ strokes: Int) -> NotebookPackage {
  var page = Page()
  page.strokes = (0..<strokes).map { i in
    Stroke(samples: [Sample(point: Point(Double(i) * 10, 5)), Sample(point: Point(Double(i) * 10, 15))])
  }
  return NotebookPackage(notebook: Notebook(title: "Notes", pages: [page]))
}

@Test func handwritingIsCollectedFromNotebooksInFoldersAndFromPDFsThatWereWrittenOn() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let folder = root.appendingPathComponent("School")
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  let store = PackageStore()
  _ = try await store.save(written(3), to: folder.appendingPathComponent("Physics.notecraft"))
  for name in ["Written.pdf", "Untouched.pdf"] {
    try Data("%PDF-1.4".utf8).write(to: root.appendingPathComponent(name))
  }
  _ = try await store.save(written(2), to: root.appendingPathComponent(".Written.pdf.notecraft"))
  try Data("Shopping".utf8).write(to: root.appendingPathComponent("List.md"))

  let documents = await HandwritingExporter.documents(in: root, files: VaultFiles())
  #expect(Set(documents.map(\.url.lastPathComponent)) == ["Physics.notecraft", "Written.pdf"])

  let out = root.appendingPathComponent("out")
  let missing = root.appendingPathComponent("Gone.notecraft")
  let outcome = try await HandwritingExporter.export(documents.map(\.url) + [missing], to: out) { _ in }
  #expect(outcome.strokes == 5 && outcome.pages == 2 && outcome.unread == 1)
  #expect(try ZipArchive.read(try Data(contentsOf: outcome.file)).count == 2)

  let nothing = try await HandwritingExporter.export([], to: out.appendingPathComponent("none")) { _ in }
  #expect(nothing.strokes == 0 && !FileManager.default.fileExists(atPath: nothing.file.path))
}
