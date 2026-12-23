import NoteCraftCore
import SwiftUI

// The copies a failed save or a departure left behind. Restore saves one as a new document beside the
// original; Delete asks first, because nothing is deleted without the person's word.
struct RecoverySheet: View {
  let vault: VaultController
  private let copies = RecoveryCopies.shared
  @State private var toDelete: RecoveryCopy?

  var body: some View {
    NavigationStack {
      List {
        Section {
          ForEach(copies.offered) { copy in
            row(copy)
          }
        } footer: {
          Text(
            """
            NotesCraft kept these because a save failed or the app was left with unsaved changes. \
            Restoring saves a copy next to the original, which is never changed. A copy stays until \
            you restore or delete it.
            """)
        }
      }
      .navigationTitle(tr("Recovered writing"))
      #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { copies.offerVisible = false }
        }
      }
      .confirmationDialog(
        tr("Delete this copy?"),
        isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }),
        titleVisibility: .visible
      ) {
        Button("Delete", role: .destructive) {
          if let copy = toDelete { Task { await copies.delete(copy) } }
          toDelete = nil
        }
        Button("Cancel", role: .cancel) { toDelete = nil }
      } message: {
        Text("The writing in this copy cannot be recovered after it is deleted.")
      }
    }
    .themedSheet()
  }

  private func row(_ copy: RecoveryCopy) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(copy.info?.title ?? tr("Recovered document")).font(.theme(.headline))
      Text(copy.modified.formatted(date: .abbreviated, time: .shortened))
        .font(.theme(13)).foregroundStyle(Color.theme(.textSecondary))
      HStack(spacing: 12) {
        Button("Restore") { Task { await copies.restore(copy, vault: vault) } }
          .buttonStyle(.themedProminent(horizontal: 16, vertical: 8))
          .accessibilityIdentifier("recoveryRestore")
        Button("Delete", role: .destructive) { toDelete = copy }
          .accessibilityIdentifier("recoveryDelete")
      }
    }
    .padding(.vertical, 4)
  }
}
