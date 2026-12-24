import Foundation

// The table of contents a person keeps for a notebook. Entries point at pages by page id, so a page that
// is moved keeps its entry; the entry order is the order of the outline. Levels run from 0 (top) to 2.
// Stored as the optional `outline` key of the notebook (see docs/FORMAT.md): older builds ignore it.
public struct OutlineEntry: Codable, Equatable, Identifiable, Sendable {
  public static let maxLevel = 2
  public var id = UUID()
  public var title: String
  public var page: UUID
  public var level: Int

  public init(title: String, page: UUID, level: Int = 0) {
    self.title = title
    self.page = page
    self.level = min(max(level, 0), Self.maxLevel)
  }
}

public enum Outline {
  // A title that is never empty; a page without text gets "Page N" (N is its place, counted from 1).
  public static func proposedTitle(firstText: String?, pageNumber: Int) -> String {
    let trimmed = (firstText ?? "")
      .split(whereSeparator: { $0.isNewline })
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .first(where: { !$0.isEmpty })
    if let trimmed, !trimmed.isEmpty { return String(trimmed.prefix(80)) }
    return coreText("Page \(pageNumber)")
  }

  // A cleaned title: no line breaks, no surrounding space, never empty, at most 120 characters.
  public static func cleanTitle(_ raw: String, fallback: String) -> String {
    let flat = raw.split(whereSeparator: { $0.isNewline }).joined(separator: " ")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if flat.isEmpty { return fallback }
    return String(flat.prefix(120))
  }

  // Keeps levels sane: the first entry is top level, and no entry is more than one level deeper than the one
  // before it. Out-of-range levels are clamped. Returns the normalised list.
  public static func normalised(_ entries: [OutlineEntry]) -> [OutlineEntry] {
    var result = entries
    var previous = -1
    for index in result.indices {
      var level = min(max(result[index].level, 0), OutlineEntry.maxLevel)
      if level > previous + 1 { level = previous + 1 }
      result[index].level = level
      previous = level
    }
    return result
  }

  // Adds an entry for a page. A page that already has an entry keeps it (returns nil). The new entry goes
  // after the last entry whose page comes before `page` in the notebook, otherwise at the end.
  public static func adding(
    _ entries: [OutlineEntry], page: Page.ID, title: String, pageOrder: [Page.ID], level: Int = 0
  ) -> [OutlineEntry]? {
    guard !entries.contains(where: { $0.page == page }) else { return nil }
    let entry = OutlineEntry(title: title, page: page, level: level)
    // Positions are looked up once: a long notebook has hundreds of pages and entries.
    var positions: [Page.ID: Int] = [:]
    positions.reserveCapacity(pageOrder.count)
    for (i, id) in pageOrder.enumerated() where positions[id] == nil { positions[id] = i }
    let position = positions[page] ?? pageOrder.count
    var insertAt = entries.count
    for (index, existing) in entries.enumerated() {
      if let at = positions[existing.page], at > position {
        insertAt = index
        break
      }
    }
    var result = entries
    result.insert(entry, at: insertAt)
    return normalised(result)
  }

  // Renames an entry. An empty title falls back to the page's name, so the outline never has a blank line.
  public static func renaming(_ entries: [OutlineEntry], id: OutlineEntry.ID, to title: String, pageNumber: Int)
    -> [OutlineEntry]
  {
    var result = entries
    guard let index = result.firstIndex(where: { $0.id == id }) else { return entries }
    result[index].title = cleanTitle(title, fallback: coreText("Page \(pageNumber)"))
    return result
  }

  // Moves entries (as List does) and normalises the levels afterwards.
  public static func moving(_ entries: [OutlineEntry], from offsets: IndexSet, to destination: Int)
    -> [OutlineEntry]
  {
    var result = entries
    let moved = offsets.sorted().map { result[$0] }
    for index in offsets.sorted(by: >) where index < result.count { result.remove(at: index) }
    let shift = offsets.filter { $0 < destination }.count
    result.insert(contentsOf: moved, at: min(max(destination - shift, 0), result.count))
    return normalised(result)
  }

  // Changes an entry's level by `delta` (-1 outdents, +1 indents), within the allowed range and the rule above.
  public static func changingLevel(_ entries: [OutlineEntry], id: OutlineEntry.ID, by delta: Int)
    -> [OutlineEntry]
  {
    var result = entries
    guard let index = result.firstIndex(where: { $0.id == id }) else { return entries }
    result[index].level = min(max(result[index].level + delta, 0), OutlineEntry.maxLevel)
    return normalised(result)
  }

  // Removes an entry. Its sub-entries stay, one level up, so the list is still a list.
  public static func removing(_ entries: [OutlineEntry], id: OutlineEntry.ID) -> [OutlineEntry] {
    guard let index = entries.firstIndex(where: { $0.id == id }) else { return entries }
    var result = entries
    let level = result[index].level
    result.remove(at: index)
    for next in index..<result.count where result[next].level > level {
      result[next].level -= 1
    }
    return normalised(result)
  }

  // A page was deleted: its entry goes too (see `removing`).
  public static func pagesRemoved(_ entries: [OutlineEntry], removed: Set<Page.ID>) -> [OutlineEntry] {
    var result = entries
    while let index = result.firstIndex(where: { removed.contains($0.page) }) {
      result = removing(result, id: result[index].id)
    }
    return result
  }

  // A page was duplicated: the copy gets its own entry directly after the original's entry, with the same title
  // and level, when the original had one. Otherwise the outline is unchanged.
  public static func pageDuplicated(_ entries: [OutlineEntry], original: Page.ID, copy: Page.ID)
    -> [OutlineEntry]
  {
    guard let index = entries.firstIndex(where: { $0.page == original }) else { return entries }
    var result = entries
    let source = entries[index]
    result.insert(OutlineEntry(title: source.title, page: copy, level: source.level), at: index + 1)
    return normalised(result)
  }

  // Entries whose page is in `pages`, in outline order: what the page sidebar and the navigator show.
  public static func resolved(_ entries: [OutlineEntry], pages: [Page.ID]) -> [(entry: OutlineEntry, index: Int)] {
    var positions: [Page.ID: Int] = [:]
    positions.reserveCapacity(pages.count)
    for (i, id) in pages.enumerated() where positions[id] == nil { positions[id] = i }
    return entries.compactMap { entry in
      guard let index = positions[entry.page] else { return nil }
      return (entry, index)
    }
  }
}
