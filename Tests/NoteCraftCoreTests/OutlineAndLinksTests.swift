import Foundation
import Testing

@testable import NoteCraftCore

private func entry(_ title: String, _ page: UUID, _ level: Int = 0) -> OutlineEntry {
  OutlineEntry(title: title, page: page, level: level)
}

@Test func aProposedTitleIsTheFirstTypedLineOrThePageNumber() {
  #expect(Outline.proposedTitle(firstText: "  \nMeeting notes\nsecond", pageNumber: 4) == "Meeting notes")
  #expect(Outline.proposedTitle(firstText: "   ", pageNumber: 12) == "Page 12")
  #expect(Outline.proposedTitle(firstText: nil, pageNumber: 1) == "Page 1")
  #expect(Outline.proposedTitle(firstText: String(repeating: "x", count: 200), pageNumber: 1).count == 80)
}

@Test func aTitleIsOneLineAndNeverEmpty() {
  #expect(Outline.cleanTitle("  one\ntwo  ", fallback: "Page 3") == "one two")
  #expect(Outline.cleanTitle("\n  ", fallback: "Page 3") == "Page 3")
}

@Test func levelsNeverJumpMoreThanOneStepAndStopAtTwo() {
  let a = UUID(), b = UUID(), c = UUID()
  let levels = Outline.normalised([entry("a", a, 2), entry("b", b, 0), entry("c", c, 2)]).map(\.level)
  #expect(levels == [0, 0, 1])
  #expect(OutlineEntry(title: "x", page: a, level: 9).level == OutlineEntry.maxLevel)
  #expect(OutlineEntry(title: "x", page: a, level: -3).level == 0)
}

@Test func addingAPageKeepsPageOrderAndAddsEachPageOnce() {
  let p1 = UUID(), p2 = UUID(), p3 = UUID()
  let order = [p1, p2, p3]
  var entries = [entry("one", p1), entry("three", p3)]
  entries = Outline.adding(entries, page: p2, title: "two", pageOrder: order) ?? entries
  #expect(entries.map(\.title) == ["one", "two", "three"])
  #expect(Outline.adding(entries, page: p2, title: "again", pageOrder: order) == nil)
}

@Test func renamingFallsBackToThePageNumber() {
  let p = UUID()
  let e = entry("old", p)
  let renamed = Outline.renaming([e], id: e.id, to: "  ", pageNumber: 7)
  #expect(renamed.first?.title == "Page 7")
  #expect(Outline.renaming([e], id: e.id, to: "New", pageNumber: 7).first?.title == "New")
}

@Test func movingAnEntryReordersTheOutline() {
  let p1 = UUID(), p2 = UUID(), p3 = UUID()
  let entries = [entry("one", p1), entry("two", p2), entry("three", p3)]
  let moved = Outline.moving(entries, from: IndexSet(integer: 0), to: 3)
  #expect(moved.map(\.title) == ["two", "three", "one"])
}

@Test func removingAnEntryLiftsItsSubEntries() {
  let p1 = UUID(), p2 = UUID(), p3 = UUID()
  let parent = entry("parent", p1, 0)
  let entries = [parent, entry("child", p2, 1), entry("grandchild", p3, 2)]
  let result = Outline.removing(entries, id: parent.id)
  #expect(result.map(\.title) == ["child", "grandchild"])
  #expect(result.map(\.level) == [0, 1])
}

@Test func indentingIsLimitedByThePreviousEntry() {
  let p1 = UUID(), p2 = UUID()
  let first = entry("a", p1, 0)
  let second = entry("b", p2, 0)
  let entries = [first, second]
  #expect(Outline.changingLevel(entries, id: second.id, by: 1).map(\.level) == [0, 1])
  #expect(Outline.changingLevel(entries, id: first.id, by: 1).map(\.level) == [0, 0])
  #expect(Outline.changingLevel(entries, id: second.id, by: -1).map(\.level) == [0, 0])
}

@Test func deletingPagesRemovesTheirEntriesAndDuplicatingCopiesThem() {
  let p1 = UUID(), p2 = UUID(), p3 = UUID(), copy = UUID()
  let entries = [entry("one", p1), entry("two", p2, 1), entry("three", p3)]
  let afterDelete = Outline.pagesRemoved(entries, removed: [p2])
  #expect(afterDelete.map(\.title) == ["one", "three"])
  let afterDuplicate = Outline.pageDuplicated(entries, original: p1, copy: copy)
  #expect(afterDuplicate.map(\.title) == ["one", "one", "two", "three"])
  #expect(afterDuplicate[1].page == copy)
  #expect(Outline.pageDuplicated(entries, original: UUID(), copy: copy) == entries)
}

@Test func anOutlineFollowsItsPagesThroughTheirIDs() {
  let p1 = UUID(), p2 = UUID(), p3 = UUID()
  let entries = [entry("two", p2), entry("three", p3)]
  // Pages moved: the order of the page list changed, the entries still point at the same pages.
  let resolved = Outline.resolved(entries, pages: [p3, p1, p2])
  #expect(resolved.map(\.index) == [2, 0])
  #expect(resolved.map(\.entry.title) == ["two", "three"])
}

@Test func anOutlineEntryRoundTripsAndAnOldFileHasNone() throws {
  let page = Page()
  var notebook = Notebook(pages: [page])
  notebook.outline = [entry("Intro", page.id)]
  let data = try JSONEncoder().encode(notebook)
  let back = try JSONDecoder().decode(Notebook.self, from: data)
  #expect(back.outline?.first?.title == "Intro")
  let plain = try JSONEncoder().encode(Notebook(pages: [page]))
  #expect(!String(decoding: plain, as: UTF8.self).contains("outline"))
  #expect(try JSONDecoder().decode(Notebook.self, from: plain).outline == nil)
}

@Test func aLinkWithoutLivingAnchorsIsRemoved() {
  let a = UUID(), b = UUID()
  let links = [
    PageLink(anchors: [a, b], target: .web("https://example.com")),
    PageLink(anchors: [b], target: .web("https://example.org")),
  ]
  let pruned = Links.pruned(links, liveObjects: [a])
  #expect(pruned.count == 1)
  #expect(pruned.first?.anchors == [a])
}

@Test func aLinkToADeletedPageIsRemovedButOtherTargetsStay() {
  let gone = UUID(), keep = UUID()
  let links = [
    PageLink(anchors: [UUID()], target: .page(gone)),
    PageLink(anchors: [UUID()], target: .page(keep)),
    PageLink(anchors: [UUID()], target: .web("https://example.com")),
  ]
  #expect(Links.droppingTargets(links, existingPages: [keep]).count == 2)
}

@Test func aDuplicatedPageCopiesItsLinksOntoTheNewObjects() {
  let old = UUID(), new = UUID(), target = UUID()
  let links = [PageLink(anchors: [old], target: .page(target))]
  let copied = Links.copied(links, renamed: [old: new])
  #expect(copied.first?.anchors == [new])
  #expect(copied.first?.target.page == target)
}

@Test func onlyWebAddressesWithAHostAreLinks() {
  #expect(LinkTarget.webURL(from: " https://example.com/a ") != nil)
  #expect(LinkTarget.webURL(from: "http://example.com") != nil)
  #expect(LinkTarget.webURL(from: "file:///etc/passwd") == nil)
  #expect(LinkTarget.webURL(from: "javascript:alert(1)") == nil)
  #expect(LinkTarget.webURL(from: "notescraft://open") == nil)
  #expect(LinkTarget.webURL(from: "https://") == nil)
}

@Test func aPageLinkRoundTripsAndAnOldPageHasNone() throws {
  let target = UUID(), doc = UUID()
  var page = Page()
  page.links = [
    PageLink(anchors: [UUID()], target: .page(target)),
    PageLink(anchors: [UUID()], target: .document(doc, path: "Work/Plan.notecraft", page: target)),
  ]
  let back = try JSONDecoder().decode(Page.self, from: try JSONEncoder().encode(page))
  #expect(back.links == page.links)
  #expect(try JSONDecoder().decode(Page.self, from: try JSONEncoder().encode(Page())).links == nil)
}

@Test func aCopiedPageKeepsItsOutlineEntryAndItsLinksOnTheCopiedObjects() {
  var notebook = Notebook(pages: [Page(), Page()])
  var original = notebook.pages[0]
  let text = TextBox(origin: Point(10, 10), text: "Chapter one")
  original.texts = [text]
  original.links = [PageLink(anchors: [text.id], target: .web("https://example.com"))]
  notebook.pages[0] = original
  notebook.outline = [OutlineEntry(title: "Chapter one", page: original.id)]

  let copy = InkGestures.duplicatePage(original)
  notebook.insertPageCopy(copy, after: 0)

  #expect(notebook.pages.count == 3)
  #expect(notebook.pages[1].id == copy.id)
  #expect(notebook.outline?.map(\.page) == [original.id, copy.id])
  #expect(notebook.pages[1].links?.first?.anchors == [notebook.pages[1].texts[0].id])
  #expect(notebook.pages[0].links?.first?.anchors == [text.id])
}

@Test func deletingAPageLeavesNoOutlineEntryOrLinkBehind() {
  var kept = Page()
  let text = TextBox(origin: Point(0, 0), text: "kept")
  kept.texts = [text]
  let gone = Page()
  kept.links = [PageLink(anchors: [text.id], target: .page(gone.id))]
  var notebook = Notebook(pages: [kept, gone])
  notebook.outline = [
    OutlineEntry(title: "gone", page: gone.id), OutlineEntry(title: "kept", page: kept.id, level: 1),
  ]
  notebook.pages.remove(at: 1)
  notebook.keepOutlineAndLinksConsistent()
  #expect(notebook.outline?.map(\.title) == ["kept"])
  #expect(notebook.outline?.first?.level == 0)
  #expect(notebook.pages[0].links == nil)
}

@Test func aDamagedOutlineEntryIsDroppedAloneAndTheNotebookStillOpens() throws {
  let page = Page()
  let good = try String(decoding: JSONEncoder().encode(OutlineEntry(title: "Kept", page: page.id)), as: UTF8.self)
  let json = """
    {"id":"\(UUID().uuidString)","title":"Notebook","pages":[\(String(decoding: try JSONEncoder().encode(page), as: UTF8.self))],\
    "revision":3,"outline":[{"id":"not a uuid","title":"Broken","page":"x","level":0},\(good)]}
    """
  let notebook = try JSONDecoder().decode(Notebook.self, from: Data(json.utf8))
  #expect(notebook.title == "Notebook")
  #expect(notebook.outline?.map(\.title) == ["Kept"])
  #expect(notebook.revision == 3)
}

@Test func aLinkWithAnUnknownTargetIsDroppedAloneAndThePageStillOpens() throws {
  let target = UUID()
  let good = String(decoding: try JSONEncoder().encode(PageLink(anchors: [UUID()], target: .page(target))), as: UTF8.self)
  let json = """
    {"paper":\(String(decoding: try JSONEncoder().encode(Paper()), as: UTF8.self)),"links":[\
    {"id":"\(UUID().uuidString)","anchors":[],"target":{"kind":"video","url":"x"}},\(good)]}
    """
  let page = try JSONDecoder().decode(Page.self, from: Data(json.utf8))
  #expect(page.links?.count == 1)
  #expect(page.links?.first?.target.page == target)
}

@Test func anEditPrunesAnchorsOnlyOnTheEditedPage() {
  var first = Page()
  let kept = TextBox(origin: Point(0, 0), text: "a")
  first.texts = [kept]
  first.links = [PageLink(anchors: [kept.id], target: .web("https://example.com"))]
  var second = Page()
  let gone = TextBox(origin: Point(0, 0), text: "b")
  second.links = [PageLink(anchors: [gone.id], target: .web("https://example.org"))]  // anchor not on the page
  var notebook = Notebook(pages: [first, second])
  notebook.keepOutlineAndLinksConsistent(editedPage: 0)
  #expect(notebook.pages[0].links?.count == 1)
  // The second page is not the edited one: its links are left as they are.
  #expect(notebook.pages[1].links?.count == 1)
  notebook.keepOutlineAndLinksConsistent(editedPage: 1)
  #expect(notebook.pages[1].links == nil)
}

// The eraser takes a corner of a word that has a link: the link stays on what is left, also for a word that was
// cut twice, and is gone with the last piece.
@Test func aLinkStaysOnWhatTheEraserLeavesOfItsWord() {
  let word = Stroke(samples: (0...20).map { Sample(point: Point(Double($0) * 10, 50)) }, width: 2)
  let other = Stroke(samples: (0...20).map { Sample(point: Point(Double($0) * 10, 90)) }, width: 2)
  var notebook = Notebook(title: "t")
  notebook.pages[0].strokes = [word, other]
  notebook.pages[0].links = [PageLink(anchors: [word.id], target: .web("https://example.org"))]
  func erase(_ from: Point, _ to: Point) {
    let before = notebook.pages[0].strokes
    let after = Editing.erase(
      strokes: before, along: [from, to], radius: 8, mode: .precision, highlighterOnly: false)
    notebook.pages[0].strokes = after
    notebook.pages[0].carryLinks(StrokePieces(from: before, to: after))
    notebook.keepOutlineAndLinksConsistent(editedPage: 0)
  }
  erase(Point(63, 40), Point(63, 100))
  let pieces = notebook.pages[0].strokes.filter { $0.samples[0].point.y == 50 }.map(\.id)
  #expect(pieces.count == 2)
  #expect(Set(notebook.pages[0].links?.first?.anchors ?? []) == Set(pieces), "not on the other word")
  erase(Point(140, 45), Point(140, 55))
  #expect(notebook.pages[0].links?.first?.anchors.count == 3)
  notebook.pages[0].strokes.removeAll { $0.samples[0].point.y == 50 }
  notebook.keepOutlineAndLinksConsistent(editedPage: 0)
  #expect(notebook.pages[0].links == nil)
}
