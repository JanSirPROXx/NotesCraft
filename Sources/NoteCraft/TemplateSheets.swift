import NoteCraftCore
import SwiftUI

// "Save as template": the name, what is kept (the empty form or the handwriting too), and what happens
// when a template of that name is already there. Nothing is overwritten without a choice here.
struct SaveTemplateSheet: View {
  let vault: VaultController
  // The notebook as it is now: the open document, or the file read from disk for the library.
  let source: @MainActor () async throws -> NotebookPackage
  @Environment(\.dismiss) private var dismiss
  @State private var name: String
  @State private var keepHandwriting = false
  @State private var saving = false
  @State private var nameTaken = false
  @State private var failure: String?

  init(
    vault: VaultController, title: String,
    source: @escaping @MainActor () async throws -> NotebookPackage
  ) {
    self.vault = vault
    self.source = source
    _name = State(initialValue: title)
  }

  private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      Text("Save as template").font(.theme(.title2).bold())
      TextField("Name", text: $name).textFieldStyle(.roundedBorder)
        .accessibilityIdentifier("templateName")
      Picker("Contents", selection: $keepHandwriting) {
        Text("Empty form").tag(false)
        Text("Keep handwriting").tag(true)
      }
      .pickerStyle(.segmented)
      .accessibilityIdentifier("templateContents")
      Text(keepHandwriting ? tr("Everything on the pages is kept, including the handwriting.") : tr("The handwriting is removed. Backgrounds, text boxes, pictures and PDF pages stay."))
        .font(.theme(.caption)).foregroundStyle(.secondary)
      Text("The template is saved in the Templates folder of this storage.")
        .font(.theme(.caption)).foregroundStyle(.secondary)
      if let failure { Text(failure).font(.theme(.caption)).foregroundStyle(.red) }
      HStack {
        Button("Cancel") { dismiss() }
        Spacer()
        Button("Save") { save(.ask) }
          .buttonStyle(.themedProminent)
          .disabled(trimmedName.isEmpty || saving)
          .accessibilityIdentifier("saveTemplate")
      }
    }
    .padding(28).frame(minWidth: 360, idealWidth: 420).themedSheet()
    .alert(tr("A template with this name exists"), isPresented: $nameTaken) {
      Button("Replace", role: .destructive) { save(.replace) }
      Button("Keep both") { save(.keepBoth) }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("The template “\(trimmedName)” is overwritten if you replace it. Keep both saves this one as a copy.")
    }
  }

  private func save(_ conflict: TemplateNameConflict) {
    guard !saving else { return }
    saving = true
    failure = nil
    let title = trimmedName
    let keep = keepHandwriting
    Task {
      defer { saving = false }
      do {
        let package = try await source()
        try await vault.saveTemplate(
          package, title: title, keepHandwriting: keep, conflict: conflict)
        dismiss()
      } catch TemplateError.nameTaken {
        nameTaken = true
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

// The templates of the storage, as a row at the top of the New notebook sheet. The list is read off
// the main actor, so the sheet opens at once and the row fills in; a template that iCloud is still
// bringing down is shown but cannot be used yet.
struct YourTemplates: View {
  let vault: VaultController
  let onPick: (TemplateEntry) -> Void
  @State private var entries: [TemplateEntry]?

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Your templates").font(.theme(.headline))
      if let entries {
        if entries.isEmpty {
          Text(
            "Templates sit in the Templates folder, so a shared OneDrive or iCloud folder shares them with your team."
          )
          .font(.theme(.caption)).foregroundStyle(.secondary)
        } else {
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
              ForEach(entries) { entry in
                Button {
                  onPick(entry)
                } label: {
                  VStack(spacing: 6) {
                    VaultCover(entry: entry.vaultEntry).frame(width: 96, height: 120)
                    Text(entry.title).font(.theme(.caption)).lineLimit(2).multilineTextAlignment(
                      .center
                    ).frame(width: 96)
                    if !entry.ready {
                      Text("Downloading from iCloud…").font(.theme(.caption2)).foregroundStyle(
                        .secondary
                      ).frame(width: 96)
                    }
                  }
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!entry.ready)
                .accessibilityLabel(entry.title)
                .accessibilityIdentifier("yourTemplate")
              }
            }
          }
        }
      } else {
        ProgressView().frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .task { entries = await vault.templates() }
  }
}
