import NoteCraftCore
import SwiftUI

#if canImport(UIKit)
  import UIKit

  // The format bar and the text view it works on. What the bar shows as switched on follows the caret.
  @MainActor @Observable final class RichTextCommands {
    @ObservationIgnored weak var view: RichTextView?
    private(set) var style: TextStyle = []
    private(set) var kind: ParagraphKind?

    func toggle(_ style: TextStyle) { view?.toggle(style) }
    func setKind(_ kind: ParagraphKind) { view?.toggleKind(kind) }

    fileprivate func show(_ style: TextStyle, _ kind: ParagraphKind?) {
      if self.style != style { self.style = style }
      if self.kind != kind { self.kind = kind }
    }
  }

  // The text view of a text box on the page. It holds the plain text of `box`; the styles and lists are kept in
  // `box` and painted on the text after every change, and the markers of lists are small views beside the lines.
  // They are not part of the text, so the caret never stands in one.
  @MainActor final class RichTextView: UITextView {
    private(set) var box = TextBox(origin: Point(0, 0), text: "")
    private var scale = 1.0
    // What typing changes next, told by `shouldChangeTextIn`.
    fileprivate var pendingEdit: (range: Range<Int>, text: String)?
    // The style chosen with nothing selected: the next character gets it.
    private var typingStyle: (style: TextStyle, at: Int)?
    private var markers: [UIButton] = []
    private let placeholder = UILabel()
    fileprivate weak var commands: RichTextCommands?
    fileprivate var onChange: ((TextBox) -> Void)?

    // `UITextView(usingTextLayoutManager: false)` makes the view without running the initial values of a Swift
    // subclass, so the layout that also draws the page (TextKit 1, lines break at the same place) is put together
    // here.
    private let ownStorage = NSTextStorage()
    init() {
      let layout = NSLayoutManager()
      let container = NSTextContainer(size: CGSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
      container.widthTracksTextView = true
      container.lineFragmentPadding = 0
      ownStorage.addLayoutManager(layout)
      layout.addTextContainer(container)
      super.init(frame: .zero, textContainer: container)
    }
    required init?(coder: NSCoder) { nil }

    private var scaled: TextBox {
      var result = box
      result.size = max(4, box.size * scale)
      return result
    }
    private var caret: Range<Int> { selectedRange.location..<(selectedRange.location + selectedRange.length) }

    // The box from outside. The text itself is only replaced when it is another one, so a new size or color
    // leaves the caret and the undo history alone.
    fileprivate func load(_ new: TextBox, scale: Double) {
      let other = !new.text.utf16.elementsEqual(text.utf16)
      box = new
      self.scale = scale
      if other {
        text = new.text
        typingStyle = nil
      }
      restyle()
    }

    // MARK: painting

    // Attributes are not edits of the text: the undo history does not see them.
    private func restyle() {
      // While a character is being composed (an accent, Chinese, Japanese) the text belongs to the keyboard.
      guard markedTextRange == nil else { return }
      let built = TextBoxText.attributed(scaled, markers: false)
      if built.length == textStorage.length {
        textStorage.beginEditing()
        built.enumerateAttributes(in: NSRange(location: 0, length: built.length)) { attributes, range, _ in
          textStorage.setAttributes(attributes, range: range)
        }
        textStorage.endEditing()
      }
      caretMoved()
      invalidateIntrinsicContentSize()
      setNeedsLayout()
    }

    // The next character looks like the bar says, and an empty list item is already indented.
    fileprivate func caretMoved() {
      if let typing = typingStyle, typing.at != selectedRange.location || selectedRange.length > 0 {
        typingStyle = nil
      }
      let style = styleAtSelection()
      typingAttributes = TextBoxText.typingAttributes(scaled, at: selectedRange.location, style: style)
      commands?.show(style, box.paragraphKind(containing: selectedRange.location))
    }

    override func layoutSubviews() {
      super.layoutSubviews()
      let drawn = scaled
      let rows = TextBoxText.rows(drawn).filter { $0.kind != nil }
      while markers.count > rows.count { markers.removeLast().removeFromSuperview() }
      while markers.count < rows.count {
        let marker = UIButton(type: .custom)
        marker.contentHorizontalAlignment = .leading
        marker.addTarget(self, action: #selector(tick), for: .touchUpInside)
        addSubview(marker)
        markers.append(marker)
      }
      let font = TextBoxText.baseFont(drawn)
      let color = UIColor(cgColor: PageRenderer.color(box.color))
      for (marker, row) in zip(markers, rows) {
        guard let start = position(from: beginningOfDocument, offset: row.range.lowerBound) else { continue }
        let line = caretRect(for: start)
        marker.frame = CGRect(
          x: textContainerInset.left, y: line.midY - font.lineHeight / 2, width: row.indent, height: font.lineHeight)
        let title = NSAttributedString(string: row.marker, attributes: [.font: TextBoxText.markerFont(drawn, row), .foregroundColor: color])
        if marker.attributedTitle(for: .normal) != title { marker.setAttributedTitle(title, for: .normal) }
        let isCheckBox = row.kind == .checkOpen || row.kind == .checkDone
        marker.isUserInteractionEnabled = isCheckBox
        marker.isAccessibilityElement = isCheckBox
        marker.accessibilityLabel = isCheckBox ? tr("Check box") : nil
        marker.accessibilityTraits = row.kind == .checkDone ? [.button, .selected] : .button
        marker.tag = row.range.lowerBound
      }
      placeholder.isHidden = !text.isEmpty
      if text.isEmpty {
        placeholder.text = tr("Type here")
        placeholder.font = font
        placeholder.textColor = .placeholderText.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        if placeholder.superview == nil { addSubview(placeholder) }
        let indent = rows.first?.indent ?? 0
        placeholder.frame = CGRect(
          x: textContainerInset.left + indent, y: textContainerInset.top,
          width: max(0, bounds.width - textContainerInset.left - textContainerInset.right - indent),
          height: font.lineHeight)
      }
    }

    // MARK: changes

    // The text is a new one: styles and lists follow. Typing says what it changed; for anything else (dictation,
    // undo, a correction) the difference is looked for.
    fileprivate func textChanged() {
      let new = text ?? ""
      let before = box
      var inserted: Range<Int>?
      if let edit = pendingEdit, edit.range.upperBound <= box.text.utf16.count {
        inserted = box.type(edit.text, over: edit.range)
      }
      pendingEdit = nil
      if inserted == nil || !box.text.utf16.elementsEqual(new.utf16) {
        box = before
        inserted = box.changeText(to: new)
      }
      if let typing = typingStyle, let inserted, !inserted.isEmpty {
        for one in [TextStyle.bold, .italic, .underline, .strikethrough] {
          box.setStyle(one, on: typing.style.contains(one), in: inserted)
        }
      }
      if markedTextRange == nil { typingStyle = nil }
      restyle()
      onChange?(box)
    }

    // Return on an empty item, and Backspace in front of any item, take the marker away. True when they did.
    fileprivate func leavesList(byReturn: Bool) -> Bool {
      guard selectedRange.length == 0, markedTextRange == nil else { return false }
      let caret = selectedRange.location
      guard
        byReturn
          ? box.isEmptyListItem(at: caret)
          : box.paragraphKind(containing: caret) != nil && box.paragraphStart(containing: caret) == caret
      else { return false }
      change { $0.setParagraphKind(nil, containing: caret) }
      return true
    }
    override func deleteBackward() {
      if !leavesList(byReturn: false) { super.deleteBackward() }
    }

    // A change of styles or lists: the text stays, and it can be undone like typing.
    private func change(_ edit: (inout TextBox) -> Void) {
      let before = box
      edit(&box)
      guard box != before else { return }
      registerUndo(to: before)
      restyle()
      onChange?(box)
    }
    private func registerUndo(to old: TextBox) {
      undoManager?.registerUndo(withTarget: self) { view in
        MainActor.assumeIsolated {
          let now = view.box
          guard now.text.utf16.elementsEqual(old.text.utf16) else { return }
          view.box.runs = old.runs
          view.box.paragraphs = old.paragraphs
          view.registerUndo(to: now)
          view.restyle()
          view.onChange?(view.box)
        }
      }
    }

    private func styleAtSelection() -> TextStyle {
      if let typing = typingStyle { return typing.style }
      let units = box.styleUnits()
      let range = caret
      guard range.upperBound <= units.count else { return [] }
      if range.isEmpty { return range.lowerBound > 0 ? units[range.lowerBound - 1] : [] }
      return units[range].reduce(units[range.lowerBound]) { $0.intersection($1) }
    }

    func toggle(_ style: TextStyle) {
      let on = !styleAtSelection().contains(style)
      let range = caret
      if range.isEmpty {
        var next = styleAtSelection()
        if on { next.insert(style) } else { next.remove(style) }
        typingStyle = (next, range.lowerBound)
        caretMoved()
      } else {
        change { $0.setStyle(style, on: on, in: range) }
      }
    }

    // Every line the selection touches becomes an item, or a plain line again when all of them are.
    func toggleKind(_ kind: ParagraphKind) {
      let starts = box.paragraphStarts(in: caret)
      let same = { (present: ParagraphKind?) in
        present == kind || (kind == .checkOpen && present == .checkDone)
      }
      let off = starts.allSatisfy { same(box.paragraphKind(containing: $0)) }
      change { box in
        for start in starts where off || !same(box.paragraphKind(containing: start)) {
          box.setParagraphKind(off ? nil : kind, containing: start)
        }
      }
    }

    @objc private func tick(_ marker: UIButton) {
      change { $0.toggleCheckBox(atParagraph: marker.tag) }
    }

    // MARK: keyboard

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
      switch action {
      case #selector(toggleBoldface(_:)), #selector(toggleItalics(_:)), #selector(toggleUnderline(_:)): true
      default: super.canPerformAction(action, withSender: sender)
      }
    }
    override func toggleBoldface(_ sender: Any?) { toggle(.bold) }
    override func toggleItalics(_ sender: Any?) { toggle(.italic) }
    override func toggleUnderline(_ sender: Any?) { toggle(.underline) }
    override var keyCommands: [UIKeyCommand]? {
      [
        ("b", #selector(toggleBoldface(_:))), ("i", #selector(toggleItalics(_:))),
        ("u", #selector(toggleUnderline(_:))),
      ].map { key, action in
        let command = UIKeyCommand(input: key, modifierFlags: .command, action: action)
        command.wantsPriorityOverSystemBehavior = true
        return command
      }
    }
    // Pasted text takes the look of the place it is pasted at; formatting from elsewhere has no meaning here.
    override func paste(_ sender: Any?) {
      if let string = UIPasteboard.general.string { insertText(string) } else { super.paste(sender) }
    }
  }

  struct RichTextField: UIViewRepresentable {
    @Binding var draft: InlineText
    let scale: Double
    let width: CGFloat
    let commands: RichTextCommands

    // Room around the text inside the frame.
    static let inset = UIEdgeInsets(top: 4, left: 6, bottom: 4, right: 6)

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> RichTextView {
      let view = RichTextView()
      view.delegate = context.coordinator
      view.backgroundColor = UIColor.white.withAlphaComponent(0.97)
      view.layer.cornerRadius = 4
      view.textContainerInset = Self.inset
      view.isScrollEnabled = false
      view.accessibilityIdentifier = "inlineTextField"
      view.tintColor = .systemBlue
      view.keyboardAppearance = .default
      view.commands = commands
      commands.view = view
      view.onChange = { [coordinator = context.coordinator] in coordinator.push($0) }
      view.load(draft.box, scale: scale)
      // The keyboard comes with the box.
      DispatchQueue.main.async { [weak view] in view?.becomeFirstResponder() }
      return view
    }

    // As high as the text at this width.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: RichTextView, context: Context) -> CGSize? {
      let height = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
      return CGSize(width: width, height: max(height, 24))
    }

    func updateUIView(_ view: RichTextView, context: Context) {
      let old = context.coordinator.parent
      context.coordinator.parent = self
      if view.box != draft.box || old.scale != scale { view.load(draft.box, scale: scale) }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
      var parent: RichTextField
      init(parent: RichTextField) { self.parent = parent }

      func push(_ box: TextBox) {
        var draft = parent.draft
        draft.text = box.text
        draft.runs = box.runs
        draft.paragraphs = box.paragraphs
        parent.draft = draft
      }

      func textView(
        _ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText string: String
      ) -> Bool {
        guard let view = textView as? RichTextView else { return true }
        if string == "\n", view.leavesList(byReturn: true) { return false }
        view.pendingEdit = (range.location..<(range.location + range.length), string)
        return true
      }
      func textViewDidChange(_ textView: UITextView) { (textView as? RichTextView)?.textChanged() }
      func textViewDidChangeSelection(_ textView: UITextView) {
        guard let view = textView as? RichTextView, view.text.utf16.elementsEqual(view.box.text.utf16) else { return }
        view.caretMoved()
      }
    }
  }
#endif
