import Foundation
import Testing

@testable import NoteCraftCore

@Test func anAddressRoundTripsNotebookPathAndPage() throws {
  let id = UUID()
  let url = try #require(NotescraftAddress.make(notebook: id, path: "Work/Plan.notecraft", page: 3))
  #expect(url.scheme == "notescraft")
  #expect(
    NotescraftAddress.parse(url)
      == NotescraftAddress.Target(notebook: id, path: "Work/Plan.notecraft", page: 3))
}

@Test func onlyTheOpenHostOfTheAppSchemeIsAnAddress() throws {
  #expect(NotescraftAddress.parse(URL(string: "file:///etc/passwd")!) == nil)
  #expect(NotescraftAddress.parse(URL(string: "https://example.com/open?notebook=\(UUID().uuidString)")!) == nil)
  #expect(NotescraftAddress.parse(URL(string: "notescraft://delete?notebook=\(UUID().uuidString)")!) == nil)
  #expect(NotescraftAddress.parse(URL(string: "notescraft://open")!) == nil)
}

@Test func unsafePathsAreIgnoredAndAnAddressWithoutAnythingElseIsNothing() throws {
  for path in ["/etc/passwd.notecraft", "../secret.notecraft", "Work/../../x.notecraft", ".hidden/x.md",
    "Work\\x.md", "a/b/", "Work/x.exe", ""]
  {
    #expect(NotescraftAddress.isSafeRelativePath(path) == false, Comment(rawValue: path))
  }
  let onlyPath = try #require(URL(string: "notescraft://open?path=..%2Fsecret.md"))
  #expect(NotescraftAddress.parse(onlyPath) == nil)
  let withPage = try #require(URL(string: "notescraft://open?notebook=\(UUID().uuidString)&page=0"))
  #expect(NotescraftAddress.parse(withPage)?.page == nil)
}

@Test func aPathMustStayInsideTheStorageFolder() throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(
    "addr-\(UUID().uuidString)", isDirectory: true)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  #expect(NotescraftAddress.contained("Work/Plan.notecraft", in: root)?.path.hasPrefix(root.resolvingSymlinksInPath().path) == true)
  #expect(NotescraftAddress.contained("../Plan.notecraft", in: root) == nil)
}
