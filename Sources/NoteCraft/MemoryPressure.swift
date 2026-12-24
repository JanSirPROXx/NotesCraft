import SwiftUI

#if os(iOS)
  import UIKit

  // The system asks apps to give memory back when it runs short. The bitmaps of decoded photos
  // (NSCache) are already dropped by the system; the PDF documents kept for the pages are not,
  // so this asks for them to be let go as well. Pages read them again when they are drawn.
  enum MemoryPressure {
    @MainActor private static var observer: NSObjectProtocol?

    @MainActor static func observe() {
      guard observer == nil else { return }
      observer = NotificationCenter.default.addObserver(
        forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
      ) { _ in
        MainActor.assumeIsolated { PageRenderer.releaseCaches() }
        // What makes the next autosave cheap is let go too: it encodes the whole notebook once.
        Task { await VaultShared.app.packages.releasePages() }
      }
    }
  }
#else
  enum MemoryPressure {
    @MainActor static func observe() {}
  }
#endif
