import NoteCraftCore
import SwiftUI
#if canImport(UIKit)
  import UIKit
#elseif canImport(AppKit)
  import AppKit
#endif

// Selection ▸ Convert to text: the selected handwriting is read and shown in a sheet, where the person
// checks it, edits it and then puts it in place of the writing, next to it, or on the clipboard. The
// words the reader is unsure about are underlined, so they are the ones to look at.
enum HandwritingConverter {
  struct Outcome: Sendable {
    // The words in reading order, one array per line.
    var lines: [[HandwrittenWord]] = []
    // The writing that was read: what "Replace handwriting" takes away.
    var ink: [UUID] = []
    var bounds: Rect?
    var color: InkColor = .ink
    var text: String { HandwritingText.plain(lines) }
    var isEmpty: Bool { lines.allSatisfy(\.isEmpty) }
  }

  // The selected writing that is visible: ink under a strip of tape is not read, whatever is selected.
  static func read(page: [Stroke], selection: Set<UUID>, reader: any HandwritingRecognizing) async throws -> Outcome {
    let chosen = Handwriting.visibleWriting(page).filter { selection.contains($0.id) }
    guard !chosen.isEmpty else { return Outcome() }
    let words = try await reader.read(chosen)
    var outcome = Outcome()
    outcome.lines = ReadingOrder.lines(of: words)
    outcome.ink = chosen.map(\.id)
    outcome.color = chosen.first?.color ?? .ink
    let xs = chosen.flatMap { [$0.bounds.x, $0.bounds.x + $0.bounds.width] }
    let ys = chosen.flatMap { [$0.bounds.y, $0.bounds.y + $0.bounds.height] }
    if let minX = xs.min(), let minY = ys.min(), let maxX = xs.max(), let maxY = ys.max() {
      outcome.bounds = Rect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
    return outcome
  }
}

// What the sheet is for: the selection of one page, with the writing of the page for the covers.
struct ConvertRequest: Identifiable {
  let id = UUID()
  let page: [Stroke]
  let selection: Set<UUID>
}

struct HandwritingConvertSheet: View {
  let request: ConvertRequest
  let canCopy: Bool
  let onReplace: (String, HandwritingConverter.Outcome) -> Void
  let onInsert: (String, HandwritingConverter.Outcome) -> Void
  let onClose: () -> Void

  @State private var outcome: HandwritingConverter.Outcome?
  @State private var text = ""
  @State private var failed = false
  @State private var copied = false

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Convert to text").font(.theme(.title2).bold())
      content
    }
    .padding(28).frame(maxWidth: 560, maxHeight: .infinity, alignment: .top).themedSheet()
    .presentationDetents([.medium, .large])
    .task { await load() }
  }

  @ViewBuilder private var content: some View {
    if let outcome, !outcome.isEmpty {
      ReadingTextView(text: $text, lines: outcome.lines)
        .frame(minHeight: 140, maxHeight: .infinity)
        .background(Color.theme(.surfaceRaised), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityIdentifier("convertText")
      Text("Underlined words were read unsure. Check them before you use the text.")
        .font(.theme(.caption)).foregroundStyle(.secondary)
      actions(outcome)
    } else if outcome != nil || failed {
      Text("Nothing could be read in this selection. Write larger or more clearly, or select the writing again.")
        .font(.theme(.callout)).foregroundStyle(.secondary).accessibilityIdentifier("convertNothing")
      HStack { Spacer(); Button("Close") { onClose() }.buttonStyle(.themedProminent) }
    } else {
      HStack(spacing: 10) {
        ProgressView()
        Text("Reading the handwriting…").font(.theme(.callout)).foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity, minHeight: 120).accessibilityIdentifier("convertReading")
    }
  }

  @ViewBuilder private func actions(_ outcome: HandwritingConverter.Outcome) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Button {
        onReplace(text, outcome)
      } label: {
        Text("Replace handwriting").frame(maxWidth: .infinity)
      }
      .buttonStyle(.themedProminent).disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      .accessibilityIdentifier("convertReplace")
      HStack(spacing: 20) {
        Button("Insert next to it") { onInsert(text, outcome) }
          .accessibilityIdentifier("convertInsert")
        Spacer(minLength: 0)
        if canCopy {
          Button(copied ? "Copied" : "Copy") {
            Pasteboard.copy(text)
            copied = true
          }.accessibilityIdentifier("convertCopy")
        }
        Button("Cancel") { onClose() }.accessibilityIdentifier("convertCancel")
      }
      .frame(minHeight: 44).tint(Color.theme(.accent))
    }
  }

  private func load() async {
    guard outcome == nil else { return }
    let page = request.page, selection = request.selection
    let reader = HandwritingIndex.shared.reader
    do {
      let result = try await Task.detached(priority: .userInitiated) {
        try await HandwritingConverter.read(page: page, selection: selection, reader: reader)
      }.value
      outcome = result
      text = result.text
    } catch {
      failed = true
    }
  }
}

// The text as it is read, with the unsure words underlined. Editing keeps the marks of the words that stay.
#if canImport(UIKit)
  struct ReadingTextView: UIViewRepresentable {
    @Binding var text: String
    let lines: [[HandwrittenWord]]

    func makeUIView(context: Context) -> UITextView {
      let view = UITextView()
      view.backgroundColor = .clear
      view.font = .preferredFont(forTextStyle: .body)
      view.adjustsFontForContentSizeCategory = true
      view.isScrollEnabled = true
      view.textContainerInset = UIEdgeInsets(top: 12, left: 10, bottom: 12, right: 10)
      view.delegate = context.coordinator
      view.attributedText = Self.attributed(lines)
      view.typingAttributes = [.font: UIFont.preferredFont(forTextStyle: .body), .foregroundColor: UIColor.label]
      view.accessibilityLabel = tr("Text that was read")
      return view
    }
    func updateUIView(_ view: UITextView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, UITextViewDelegate {
      let text: Binding<String>
      init(text: Binding<String>) { self.text = text }
      func textViewDidChange(_ view: UITextView) { text.wrappedValue = view.text }
    }

    static func attributed(_ lines: [[HandwrittenWord]]) -> NSAttributedString {
      let font = UIFont.preferredFont(forTextStyle: .body)
      let plain: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.label]
      let result = NSMutableAttributedString()
      for (lineIndex, line) in lines.enumerated() {
        if lineIndex > 0 { result.append(NSAttributedString(string: "\n", attributes: plain)) }
        for (wordIndex, word) in line.enumerated() {
          if wordIndex > 0 { result.append(NSAttributedString(string: " ", attributes: plain)) }
          var attributes = plain
          if !word.sure {
            attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue
            attributes[.underlineColor] = UIColor.systemOrange
          }
          result.append(NSAttributedString(string: word.text, attributes: attributes))
        }
      }
      return result
    }
  }
#else
  struct ReadingTextView: View {
    @Binding var text: String
    let lines: [[HandwrittenWord]]
    var body: some View {
      TextEditor(text: $text)
    }
  }
#endif

// Copying leaves the app, so it is only offered where export is allowed (the caller checks).
enum Pasteboard {
  static func copy(_ text: String) {
    #if canImport(UIKit)
      UIPasteboard.general.string = text
    #elseif canImport(AppKit)
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(text, forType: .string)
    #endif
  }
}
