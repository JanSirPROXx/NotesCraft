import NoteCraftCore
import PDFKit
import SwiftUI

// A widget of a PDF form: the page it sits on and its place among that page's annotations.
struct PDFWidgetRef: Hashable, Sendable {
  let page: Int
  let index: Int
  var key: String { "\(page)-\(index)" }
}

struct PDFFormField: Identifiable {
  enum Kind: Equatable { case text, choice, checkbox, radio, signature }
  struct RadioOption: Identifiable, Equatable {
    let ref: PDFWidgetRef
    let label: String
    var id: String { ref.key }
  }

  let id: String
  let name: String
  let kind: Kind
  // Every kind but a radio group: the one widget the field is.
  let ref: PDFWidgetRef?
  let choices: [String]
  var value: String
  var checked: Bool
  // A radio group: every widget of the group, on any page of the document, and the chosen one
  // (its key, empty for none).
  let options: [RadioOption]
  var selection: String
  // A signature field: its widgets on this page, in page space, and whether a drawn signature is
  // to be placed in them when the form is saved.
  let boxes: [Rect]
  var signed = false

  init(
    id: String, name: String, kind: Kind, ref: PDFWidgetRef? = nil, choices: [String] = [],
    value: String = "", checked: Bool = false, options: [RadioOption] = [], selection: String = "",
    boxes: [Rect] = []
  ) {
    self.id = id
    self.name = name
    self.kind = kind
    self.ref = ref
    self.choices = choices
    self.value = value
    self.checked = checked
    self.options = options
    self.selection = selection
    self.boxes = boxes
  }
}

// What a PDF form does, on the PDFKit side. The rules PDFKit leaves to the caller are written
// here and tested in PDFFormsTests:
// - A radio group is every widget with the same field name, whatever page it is on. PDFKit sets
//   the `/AS` of a widget to its own on-state name when `buttonWidgetState` is `.onState`, and
//   the name of that state is `buttonWidgetStateString` (it is not the current state). Setting
//   the string alone changes nothing.
// - Coordinates of a page are the ones the notebook draws with: the media box, mapped to the page
//   size with the page's rotation, and with y running down. A PDF signature field is placed the
//   same way.
@MainActor enum PDFForms {
  static func fields(_ data: Data, pageIndex: Int, dimensions: Point) -> [PDFFormField] {
    guard let document = PDFDocument(data: data), let page = document.page(at: pageIndex) else {
      return []
    }
    var groups: [String: [(ref: PDFWidgetRef, annotation: PDFAnnotation)]] = [:]
    for number in 0..<document.pageCount {
      guard let other = document.page(at: number) else { continue }
      for (index, annotation) in other.annotations.enumerated() where isRadio(annotation) {
        groups[annotation.fieldName ?? "", default: []].append(
          (PDFWidgetRef(page: number, index: index), annotation))
      }
    }
    var result: [PDFFormField] = []
    var listedGroups: Set<String> = []
    for (index, annotation) in page.annotations.enumerated() {
      guard annotation.type == "Widget", !annotation.isReadOnly else { continue }
      let ref = PDFWidgetRef(page: pageIndex, index: index)
      let name = annotation.fieldName ?? tr("Field \(index + 1)")
      if annotation.widgetFieldType == .text {
        result.append(
          PDFFormField(
            id: ref.key, name: name, kind: .text, ref: ref,
            value: annotation.widgetStringValue ?? ""))
      } else if annotation.widgetFieldType == .choice {
        result.append(
          PDFFormField(
            id: ref.key, name: name, kind: .choice, ref: ref, choices: annotation.choices ?? [],
            value: annotation.widgetStringValue ?? ""))
      } else if annotation.widgetFieldType == .button, isCheckbox(annotation) {
        result.append(
          PDFFormField(
            id: ref.key, name: name, kind: .checkbox, ref: ref,
            checked: annotation.buttonWidgetState == .onState))
      } else if isRadio(annotation) {
        let key = annotation.fieldName ?? ""
        guard listedGroups.insert(key).inserted else { continue }
        let members = groups[key] ?? [(ref, annotation)]
        let options = members.enumerated().map { number, member -> PDFFormField.RadioOption in
          // The label is the on-state name of the widget; a widget without one gets a number.
          let name: String? = member.annotation.buttonWidgetStateString
          let label = name.flatMap { $0.isEmpty ? nil : $0 } ?? tr("Option \(number + 1)")
          return PDFFormField.RadioOption(ref: member.ref, label: label)
        }
        let chosen = members.first { $0.annotation.buttonWidgetState == .onState }
        result.append(
          PDFFormField(
            id: "radio-\(key)", name: name, kind: .radio, options: options,
            selection: chosen?.ref.key ?? ""))
      } else if annotation.widgetFieldType == .signature {
        let box = pageRect(annotation.bounds, of: page, dimensions: dimensions)
        result.append(
          PDFFormField(id: ref.key, name: name, kind: .signature, ref: ref, boxes: [box]))
      }
    }
    return result
  }

  // Writes the values of the fields into the PDF. A signature field is not written: a drawn
  // signature is strokes of the page, placed by `strokes(for:signature:)`.
  static func apply(_ fields: [PDFFormField], to data: Data) throws -> Data {
    guard let pdf = PDFDocument(data: data) else { throw PackageError.invalidPackage }
    for field in fields {
      switch field.kind {
      case .text, .choice:
        guard let annotation = try widget(field.ref, in: pdf) else { continue }
        annotation.widgetStringValue = field.value
      case .checkbox:
        guard let annotation = try widget(field.ref, in: pdf) else { continue }
        annotation.buttonWidgetState = field.checked ? .onState : .offState
      case .radio:
        // PDFKit clears the whole group when a widget goes off, so the others go off first and the
        // chosen one is switched on last; in the other order a choice would undo itself.
        for option in field.options where option.id != field.selection {
          guard let annotation = try widget(option.ref, in: pdf) else { continue }
          annotation.buttonWidgetState = .offState
        }
        for option in field.options where option.id == field.selection {
          guard let annotation = try widget(option.ref, in: pdf) else { continue }
          annotation.buttonWidgetState = .onState
        }
      case .signature:
        continue
      }
    }
    guard let result = pdf.dataRepresentation() else { throw PackageError.invalidPackage }
    return result
  }

  // The drawn signature, placed in every signature field the form is signed in, as strokes of the
  // page. The boxes are inset so the ink does not touch the field's border.
  static func strokes(for fields: [PDFFormField], signature: Signature?) -> [Stroke] {
    guard let signature else { return [] }
    return fields.filter { $0.kind == .signature && $0.signed }.flatMap { field in
      field.boxes.flatMap { box in
        SignatureInk.placed(
          signature,
          in: Rect(x: box.x + 2, y: box.y + 2, width: max(1, box.width - 4), height: max(1, box.height - 4)))
      }
    }
  }

  // PDFKit reports a widget's rectangle in the page's own coordinates; the notebook draws a page
  // with `getDrawingTransform` (rotation included) and y running down. The rectangle is mapped
  // through the same transform, so a rotated page or a crop box lands where the page shows it.
  static func pageRect(_ rect: CGRect, of page: PDFPage, dimensions: Point) -> Rect {
    let transform = pageTransform(of: page, dimensions: dimensions)
    let mapped = rect.applying(transform)
    return Rect(x: mapped.minX, y: mapped.minY, width: mapped.width, height: mapped.height)
  }

  static func pageTransform(of page: PDFPage, dimensions: Point) -> CGAffineTransform {
    guard let reference = page.pageRef else { return .identity }
    let drawing = reference.getDrawingTransform(
      .mediaBox, rect: CGRect(x: 0, y: 0, width: dimensions.x, height: dimensions.y), rotate: 0,
      preserveAspectRatio: true)
    let flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: dimensions.y)
    return drawing.concatenating(flip)
  }

  private static func isRadio(_ annotation: PDFAnnotation) -> Bool {
    annotation.type == "Widget" && !annotation.isReadOnly
      && annotation.widgetFieldType == .button
      && annotation.widgetControlType == .radioButtonControl
  }

  private static func isCheckbox(_ annotation: PDFAnnotation) -> Bool {
    annotation.widgetControlType == .checkBoxControl
  }

  private static func widget(_ ref: PDFWidgetRef?, in pdf: PDFDocument) throws -> PDFAnnotation? {
    guard let ref else { return nil }
    guard let page = pdf.page(at: ref.page), page.annotations.indices.contains(ref.index) else {
      throw PackageError.invalidPackage
    }
    let annotation = page.annotations[ref.index]
    guard !annotation.isReadOnly, annotation.type == "Widget" else {
      throw PackageError.invalidPackage
    }
    return annotation
  }
}

struct PDFFormsSheet: View {
  let package: NotebookPackage
  let page: Page
  // The form's document is written back as an asset, and the drawn signatures of signed fields
  // are added to the page as strokes.
  let onSave: (_ assets: [String: Data], _ strokes: [Stroke]) -> Void
  @State private var fields: [PDFFormField] = []
  @State private var error: String?
  @State private var signingField: String?
  @State private var signature = SignatureStore.standard.load()
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    NavigationStack {
      Form {
        if fields.isEmpty {
          ContentUnavailableView(
            "No editable fields on this page", systemImage: Icon.name("doc.text"),
            description: Text(
              "Text fields, choices, checkboxes, radio groups and signature fields are supported."
            ))
        }
        ForEach($fields) { $field in
          switch field.kind {
          case .checkbox:
            Toggle(field.name, isOn: $field.checked)
          case .radio:
            Picker(field.name, selection: $field.selection) {
              Text("None").tag("")
              ForEach(field.options) { option in Text(option.label).tag(option.id) }
            }
          case .choice:
            Picker(field.name, selection: $field.value) {
              if !field.choices.contains(field.value) {
                Text(field.value.isEmpty ? tr("Choose…") : field.value).tag(field.value)
              }
              ForEach(field.choices, id: \.self) { Text($0).tag($0) }
            }
          case .text:
            TextField(field.name, text: $field.value, axis: .vertical)
          case .signature:
            signatureRow($field)
          }
        }
        if let error { Text(error).foregroundStyle(.red) }
      }.navigationTitle(tr("PDF form fields"))
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
          ToolbarItem(placement: .confirmationAction) {
            Button("Save") {
              do {
                guard let name = page.backgroundPDF, let data = package.assets[name] else {
                  throw PackageError.invalidPackage
                }
                let strokes = PDFForms.strokes(for: fields, signature: signature)
                onSave(
                  [name: try PDFForms.apply(fields, to: data)], strokes)
                dismiss()
              } catch { self.error = error.localizedDescription }
            }.disabled(fields.isEmpty)
          }
        }
    }.frame(minWidth: 340, minHeight: 420).themedSheet()
      .onAppear {
        if let name = page.backgroundPDF, let data = package.assets[name] {
          fields = PDFForms.fields(
            data, pageIndex: page.backgroundPage ?? 0, dimensions: page.dimensions)
        }
      }
      .sheet(isPresented: Binding(get: { signingField != nil }, set: { if !$0 { signingField = nil } })) {
        SignaturePadSheet { drawn in
          signature = drawn
          if let id = signingField, let index = fields.firstIndex(where: { $0.id == id }) {
            fields[index].signed = true
          }
          signingField = nil
        }
      }
  }

  private func signatureRow(_ field: Binding<PDFFormField>) -> some View {
    HStack {
      Text(field.wrappedValue.name)
      Spacer()
      if field.wrappedValue.signed {
        Text("Signed").foregroundStyle(.secondary)
        Button("Remove") { field.wrappedValue.signed = false }
      } else {
        // With no drawn signature yet the pad opens first; a saved one is simply placed.
        if signature == nil {
          Button("Draw signature") { signingField = field.wrappedValue.id }
        } else {
          Button("Sign") { field.wrappedValue.signed = true }
        }
      }
    }
  }
}
