import CoreGraphics
import Foundation
import ImageIO
import NoteCraftCore
import SwiftUI

// Crops a picture: the whole picture is shown with the part that stays bright and the rest dimmed.
// Eight handles (four edges, four corners) are 44 pt targets; the crop is free and never smaller
// than `PageAsset.smallestCrop`. Done returns the part as fractions of the whole picture; the file
// is never changed.
struct PictureCropSheet: View {
  let picture: CGImage
  let initial: Rect
  var onDone: (Rect) -> Void
  var onCancel: () -> Void

  @State private var part: Rect
  @State private var grabbed: Rect?

  init(picture: CGImage, initial: Rect, onDone: @escaping (Rect) -> Void, onCancel: @escaping () -> Void) {
    self.picture = picture
    self.initial = initial
    self.onDone = onDone
    self.onCancel = onCancel
    _part = State(initialValue: initial)
  }

  private static let handle: CGFloat = 44

  var body: some View {
    VStack(spacing: 12) {
      GeometryReader { geometry in
        let shown = fitted(in: geometry.size)
        ZStack {
          Image(decorative: picture, scale: 1)
            .resizable()
            .frame(width: shown.width, height: shown.height)
          Path { path in
            path.addRect(CGRect(origin: .zero, size: shown))
            path.addRect(cropFrame(in: shown))
          }
          .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
          .frame(width: shown.width, height: shown.height)
          Rectangle()
            .stroke(Color.white, lineWidth: 1.5)
            .frame(width: cropFrame(in: shown).width, height: cropFrame(in: shown).height)
            .position(x: cropFrame(in: shown).midX, y: cropFrame(in: shown).midY)
          ForEach(Handle.allCases, id: \.self) { handle in
            handleView(handle, in: shown)
          }
        }
        // The picture's own box, centred in the space: handles are placed from its top left.
        .frame(width: shown.width, height: shown.height)
        .frame(width: geometry.size.width, height: geometry.size.height)
      }
      // Room for a finger beside the handles at the edges.
      .padding(.horizontal, 24)
      HStack {
        Button(tr("Cancel"), action: onCancel)
          .frame(minHeight: 44)
        Spacer()
        Button(tr("Reset crop")) { part = Rect(x: 0, y: 0, width: 1, height: 1) }
          .frame(minHeight: 44)
        Spacer()
        Button(tr("Done")) { onDone(part) }
          .buttonStyle(.themedProminent)
          .frame(minHeight: 44)
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 12)
    }
    .navigationTitle(tr("Crop picture"))
    #if !os(macOS)
      .navigationBarTitleDisplayMode(.inline)
    #endif
  }

  // The picture at the largest size that fits, keeping its shape.
  private func fitted(in size: CGSize) -> CGSize {
    let aspect = CGFloat(picture.width) / CGFloat(max(1, picture.height))
    var width = size.width
    var height = width / aspect
    if height > size.height {
      height = size.height
      width = height * aspect
    }
    return CGSize(width: max(1, width), height: max(1, height))
  }

  private func cropFrame(in shown: CGSize) -> CGRect {
    CGRect(
      x: part.x * shown.width, y: part.y * shown.height, width: part.width * shown.width,
      height: part.height * shown.height)
  }

  enum Handle: CaseIterable, Hashable {
    case left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight

    var label: String {
      switch self {
      case .left: tr("Crop left edge")
      case .right: tr("Crop right edge")
      case .top: tr("Crop top edge")
      case .bottom: tr("Crop bottom edge")
      default: tr("Crop corner")
      }
    }
    var moves: (left: Bool, right: Bool, top: Bool, bottom: Bool) {
      switch self {
      case .left: (true, false, false, false)
      case .right: (false, true, false, false)
      case .top: (false, false, true, false)
      case .bottom: (false, false, false, true)
      case .topLeft: (true, false, true, false)
      case .topRight: (false, true, true, false)
      case .bottomLeft: (true, false, false, true)
      case .bottomRight: (false, true, false, true)
      }
    }
    func centre(_ r: CGRect) -> CGPoint {
      switch self {
      case .left: CGPoint(x: r.minX, y: r.midY)
      case .right: CGPoint(x: r.maxX, y: r.midY)
      case .top: CGPoint(x: r.midX, y: r.minY)
      case .bottom: CGPoint(x: r.midX, y: r.maxY)
      case .topLeft: CGPoint(x: r.minX, y: r.minY)
      case .topRight: CGPoint(x: r.maxX, y: r.minY)
      case .bottomLeft: CGPoint(x: r.minX, y: r.maxY)
      case .bottomRight: CGPoint(x: r.maxX, y: r.maxY)
      }
    }
  }

  private func handleView(_ handle: Handle, in shown: CGSize) -> some View {
    let point = handle.centre(cropFrame(in: shown))
    return ZStack {
      Circle().fill(Color.white).frame(width: 14, height: 14)
        .shadow(color: .black.opacity(0.3), radius: 2)
    }
    .frame(width: Self.handle, height: Self.handle)
    .contentShape(Rectangle())
    .position(x: point.x, y: point.y)
    .accessibilityLabel(handle.label)
    .gesture(
      DragGesture(minimumDistance: 0)
        .onChanged { value in
          if grabbed == nil { grabbed = part }
          guard let start = grabbed else { return }
          part = moved(start, by: value.translation, handle: handle, shown: shown)
        }
        .onEnded { _ in grabbed = nil }
    )
  }

  // The part after a drag of one handle: the edges it moves change, the others stay.
  private func moved(_ start: Rect, by drag: CGSize, handle: Handle, shown: CGSize) -> Rect {
    let dx = Double(drag.width / max(1, shown.width))
    let dy = Double(drag.height / max(1, shown.height))
    let m = handle.moves
    let minimum = PageAsset.smallestCrop
    var left = start.x
    var right = start.x + start.width
    var top = start.y
    var bottom = start.y + start.height
    if m.left { left = min(right - minimum, max(0, start.x + dx)) }
    if m.right { right = max(left + minimum, min(1, right + dx)) }
    if m.top { top = min(bottom - minimum, max(0, start.y + dy)) }
    if m.bottom { bottom = max(top + minimum, min(1, bottom + dy)) }
    return Rect(x: left, y: top, width: right - left, height: bottom - top)
  }
}

// Which picture is being cropped, as a sheet item.
struct PictureCropTarget: Identifiable {
  let id: UUID
}

#if DEBUG
  // A picture for the UI tests of cropping (`--ui-test-picture`): four coloured quarters, so a crop
  // shows which part it keeps. Made here because a test cannot choose a file.
  enum DebugPicture {
    static func png() -> Data? {
      let width = 240
      let height = 160
      guard
        let context = CGContext(
          data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
          space: CGColorSpace(name: CGColorSpace.sRGB)!,
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { return nil }
      let quarters: [CGColor] = [
        CGColor(red: 0.85, green: 0.2, blue: 0.2, alpha: 1), CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1),
        CGColor(red: 0.2, green: 0.7, blue: 0.4, alpha: 1), CGColor(red: 0.98, green: 0.8, blue: 0.2, alpha: 1),
      ]
      for (i, color) in quarters.enumerated() {
        context.setFillColor(color)
        let x = Double(i % 2) * Double(width / 2)
        let y = Double(i / 2) * Double(height / 2)
        context.fill(CGRect(x: x, y: y, width: Double(width / 2), height: Double(height / 2)))
      }
      guard let image = context.makeImage() else { return nil }
      let data = NSMutableData()
      guard
        let destination = CGImageDestinationCreateWithData(
          data, "public.png" as CFString, 1, nil)
      else { return nil }
      CGImageDestinationAddImage(destination, image, nil)
      guard CGImageDestinationFinalize(destination) else { return nil }
      return data as Data
    }
  }
#endif
