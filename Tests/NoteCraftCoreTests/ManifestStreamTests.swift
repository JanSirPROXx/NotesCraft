import Foundation
import Testing

@testable import NoteCraftCore

// The autosave writes `manifest.json` in pieces (ManifestStream). Every file it leaves must be the
// bytes `manifestData()` gives, whatever happened before, and must read back.

private struct Generator {
  var state: UInt64
  mutating func next(_ n: Int) -> Int {
    state = state &* 6364136223846793005 &+ 1442695040888963407
    return Int((state >> 33) % UInt64(n))
  }
}

private func scratchFolder() throws -> URL {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent(
    "manifest-\(UUID().uuidString)", isDirectory: true)
  try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  return url
}

private func stroke(_ n: Int) -> Stroke {
  Stroke(
    samples: (0..<12).map { Sample(point: Point(Double(n % 50) * 6, Double(n) + Double($0))) },
    width: 1.5)
}

private func manifestBytes(_ url: URL) throws -> Data {
  try Data(contentsOf: url.appendingPathComponent("manifest.json"))
}

private func assertSameAsFullEncoding(_ package: NotebookPackage, _ url: URL, _ note: String) throws {
  let onDisk = try manifestBytes(url)
  #expect(onDisk == (try package.manifestData()), "\(note): the file differs from manifestData()")
}

@Test func randomEditsLeaveTheSameBytesAsAFullEncoding() async throws {
  let folder = try scratchFolder()
  defer { try? FileManager.default.removeItem(at: folder) }
  let url = folder.appendingPathComponent("Doc.notecraft", isDirectory: true)
  let store = PackageStore()
  var rng = Generator(state: 7)
  var notebook = Notebook(title: "Start", pages: (0..<12).map { _ in Page() })
  var history: [Notebook] = []
  var package = NotebookPackage(notebook: notebook)
  try await store.save(package, to: url, createOnly: true)
  for step in 0..<200 {
    history.append(notebook)
    switch rng.next(12) {
    case 0: notebook.pages.append(Page())
    case 1 where notebook.pages.count > 1: notebook.pages.remove(at: rng.next(notebook.pages.count))
    case 2: notebook.pages.append(notebook.pages[rng.next(notebook.pages.count)])
    case 3: notebook.pages.swapAt(rng.next(notebook.pages.count), rng.next(notebook.pages.count))
    case 4, 5, 6:
      let i = rng.next(notebook.pages.count)
      notebook.pages[i].strokes.append(stroke(step))
    case 7:
      let i = rng.next(notebook.pages.count)
      if !notebook.pages[i].strokes.isEmpty { notebook.pages[i].strokes.removeLast() }
    case 8:
      let titles = ["Notes \"quoted\"", "[brackets] {braces}", "Käse & Übung 📝", "\\\"escaped\\\"", "Start"]
      notebook.title = titles[rng.next(titles.count)]
    case 9:
      if notebook.outline == nil {
        notebook.outline = [OutlineEntry(title: "Chapter \"one\" [1]", page: notebook.pages[0].id)]
      } else {
        notebook.outline = nil
      }
    case 10:
      if let last = history.popLast() { notebook = last }
    default:
      notebook.pages[rng.next(notebook.pages.count)].strokes.removeAll()
    }
    package.notebook = notebook
    try await store.save(package, to: url, expectedRevision: nil)
    try assertSameAsFullEncoding(package, url, "step \(step)")
    if step % 25 == 0 {
      let back = try await store.read(from: url)
      #expect(back.notebook == notebook, "step \(step): reads back different")
    }
  }
}

@Test func aFileReplacedByAnotherWriterIsNotPatched() async throws {
  let folder = try scratchFolder()
  defer { try? FileManager.default.removeItem(at: folder) }
  let url = folder.appendingPathComponent("Doc.notecraft", isDirectory: true)
  let store = PackageStore()
  var package = NotebookPackage(notebook: Notebook(pages: (0..<5).map { _ in Page() }))
  try await store.save(package, to: url, createOnly: true)
  package.notebook.pages[2].strokes.append(stroke(1))
  try await store.save(package, to: url)
  // Somebody else writes another version of the same notebook.
  var other = package
  other.notebook.title = "Written elsewhere"
  try other.manifestData().write(to: url.appendingPathComponent("manifest.json"), options: .atomic)
  package.notebook.pages[4].strokes.append(stroke(2))
  try await store.save(package, to: url)
  try assertSameAsFullEncoding(package, url, "after an external write")
}

@Test func aTruncatedManifestFallsBackAndIsWrittenWhole() async throws {
  let folder = try scratchFolder()
  defer { try? FileManager.default.removeItem(at: folder) }
  let url = folder.appendingPathComponent("Doc.notecraft", isDirectory: true)
  let store = PackageStore()
  var package = NotebookPackage(notebook: Notebook(pages: (0..<6).map { _ in Page() }))
  try await store.save(package, to: url, createOnly: true)
  package.notebook.pages[1].strokes.append(stroke(3))
  try await store.save(package, to: url)
  let manifest = url.appendingPathComponent("manifest.json")
  let handle = try FileHandle(forWritingTo: manifest)
  try handle.truncate(atOffset: 200)
  try handle.close()
  package.notebook.pages[3].strokes.append(stroke(4))
  try await store.save(package, to: url)
  try assertSameAsFullEncoding(package, url, "after a truncated manifest")
}

@Test func twoPackagesSavedInTurnDoNotMix() async throws {
  let folder = try scratchFolder()
  defer { try? FileManager.default.removeItem(at: folder) }
  let a = folder.appendingPathComponent("A.notecraft", isDirectory: true)
  let b = folder.appendingPathComponent("B.notecraft", isDirectory: true)
  let store = PackageStore()
  var first = NotebookPackage(notebook: Notebook(title: "A", pages: (0..<4).map { _ in Page() }))
  var second = NotebookPackage(notebook: Notebook(title: "B", pages: (0..<4).map { _ in Page() }))
  try await store.save(first, to: a, createOnly: true)
  try await store.save(second, to: b, createOnly: true)
  for round in 0..<5 {
    first.notebook.pages[round % 4].strokes.append(stroke(round))
    second.notebook.pages[(round + 1) % 4].strokes.append(stroke(round + 9))
    try await store.save(first, to: a)
    try await store.save(second, to: b)
    try assertSameAsFullEncoding(first, a, "A round \(round)")
    try assertSameAsFullEncoding(second, b, "B round \(round)")
  }
}

@Test func anAutosaveEncodesOnlyTheChangedPage() async throws {
  let folder = try scratchFolder()
  defer { try? FileManager.default.removeItem(at: folder) }
  let url = folder.appendingPathComponent("Doc.notecraft", isDirectory: true)
  let store = PackageStore()
  var package = NotebookPackage(notebook: Notebook(pages: (0..<40).map { _ in Page() }))
  try await store.save(package, to: url, createOnly: true)
  // The first save after the file was made remembers where the pages are; the next one reuses them.
  try await store.save(package, to: url)
  #expect(await store.lastPagesEncoded == 40)
  package.notebook.pages[7].strokes.append(stroke(5))
  try await store.save(package, to: url)
  #expect(await store.lastPagesEncoded == 1)
  try assertSameAsFullEncoding(package, url, "one page of 40")
}


// Whatever this way of saving cannot do, the notebook is saved the old way.
@Test func whatCannotBeWrittenInPiecesIsWrittenWhole() async throws {
  let folder = try scratchFolder()
  defer { try? FileManager.default.removeItem(at: folder) }
  let url = folder.appendingPathComponent("Doc.notecraft", isDirectory: true)
  let store = PackageStore()
  var package = NotebookPackage(
    notebook: Notebook(title: "\"pages\":[] and \\\"pages\\\":[]", pages: (0..<3).map { _ in Page() }))
  try await store.save(package, to: url, createOnly: true)
  for round in 0..<3 {
    package.notebook.pages[round].strokes.append(stroke(round))
    try await store.save(package, to: url)
    try assertSameAsFullEncoding(package, url, "a title that looks like the manifest")
  }
  // No temporary file can be made in the package.
  let manifest = try manifestBytes(url)
  try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: url.path)
  package.notebook.title = "read only"
  await #expect(throws: (any Error).self) { try await store.save(package, to: url) }
  try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
  #expect(try manifestBytes(url) == manifest, "the old notebook is still there")
  try await store.save(package, to: url)
  try assertSameAsFullEncoding(package, url, "after a failed save")
}

// A page that cannot be encoded fails the save before anything is touched, pictures included.
@Test func aSaveThatCannotBeEncodedTouchesNothing() async throws {
  let folder = try scratchFolder()
  defer { try? FileManager.default.removeItem(at: folder) }
  let url = folder.appendingPathComponent("Doc.notecraft", isDirectory: true)
  let store = PackageStore()
  var package = NotebookPackage(notebook: Notebook(pages: [Page(), Page()]), assets: ["a.bin": Data([1, 2, 3])])
  try await store.save(package, to: url, createOnly: true)
  try await store.save(package, to: url)
  let before = try manifestBytes(url)
  package.assets["a.bin"] = Data([9, 9, 9, 9])
  package.notebook.pages[1].texts = [TextBox(origin: Point(.nan, 0), text: "x")]
  await #expect(throws: (any Error).self) { try await store.save(package, to: url) }
  #expect(try manifestBytes(url) == before)
  #expect(try Data(contentsOf: url.appendingPathComponent("assets/a.bin")) == Data([1, 2, 3]))
  let names = try FileManager.default.contentsOfDirectory(atPath: url.path)
  #expect(names.allSatisfy { !$0.hasSuffix(".tmp") }, "\(names)")
}

// The app ended in the middle of a save: its file is taken away by the next one, and the notebook reads as it was.
@Test func aSaveThatWasCutOffLeavesNothingBehind() async throws {
  let folder = try scratchFolder()
  defer { try? FileManager.default.removeItem(at: folder) }
  let url = folder.appendingPathComponent("Doc.notecraft", isDirectory: true)
  let store = PackageStore()
  var package = NotebookPackage(notebook: Notebook(pages: [Page(), Page()]))
  try await store.save(package, to: url, createOnly: true)
  try Data("{\"note".utf8).write(to: url.appendingPathComponent(".manifest-0.tmp"))
  #expect(try await store.read(from: url).notebook == package.notebook)
  package.notebook.pages[0].strokes.append(stroke(1))
  try await store.save(package, to: url)
  #expect(Set(try FileManager.default.contentsOfDirectory(atPath: url.path)) == ["assets", "manifest.json"])
}

// Links, notes, recordings and formatted text come and go like everything else.
@Test func optionalPartsComeAndGoWithTheSameBytes() async throws {
  let folder = try scratchFolder()
  defer { try? FileManager.default.removeItem(at: folder) }
  let url = folder.appendingPathComponent("Doc.notecraft", isDirectory: true)
  let store = PackageStore()
  let ink = stroke(1)
  var package = NotebookPackage(notebook: Notebook(title: "t", pages: (0..<4).map { _ in Page() }))
  package.notebook.pages[0].strokes = [ink]
  try await store.save(package, to: url, createOnly: true)
  try await store.save(package, to: url)
  var box = TextBox(origin: Point(1, 2), text: "a\nb")
  box.setParagraphKind(.checkOpen, containing: 0)
  let parts: [(String, (inout Notebook) -> Void, (inout Notebook) -> Void)] = [
    ("links", { $0.pages[0].links = [PageLink(anchors: [ink.id], target: .web("https://example.org/{}[]"))] },
      { $0.pages[0].links = nil }),
    ("notes", { $0.pages[1].addNote(StickyNote.at(Point(50, 50), on: nil)) }, { $0.pages[1].notes = nil }),
    ("text", { $0.pages[2].texts = [box] }, { $0.pages[2].texts = [] }),
    ("recordings", { $0.recordings = [Recording(title: "Lecture", fileName: "a.m4a", startedAt: Date(timeIntervalSince1970: 1_790_000_000), duration: 5)] }, { $0.recordings = nil }),
    ("outline", { $0.outline = [OutlineEntry(title: "x", page: $0.pages[3].id)] }, { $0.outline = nil }),
    ("kind", { $0.kind = .whiteboard }, { $0.kind = nil }),
  ]
  for (name, add, remove) in parts + parts.reversed() {
    add(&package.notebook)
    try await store.save(package, to: url)
    try assertSameAsFullEncoding(package, url, "with \(name)")
    remove(&package.notebook)
    try await store.save(package, to: url)
    try assertSameAsFullEncoding(package, url, "without \(name)")
    #expect(await store.lastPagesEncoded <= 1)
  }
}

@Test func thePagesOfAClosedNotebookAreLetGo() async throws {
  let folder = try scratchFolder()
  defer { try? FileManager.default.removeItem(at: folder) }
  let url = folder.appendingPathComponent("Doc.notecraft", isDirectory: true)
  let store = PackageStore()
  let package = NotebookPackage(notebook: Notebook(pages: (0..<3).map { _ in Page() }))
  try await store.save(package, to: url, createOnly: true)
  try await store.save(package, to: url)
  await store.releasePages(keeping: [url])
  try await store.save(package, to: url)
  #expect(await store.lastPagesEncoded == 0)
  await store.releasePages()
  try await store.save(package, to: url)
  #expect(await store.lastPagesEncoded == 3)
  try assertSameAsFullEncoding(package, url, "after letting go")
}

// Before and after of one autosave on 40 full pages (1620 strokes of 60 samples each). Printed only:
//   NOTECRAFT_COST_BENCHMARK=1 swift test -c release -Xswiftc -enable-testing --filter autosaveCost
private func handwritingPage(strokes count: Int = 1620, samplesPerStroke: Int = 60) -> Page {
  var page = Page()
  for n in 0..<count {
    let x = 40 + Double(n % 90) * 6
    let y = 50 + Double(n / 90) * 22
    page.strokes.append(
      Stroke(
        samples: (0..<samplesPerStroke).map { i in
          let t = Double(i) / Double(samplesPerStroke - 1)
          return Sample(point: Point(x + 6 * sin(t * 6.28), y + 14 * t), pressure: 0.4 + 0.3 * t, altitude: 0.9)
        }, width: 1.5))
  }
  return page
}

private func processCPU(_ body: () throws -> Void) rethrows -> Double {
  let start = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
  try body()
  return Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - start) / 1_000_000
}

private func footprintMB() -> Double {
  var info = task_vm_info_data_t()
  var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
  let result = withUnsafeMutablePointer(to: &info) { pointer in
    pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
      task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
    }
  }
  return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["NOTECRAFT_COST_BENCHMARK"] != nil))
func autosaveCostBeforeAndAfter() async throws {
  let folder = try scratchFolder()
  defer { try? FileManager.default.removeItem(at: folder) }
  let url = folder.appendingPathComponent("Doc.notecraft", isDirectory: true)
  let store = PackageStore()
  var package = NotebookPackage(notebook: Notebook(pages: (0..<40).map { _ in handwritingPage() }))
  try await store.save(package, to: url, createOnly: true)
  try await store.save(package, to: url)
  print("BENCH footprint after the first full save: \(footprintMB()) MB")
  var manifestSize = 0
  let oldCPU = try processCPU { manifestSize = try package.manifestData().count }
  print("BENCH before: full manifest encode \(oldCPU) ms CPU, \(manifestSize / 1_000_000) MB encoded")
  package.notebook.pages[7].strokes.append(
    Stroke(samples: (0..<40).map { Sample(point: Point(300 + Double($0), 300 + Double($0) * 0.2)) }, width: 1.5))
  let onePage = try JSONEncoder().encode(package.notebook.pages[7]).count
  let footprintBefore = footprintMB()
  let start = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
  try await store.save(package, to: url)
  let newCPU = Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - start) / 1_000_000
  print("BENCH after: autosave after one stroke \(newCPU) ms CPU, \(await store.lastPagesEncoded) page(s) encoded, \(onePage / 1000) KB")
  print("BENCH footprint before and after the incremental save: \(footprintBefore) MB, \(footprintMB()) MB")
  #expect(try Data(contentsOf: url.appendingPathComponent("manifest.json")) == package.manifestData())
}
