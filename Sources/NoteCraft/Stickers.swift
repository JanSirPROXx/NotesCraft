import NoteCraftCore
import SwiftUI

// What the elements tool inserts when the page is tapped.
enum StickerChoice: Equatable {
  case vector(ShapeKind)
  case emoji(String)
  case clip(UUID)
}

enum StickerCatalog {
  static let emoji = [
    "😀", "😂", "😍", "🤔", "😎", "🥳", "👍", "👏", "🙌", "💪", "❤️", "💔", "⭐️", "🌟", "✅", "❌", "❗️",
    "❓", "💡", "📌", "📎", "🔥", "🎉", "🎯", "🚀", "📚", "✏️", "📝", "🔔", "⏰", "🏆", "💯", "🌈", "☀️",
    "🌙", "🍀", "🎵", "📷",
  ]
}

// Outline preview of a shape or sticker for palettes.
struct ShapeIcon: View {
  let kind: ShapeKind
  var equalSides = false
  var ink: InkColor = InkColor(red: 1, green: 1, blue: 1)

  var body: some View {
    Canvas { context, size in
      context.withCGContext { c in
        var reference = kind.defaultSize
        if equalSides { reference.y = reference.x }
        let scale = (min(size.width, size.height) - 10) / max(reference.x, reference.y)
        let spec = ShapeSpec(
          kind: kind, center: Point(size.width / 2, size.height / 2),
          width: reference.x * scale, height: kind.isLinear ? 0 : reference.y * scale)
        PageRenderer.stroke(
          kind.isSticker
            ? .sticker(spec) : .shape(spec, color: ink, width: 2), in: c)
      }
    }
  }
}

struct ShapeChoice: Hashable {
  var kind: ShapeKind
  var equalSides = false

  static let choices = ShapeKind.shapes.flatMap { kind in
    let preset = ShapeChoice(kind: kind)
    return kind == .rectangle || kind == .ellipse
      ? [preset, ShapeChoice(kind: kind, equalSides: true)] : [preset]
  }

  var title: String {
    if equalSides { return kind == .rectangle ? tr("Square") : tr("Circle") }
    return kind.title
  }
}

struct ShapePalette: View {
  @Binding var selection: ShapeChoice?
  var onNote: () -> Void = {}
  var onPick: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Shapes").font(.theme(.headline))
      Button(action: onNote) {
        Label("Sticky note", systemImage: Icon.name("note.text"))
          .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
          .padding(.horizontal, 10)
          .contentShape(Rectangle())
      }.buttonStyle(.plain)
      Button {
        selection = nil
        onPick()
      } label: {
        Label("Freehand (snaps to exact shapes)", systemImage: Icon.name("scribble"))
          .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
          .padding(.horizontal, 10)
          .background(
            selection == nil ? Color.theme(.accent).opacity(0.18) : .clear,
            in: RoundedRectangle(cornerRadius: .corner(8))
          )
          .contentShape(Rectangle())
      }.buttonStyle(.plain)
      LazyVGrid(columns: Array(repeating: GridItem(.fixed(58), spacing: 8), count: 4), spacing: 8) {
        ForEach(ShapeChoice.choices, id: \.self) { preset in
          Button {
            selection = preset
            onPick()
          } label: {
            ShapeIcon(kind: preset.kind, equalSides: preset.equalSides,
              ink: InkColor(Color.theme(.sheetText)))
              .frame(width: 58, height: 52)
              .background(
                Color.theme(.accent).opacity(selection == preset ? 0.22 : 0.07),
                in: RoundedRectangle(cornerRadius: .corner(8))
              )
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain).accessibilityLabel(preset.title)
        }
      }
      Text("Tap the page to place a shape, or drag to size it. Then drag, stretch or rotate it.")
        .font(.theme(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    .padding(16).frame(width: 290).themedSheet()
  }
}
