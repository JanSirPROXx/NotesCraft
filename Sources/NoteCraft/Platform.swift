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
