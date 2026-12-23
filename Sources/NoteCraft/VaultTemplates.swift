import NoteCraftCore
import SwiftUI

// Templates in the library: the `Templates` folder at the root of the storage, saving a notebook into
// it and starting a new notebook from one. The work is in `TemplateStore` (Core, off the main actor);
// this only connects it to the storage the person has open.
extension VaultController {
  // The templates the storage holds, or none while no storage is chosen.
  func templates() async -> [TemplateEntry] {
    guard let root else { return [] }
    return await TemplateStore.shared.list(in: TemplateStore.folder(in: root))
  }

  // Saves `package` as a template and shows the Templates folder if the library is on screen.
  @discardableResult
  func saveTemplate(
    _ package: NotebookPackage, title: String, keepHandwriting: Bool,
    conflict: TemplateNameConflict
  ) async throws -> URL {
    guard let root else { throw VaultOperationError.invalidDestination }
    let url = try await TemplateStore.shared.save(
      package, title: title, in: TemplateStore.folder(in: root),
      keepHandwriting: keepHandwriting, conflict: conflict)
    await refresh()
    return url
  }

  // A new notebook from a template, dated, in the folder the person is in; the notebook opens.
  func createNotebook(from template: TemplateEntry) async {
    do {
      let fresh = try await TemplateStore.shared.newNotebook(from: template)
      await create(from: fresh)
    } catch { self.error = error.localizedDescription }
  }
}
