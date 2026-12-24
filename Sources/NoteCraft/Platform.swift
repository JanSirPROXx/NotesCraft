import SwiftUI

#if canImport(UIKit)
  import UIKit
#endif

// Where the app runs, for the few defaults and layouts that differ: the iPad with an Apple Pencil is
// the reference, the iPhone has a narrow screen and only a finger, the Mac build (Mac Catalyst) a
// pointer and a keyboard.
enum Device {
  static var isPhone: Bool {
    #if os(iOS) && !targetEnvironment(macCatalyst)
      UIDevice.current.userInterfaceIdiom == .phone
    #else
      false
    #endif
  }
  static var isMac: Bool {
    #if targetEnvironment(macCatalyst) || os(macOS)
      true
    #else
      false
    #endif
  }
  // Only the iPad starts with the finger kept for scrolling; where there is no Pencil to expect, the
  // finger (iPhone) or the pointer (Mac) is what draws. Detecting a Pencil still switches it on.
  static var expectsPencil: Bool { !isPhone && !isMac }
}

private struct CompactWidthKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
  // A narrow window: an iPhone held upright, Slide Over, the narrow side of Split View.
  var compactWidth: Bool {
    get { self[CompactWidthKey.self] }
    set { self[CompactWidthKey.self] = newValue }
  }
}

private struct CompactWidthReader: ViewModifier {
  #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
  #endif
  func body(content: Content) -> some View {
    #if os(iOS)
      content.environment(\.compactWidth, sizeClass == .compact)
    #else
      content
    #endif
  }
}

extension View {
  // Put once at the root: below it `@Environment(\.compactWidth)` says whether the window is narrow.
  func readsCompactWidth() -> some View { modifier(CompactWidthReader()) }
}

extension View {
  // Debug builds of the Mac app take `--ui-test-window=1280x800` and fix the window at that size, so
  // the screenshot tour gets a window that is exactly an App Store Mac screenshot (16:10).
  func pinsWindowSizeForTests() -> some View {
    #if DEBUG && targetEnvironment(macCatalyst)
      onAppear {
        guard
          let argument = CommandLine.arguments.first(where: { $0.hasPrefix("--ui-test-window=") })
        else { return }
        let parts = argument.dropFirst("--ui-test-window=".count).split(separator: "x")
          .compactMap { Double($0) }
        guard parts.count == 2 else { return }
        let size = CGSize(width: parts[0], height: parts[1])
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
          scene.sizeRestrictions?.minimumSize = size
          scene.sizeRestrictions?.maximumSize = size
        }
      }
    #else
      self
    #endif
  }
}

extension View {
  // Debug builds take `--ui-test-width=<points>` (and `--ui-test-height=<points>`) to lay the app out in a
  // window of that size, so the layout is checked at the widths an iPad gives (320 to full) without a
  // window manager. Below 600 points the content gets the compact size class, as Split View and Slide
  // Over do. Release builds ignore the arguments.
  func pinsWindowWidthForTests() -> some View {
    #if DEBUG
      modifier(TestWindowWidth())
    #else
      self
    #endif
  }
}

#if DEBUG
private struct TestWindowWidth: ViewModifier {
  private static func value(_ name: String) -> CGFloat? {
    guard let argument = CommandLine.arguments.first(where: { $0.hasPrefix("--ui-test-\(name)=") }) else {
      return nil
    }
    return Double(argument.dropFirst("--ui-test-\(name)=".count)).map { CGFloat($0) }
  }
  func body(content: Content) -> some View {
    let width = Self.value("width")
    let height = Self.value("height")
    if let width {
      content
        .frame(width: width, height: height)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .environment(\.horizontalSizeClass, width < 600 ? .compact : .regular)
    } else {
      content
    }
  }
}
#endif
