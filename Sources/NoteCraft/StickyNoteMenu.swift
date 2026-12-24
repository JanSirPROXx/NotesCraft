import NoteCraftCore
import SwiftUI

// The menu of selected sticky notes: the five paper colours and fold or open. A swatch names its
// colour for VoiceOver; the fold button says what it does.
struct StickyNotePaperMenu: View {
  let notes: [StickyNote]
  var onColor: (InkColor) -> Void
  var onFold: (Bool) -> Void

  private static let names: [String] = [
    tr("Yellow"), tr("Pink"), tr("Blue"), tr("Green"), tr("Orange"),
  ]

  var body: some View {
    let folded = notes.allSatisfy(\.isFolded)
    VStack(alignment: .leading, spacing: 12) {
      Text("Note paper").font(.theme(.headline))
      HStack(spacing: 10) {
        ForEach(Array(StickyNote.colors.enumerated()), id: \.offset) { index, color in
          Button {
            onColor(color)
          } label: {
            Circle().fill(color.swiftUI).frame(width: 30, height: 30)
              .overlay(Circle().stroke(Color.theme(.quickBarText).opacity(0.4), lineWidth: 1))
              .frame(width: 44, height: 44)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel(Self.names[index])
        }
      }
      Button {
        onFold(!folded)
      } label: {
        Label(folded ? tr("Open note") : tr("Fold note"), systemImage: Icon.name("rectangle.compress.vertical"))
          .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
          .padding(.horizontal, 10)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(folded ? tr("Open note") : tr("Fold note"))
    }
    .padding(14)
    .frame(width: 260)
  }
}
