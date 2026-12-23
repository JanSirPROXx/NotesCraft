#if os(iOS)
  import SwiftUI
  import UIKit

  // A photo taken with the system camera, for a page. The stock controller is used so the camera is
  // the one people know; it is offered only where the device has a camera (not on Mac Catalyst). It
  // does not add the photo to the photo library: an app has to do that itself, and this one does not.
  // The photo is handed over as JPEG data encoded off the main actor; the notebook then downsamples
  // it (ImageIntake) like any picture it is given.
  struct CameraCapture: UIViewControllerRepresentable {
    static var isAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }
    var onCapture: (Data) -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
      let picker = UIImagePickerController()
      picker.sourceType = .camera
      picker.cameraCaptureMode = .photo
      picker.allowsEditing = false
      picker.delegate = context.coordinator
      return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    // UIKit delivers its delegate calls on the main thread; the protocol is not actor-annotated.
    @MainActor
    final class Coordinator: NSObject, @preconcurrency UIImagePickerControllerDelegate,
      @preconcurrency UINavigationControllerDelegate
    {
      let parent: CameraCapture
      init(parent: CameraCapture) { self.parent = parent }

      func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        parent.onCancel()
      }

      func imagePickerController(
        _ picker: UIImagePickerController,
        didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
      ) {
        guard let image = info[.originalImage] as? UIImage else {
          parent.onCancel()
          return
        }
        let photo = CapturedPhoto(image: image)
        let deliver = parent.onCapture
        // Encoding a 12-megapixel photo takes a noticeable moment; the sheet closes first.
        Task {
          let data = await Task.detached(priority: .userInitiated) {
            photo.image.jpegData(compressionQuality: 0.95)
          }.value
          if let data { deliver(data) }
        }
      }
    }
  }

  // UIImage is not Sendable, but it is only read, and only on the one detached encode.
  private struct CapturedPhoto: @unchecked Sendable {
    let image: UIImage
  }
#endif
