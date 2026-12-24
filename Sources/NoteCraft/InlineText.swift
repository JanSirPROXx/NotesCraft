import NoteCraftCore
import SwiftUI

// A text box being typed straight onto the page. It is committed to the notebook only when the
// user finishes, so typing never touches the undo history or re-renders the page.
struct InlineText: Equatable {
  var id: UUID?
  var origin: Point
  var text = ""
  var size: Double
  var width: Double
  var color: InkColor
  // Formatting of `text` (TextFormatting.swift); nil for plain text.
  var runs: [TextRun]? = nil
  var paragraphs: [TextParagraph]? = nil
  var fontName: String? = nil
  var alignment: String? = nil

  // The box as it would be on the page. One that is new has no id yet; it always gets the same one here, so two
  // equal drafts are equal boxes.
  var box: TextBox {
    var box = TextBox(origin: origin, text: text)
    box.id = id ?? Self.newID
    box.size = size
    box.boxWidth = width
    box.color = color
    box.runs = runs
    box.paragraphs = paragraphs
    box.fontName = fontName
    box.alignment = alignment
    return box
  }
  private static let newID = UUID()
}

struct InlineTextEditor: View {
  @Binding var draft: InlineText
  let scale: Double
  let offset: Point
  // Width of the page, nil on a whiteboard, which has no edge.
  let pageWidth: Double?
  let onDone: () -> Void
  let onDelete: () -> Void
  let onMore: () -> Void
  @FocusState private var focused: Bool
  @State private var palette = false
  #if canImport(UIKit)
    @State private var commands = RichTextCommands()
  #endif

  private var fieldWidth: CGFloat { max(64, draft.width * scale) }
  private var top: CGFloat { draft.origin.y * scale + offset.y }
  private var left: CGFloat { draft.origin.x * scale + offset.x }

  private var toolbar: some View {
    HStack(spacing: 2) {
      Button {
        draft.size = max(8, draft.size - 2)
      } label: { Symbol("textformat.size.smaller").hitTarget(width: 40, height: 40) }
        .accessibilityLabel("Smaller text")
      Button {
        draft.size = min(120, draft.size + 2)
      } label: { Symbol("textformat.size.larger").hitTarget(width: 40, height: 40) }
        .accessibilityLabel("Larger text")
      Button {
        palette = true
      } label: {
        Circle().fill(draft.color.swiftUI).frame(width: 22, height: 22)
          .overlay(Circle().stroke(Color.white.opacity(0.6), lineWidth: 1.5))
          .hitTarget(width: 40, height: 40)
      }
      .accessibilityLabel("Text color")
      .popover(isPresented: $palette) {
        ColorPalette(color: $draft.color).presentationCompactAdaptation(.popover)
      }
      Button(action: onMore) {
        Symbol("slider.horizontal.3").hitTarget(width: 40, height: 40)
      }.accessibilityLabel("More text options")
      Button(role: .destructive, action: onDelete) {
        Symbol("trash").hitTarget(width: 40, height: 40)
      }.accessibilityLabel("Delete text")
      Button(action: onDone) {
        Symbol("checkmark").fontWeight(.semibold).hitTarget(width: 40, height: 40)
      }.accessibilityLabel("Done editing text")
    }
    .font(.theme(17)).buttonStyle(.plain).foregroundStyle(Color.theme(.quickBarText))
    .padding(.horizontal, 6)
    .background(Color.theme(.quickBar), in: Capsule())
    .fixedSize()
  }

  #if canImport(UIKit)
    // Styles and lists for the selection or the line of the caret; a button shows what is on there.
    private func formatButton(
      _ symbol: String, _ label: LocalizedStringKey, on: Bool, action: @escaping () -> Void
    ) -> some View {
      Button(action: action) {
        Symbol(symbol).hitTarget(width: 40, height: 40)
          .foregroundStyle(on ? Color.theme(.accentText) : Color.theme(.quickBarText))
          .background(on ? Color.theme(.accent) : .clear, in: RoundedRectangle(cornerRadius: 8))
      }
      .accessibilityLabel(label)
      .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var formatBar: some View {
      HStack(spacing: 2) {
        formatButton("bold", "Bold", on: commands.style.contains(.bold)) { commands.toggle(.bold) }
        formatButton("italic", "Italic", on: commands.style.contains(.italic)) { commands.toggle(.italic) }
        formatButton("underline", "Underline", on: commands.style.contains(.underline)) {
          commands.toggle(.underline)
        }
        formatButton("strikethrough", "Strikethrough", on: commands.style.contains(.strikethrough)) {
          commands.toggle(.strikethrough)
        }
        formatButton("list.bullet", "Bullet list", on: commands.kind == .bullet) { commands.setKind(.bullet) }
        formatButton("list.number", "Numbered list", on: commands.kind == .number) { commands.setKind(.number) }
        formatButton(
          "checklist", "Check list", on: commands.kind == .checkOpen || commands.kind == .checkDone
        ) { commands.setKind(.checkOpen) }
      }
      .font(.theme(17)).buttonStyle(.plain)
      .padding(.horizontal, 6)
      .background(Color.theme(.quickBar), in: Capsule())
      .fixedSize()
    }
  #endif

  // Two rows of 40 points with the space between and below them.
  private static let barsHeight: CGFloat = 92
  private static let barsWidth: CGFloat = 304

  private var bars: some View {
    VStack(alignment: .leading, spacing: 6) {
      toolbar
      #if canImport(UIKit)
        formatBar
      #endif
    }
    // A box near the right edge has its bars further left, where they can be reached.
    .offset(x: min(0, (pageWidth ?? .infinity) * scale - max(0, left - 6) - Self.barsWidth))
  }

  var body: some View {
    // The bars sit above the box, or below it when the box is at the top edge of the page.
    let barsAbove = top > Self.barsHeight + 12
    VStack(alignment: .leading, spacing: 6) {
      if barsAbove { bars }
      #if canImport(UIKit)
        RichTextField(draft: $draft, scale: scale, width: fieldWidth + 12, commands: commands)
          .fixedSize()
          .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.blue, lineWidth: 1.5))
      #else
        TextField("Type here", text: $draft.text, axis: .vertical)
          .font(.system(size: max(10, draft.size * scale)))
          .foregroundStyle(draft.color.swiftUI)
          .tint(.blue)
          .focused($focused)
          .lineLimit(1...12)
          .frame(width: fieldWidth, alignment: .leading)
          .padding(.horizontal, 6).padding(.vertical, 4)
          .background(Color.white.opacity(0.97), in: RoundedRectangle(cornerRadius: 4))
          .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.blue, lineWidth: 1.5))
          .accessibilityIdentifier("inlineTextField")
      #endif
      if !barsAbove { bars }
    }
    .offset(x: max(0, left - 6), y: barsAbove ? max(0, top - 4 - Self.barsHeight) : max(0, top - 4))
    .onAppear { focused = true }
  }
}
