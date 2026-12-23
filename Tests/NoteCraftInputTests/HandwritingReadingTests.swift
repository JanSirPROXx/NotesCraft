import Foundation
import NoteCraftCore
import Testing

@testable import NoteCraft

// `swift test` reads handwriting on the Mac; this is the same inside the app on iOS.
@Test func theAppReadsHandwritingOnTheDevice() async throws {
  var writer = HandwritingWriter(font: "BradleyHandITCTT-Bold", size: 22, strength: 0.3, seed: 3)
  writer.write("Die Werkstatt in Bern bekommt neue Maschinen", baseline: 120)
  let lines = try await VisionHandwriting().read(writer.strokes)
  let page = SearchablePage(PageReading(ink: "", reader: "", lines: lines))
  for word in ["Werkstatt", "Maschinen"] {
    let query = try #require(HandwritingQuery(word))
    #expect(!page.matches(query).isEmpty, "\(word): \(lines)")
  }
}
