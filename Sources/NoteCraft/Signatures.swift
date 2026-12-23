import NoteCraftCore
import SwiftUI

#if canImport(UIKit)
  import UIKit
#endif

// The one drawn signature of this device. It is kept in Application Support, where iOS encrypts it
// with the device lock (complete protection): it cannot be read while the device is locked and
// never leaves the device through the app. It is a picture of the person's handwriting, not a
// certified electronic signature, and nothing in the app presents it as one.
struct SignatureStore {
  let url: URL

  static var standard: SignatureStore {
    let support =
      FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? FileManager.default.temporaryDirectory
    return SignatureStore(
      url: support.appendingPathComponent("NoteCraft", isDirectory: true)
        .appendingPathComponent("Signature.json"))
  }

  func load() -> Signature? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    return try? JSONDecoder().decode(Signature.self, from: data)
  }

  func save(_ signature: Signature) throws {
    let data = try JSONEncoder().encode(signature)
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    var options: Data.WritingOptions = [.atomic]
    #if os(iOS)
      options.insert(.completeFileProtection)
    #endif
    try data.write(to: url, options: options)
    // "On this device only" also means not in its backup.
    var file = url
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try file.setResourceValues(values)
  }

  func delete() throws {
    guard FileManager.default.fileExists(atPath: url.path) else { return }
    try FileManager.default.removeItem(at: url)
  }
}

// Draws a signature with the Pencil or a finger. The sheet is not closed by a swipe: a downward
// stroke on the pad is ink, and the buttons close it.
struct SignaturePadSheet: View {
  // Called with the signature once it is saved on the device.
  let onDone: (Signature) -> Void
  @State private var strokes: [Stroke] = []
  @State private var error: String?
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      VStack(alignment: .leading, spacing: 14) {
        Text("Sign with the Pencil or a finger.").font(.theme(.callout)).foregroundStyle(.secondary)
        SignaturePadView(strokes: $strokes)
          .frame(height: 240)
          // Paper in every theme: the ink is the dark one it has on the page.
          .background(.white, in: RoundedRectangle(cornerRadius: 12))
          .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.theme(.separator)) }
          .accessibilityIdentifier("signaturePad")
        Text(
          "This is a drawn signature, not a certified electronic signature."
        )
        .font(.theme(.caption)).foregroundStyle(.secondary)
        if let error { Text(error).foregroundStyle(.red) }
        Spacer(minLength: 0)
      }
      .padding(20)
      .navigationTitle(tr("Signature"))
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .principal) {
          Button("Clear") { strokes = [] }.disabled(strokes.isEmpty)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Use signature") { save() }.disabled(strokes.isEmpty)
        }
      }
    }
    .interactiveDismissDisabled()
    .frame(minWidth: 420, minHeight: 440).themedSheet()
  }

  private func save() {
    guard let signature = SignatureInk.normalized(strokes) else {
      error = tr("Sign inside the box first.")
      return
    }
    do {
      try SignatureStore.standard.save(signature)
      onDone(signature)
      dismiss()
    } catch {
      self.error = error.localizedDescription
    }
  }
}

#if canImport(UIKit)
  // One touch writes at a time, by the same rules as on a page (`StrokeCapture`): Pencil takes over
  // from the hand that touched first, and what it has written is never dropped.
  struct SignaturePadView: UIViewRepresentable {
    @Binding var strokes: [Stroke]

    final class Coordinator {
      var strokes: Binding<[Stroke]>
      init(_ strokes: Binding<[Stroke]>) { self.strokes = strokes }
    }

    func makeCoordinator() -> Coordinator { Coordinator($strokes) }

    func makeUIView(context: Context) -> SignaturePad {
      let pad = SignaturePad()
      let coordinator = context.coordinator
      pad.onCommit = { coordinator.strokes.wrappedValue = $0 }
      return pad
    }

    func updateUIView(_ pad: SignaturePad, context: Context) {
      if strokes.isEmpty, !pad.committed.isEmpty { pad.clear() }
    }
  }

  @MainActor final class SignaturePad: UIView, UIScribbleInteractionDelegate {
    private(set) var committed: [Stroke] = []
    private var current: [Sample] = []
    private var capture = StrokeCapture<ObjectIdentifier>()
    private var drawing: UITouch?
    private var pencilSeen = false
    var onCommit: (([Stroke]) -> Void)?

    override init(frame: CGRect) {
      super.init(frame: frame)
      setUp()
    }

    required init?(coder: NSCoder) {
      super.init(coder: coder)
      setUp()
    }

    private func setUp() {
      backgroundColor = .clear
      // A view that takes one touch only would give it to the hand and never see Pencil.
      isMultipleTouchEnabled = true
      // Scribble would turn the ink into typed text: the pad refuses it, so a Pencil stroke is
      // always a drawn line.
      addInteraction(UIScribbleInteraction(delegate: self))
    }

    func scribbleInteraction(
      _ interaction: UIScribbleInteraction, shouldBeginAt location: CGPoint
    ) -> Bool {
      false
    }

    func clear() {
      committed = []
      current = []
      drawing = nil
      capture = StrokeCapture()
      setNeedsDisplay()
    }

    // The sheet around the pad moves when it is dragged: not by a signature.
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
      drawing == nil && super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
      let pencil = touches.first { $0.type == .pencil }
      if pencil != nil { pencilSeen = true }
      // Once Pencil has signed, a finger on the pad is the hand.
      guard let touch = pencil ?? (drawing == nil && !pencilSeen ? touches.first : nil) else { return }
      switch capture.begin(ObjectIdentifier(touch), pencil: pencil != nil) {
      case .keep: finish()
      case .discard: current = []
      case nil: break
      }
      drawing = touch
      current = [sample(touch)]
      setNeedsDisplay()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
      guard let drawing, touches.contains(drawing) else { return }
      // Coalesced touches carry the samples between two frames, so a fast line is not a polygon.
      for touch in event?.coalescedTouches(for: drawing) ?? [drawing] {
        current.append(sample(touch))
      }
      setNeedsDisplay()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
      guard let drawing, touches.contains(drawing), capture.end(ObjectIdentifier(drawing)) else {
        return
      }
      finish()
    }

    // A touch the system takes away keeps what was written so far, also a finger's: there is nothing
    // to scroll here, and half a signature can be cleared but not guessed.
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
      guard let drawing, touches.contains(drawing) else { return }
      _ = capture.cancel(ObjectIdentifier(drawing))
      finish()
    }

    private func sample(_ touch: UITouch) -> Sample {
      let point = touch.location(in: self)
      // The weight of a line does not follow the force: Apple Pencil (USB-C) has no sensor for it and
      // reports 0, which would sign with a hairline.
      return Sample(point: Point(Double(point.x), Double(point.y)), pressure: 1)
    }

    private func finish() {
      if !current.isEmpty {
        committed.append(
          Stroke(samples: current, color: .ink, width: 2.2, tool: .pen, style: .ballpoint))
        onCommit?(committed)
      }
      current = []
      drawing = nil
      setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
      guard let context = UIGraphicsGetCurrentContext() else { return }
      context.setLineCap(.round)
      context.setLineJoin(.round)
      for stroke in committed + [Stroke(samples: current, color: .ink, width: 2.2)] {
        guard let first = stroke.samples.first else { continue }
        context.setStrokeColor(PageRenderer.color(stroke.color))
        context.setLineWidth(stroke.width)
        context.move(to: CGPoint(x: first.point.x, y: first.point.y))
        if stroke.samples.count == 1 {
          context.addLine(to: CGPoint(x: first.point.x + 0.01, y: first.point.y))
        }
        for sample in stroke.samples.dropFirst() {
          context.addLine(to: CGPoint(x: sample.point.x, y: sample.point.y))
        }
        context.strokePath()
      }
    }
  }
#else
  // The package also builds on macOS only as the host of the tests: the pad needs UIKit.
  struct SignaturePadView: View {
    @Binding var strokes: [Stroke]
    var body: some View { Text(verbatim: "Signing needs the iPad or the Mac app.") }
  }
#endif

// Manages the one saved signature: shows it, draws a replacement, or deletes it.
struct SignatureManagerSheet: View {
  @State private var signature = SignatureStore.standard.load()
  @State private var drawing = false
  @State private var confirmDelete = false
  @State private var error: String?
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      Form {
        Section {
          if let signature {
            SignaturePreview(signature: signature).frame(height: 110)
          } else {
            Text("No signature yet.").foregroundStyle(.secondary)
          }
        } footer: {
          Text(
            "A drawn signature, kept on this device only. It is not a certified electronic signature."
          )
        }
        Section {
          if signature == nil {
            Button("Draw a signature") { drawing = true }
          } else {
            Button("Replace signature") { drawing = true }
          }
          if signature != nil {
            Button("Delete signature", role: .destructive) { confirmDelete = true }
          }
        }
        if let error { Text(error).foregroundStyle(.red) }
      }
      .navigationTitle(tr("Signature"))
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
      }
      .confirmationDialog(
        "Delete the saved signature?", isPresented: $confirmDelete, titleVisibility: .visible
      ) {
        Button("Delete signature", role: .destructive) { delete() }
      } message: {
        Text("This removes the drawn signature from this device. Signatures already on pages stay.")
      }
      .sheet(isPresented: $drawing) {
        SignaturePadSheet { signature = $0 }
      }
    }
    .frame(minWidth: 380, minHeight: 400).themedSheet()
  }

  private func delete() {
    do {
      try SignatureStore.standard.delete()
      signature = nil
    } catch {
      self.error = error.localizedDescription
    }
  }
}

// The saved signature as ink, fitted to the view, for the manage sheet.
struct SignaturePreview: View {
  let signature: Signature
  var body: some View {
    Canvas { context, size in
      let (scale, origin) = SignatureInk.fit(
        signature.inkBounds, into: Rect(x: 0, y: 0, width: size.width, height: size.height))
      let ink = signature.inkBounds
      for stroke in signature.strokes {
        var path = Path()
        for (index, sample) in stroke.samples.enumerated() {
          let point = CGPoint(
            x: origin.x + (sample.point.x - ink.x) * scale,
            y: origin.y + (sample.point.y - ink.y) * scale)
          if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        context.stroke(
          path, with: .color(.primary),
          style: StrokeStyle(lineWidth: max(1, stroke.width * scale), lineCap: .round, lineJoin: .round))
      }
    }
  }
}
