import CrucibleCore
import MidgarCore
import Photos
@preconcurrency import UIKit

/// Adds pictures and clips to the photo library with add-only access, asking for it the first time.
enum PhotoLibrarySaver {
    enum Outcome {
        case saved
        case denied
        case failed
    }

    /// An image drawn here, as a lossless PNG so text on it stays sharp.
    static func save(_ image: UIImage) async -> Outcome {
        guard await isAllowed() else { return .denied }
        guard let data = image.pngData() else { return .failed }
        return await add { PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil) }
    }

    /// A picture that is a file already, kept byte for byte under its own name; one in a format Photos refuses goes in as a PNG.
    static func save(fileAt url: URL) async -> Outcome {
        guard await isAllowed() else { return .denied }
        let added = await add {
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = url.lastPathComponent
            PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: url, options: options)
        }
        guard case .failed = added, let image = UIImage(contentsOfFile: url.path) else { return added }
        return await save(image)
    }

    /// A film that is a file already, kept under its own name.
    static func save(videoAt url: URL) async -> Outcome {
        guard await isAllowed() else { return .denied }
        return await add {
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = url.lastPathComponent
            PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: options)
        }
    }

    private static func isAllowed() async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            MidgarLog.notice("Photo library add access not granted status=\(status.rawValue)", category: .persistence)
            return false
        }
        return true
    }

    private static func add(_ change: @escaping @Sendable () -> Void) async -> Outcome {
        do {
            try await PHPhotoLibrary.shared().performChanges(change)
            return .saved
        } catch {
            MidgarLog.error("Saving to Photos failed: \(error.localizedDescription)", category: .persistence)
            return .failed
        }
    }
}

extension UIViewController {
    /// Says that Photos is closed to Crucible, with `message` for what it was wanted for, and offers Settings.
    func presentPhotosDenied(_ message: String) {
        let alert = UIAlertController(
            title: String(localized: "Allow Adding to Photos", comment: "Title of the alert shown when Crucible may not save the watch card to the photo library"),
            message: message,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "Open Settings"), style: .default) { _ in
            if let settings = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(settings) }
        })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(alert, animated: true)
    }
}
