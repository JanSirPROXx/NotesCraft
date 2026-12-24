import NoteCraftCore

// The library's way into the study: one notebook from its menu, or every due card of all documents with a record
// on this device. Notebooks are read one after the other off the main actor (`PackageStore` is an actor); a
// document that cannot be read (missing, or not downloaded from iCloud Drive) is skipped without an error.
extension StudySession {
  @MainActor static func forEntry(_ entry: VaultEntry, vault: VaultController, cramming: Bool) async -> StudySession {
    let store = StudyIndex.shared.store
    guard let package = try? await vault.packages.read(from: entry.url) else {
      return .empty(store: store)
    }
    let storage = vault.activeStorageID?.uuidString
    let source = StudySource(
      notebook: package.notebook, assets: package.assets,
      path: StudyPath.relative(entry.url, root: vault.root), storage: storage,
      isGone: StudySource.gone(root: vault.root, storage: storage, storages: storageIDs(vault)))
    return await make(source, cramming: cramming, store: store)
  }

  @MainActor static func allDocuments(vault: VaultController, cramming: Bool) async -> StudySession {
    let store = StudyIndex.shared.store
    guard let root = vault.root else { return .empty(store: store) }
    return await makeAll(
      root: root, packages: vault.packages, store: store, storage: vault.activeStorageID?.uuidString,
      cramming: cramming)
  }
}

// The ids of the storage folders the app knows now.
@MainActor private func storageIDs(_ vault: VaultController) -> Set<String> {
  Set(vault.storages.map { $0.id.uuidString })
}
