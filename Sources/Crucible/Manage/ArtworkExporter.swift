import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// Saves, shares and copies the pictures of Change Artwork as the files they are, at full size. The files stand in a
/// temporary folder that each use empties first, and go when it is done with them.
@MainActor
final class ArtworkExporter {
    /// A picture to export and what its file is called.
    struct Pick {
        let choice: PlexArtworkChoice
        let number: Int
    }

    private let chooser: ArtworkChooser
    private let heading: String
    private var isBusy = false

    init(chooser: ArtworkChooser, heading: String) {
        self.chooser = chooser
        self.heading = heading
    }

    private static let atOnce = 4
    private static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Artwork", isDirectory: true)

    /// Adds `picks` to the photo library. `progress` hears how many are here while they arrive.
    func save(_ picks: [Pick], from host: UIViewController, progress: (@MainActor (Int) -> Void)? = nil) async {
        await export(picks, from: host, failure: ArtworkCopy.saveFailed, progress: progress) { files in
            defer { Self.clear(files) }
            var saved = 0
            for file in files {
                switch await PhotoLibrarySaver.save(fileAt: file) {
                case .saved: saved += 1
                case .failed: break
                case .denied:
                    Haptics.error()
                    host.presentPhotosDenied(ArtworkCopy.allowPhotos)
                    return
                }
            }
            MidgarLog.info("Artwork saved \(saved) of \(picks.count)", category: .ui)
            guard saved > 0 else {
                Haptics.error()
                self.say(ArtworkCopy.saveFailed, symbol: "exclamationmark.triangle.fill", over: host)
                return
            }
            Haptics.success()
            self.say(ArtworkCopy.saved, detail: saved < picks.count ? "\(saved) / \(picks.count)" : nil, symbol: "checkmark", over: host)
        }
    }

    /// Opens the share sheet with `picks`, pointing on iPad at what `anchor` gives once the files are here.
    func share(_ picks: [Pick], from host: UIViewController, anchor: @escaping @MainActor () -> (any UIPopoverPresentationControllerSourceItem)?, progress: (@MainActor (Int) -> Void)? = nil) async {
        await export(picks, from: host, failure: ArtworkCopy.shareFailed, progress: progress) { files in
            let sheet = UIActivityViewController(activityItems: files, applicationActivities: nil)
            sheet.popoverPresentationController?.sourceItem = anchor() ?? host.view
            sheet.completionWithItemsHandler = { activity, completed, _, _ in
                guard activity == nil || completed else { return }
                MidgarLog.info("Artwork share sheet closed completed=\(completed)", category: .ui)
                Self.clear(files)
            }
            host.present(sheet, animated: true)
        }
    }

    func copy(_ pick: Pick, from host: UIViewController) async {
        do {
            let original = try await chooser.original(of: pick.choice)
            UIPasteboard.general.setData(original.data, forPasteboardType: original.format.typeIdentifier)
            Haptics.success()
            say(ArtworkCopy.copied, symbol: "checkmark", over: host)
        } catch {
            Haptics.error()
            host.presentSimpleAlert(title: ManageCopy.failed, message: ConnectionError.message(for: error))
        }
    }

    /// The picture for a drag into another app, fetched when it is dropped.
    func itemProvider(for pick: Pick) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = heading
        provider.registerDataRepresentation(forTypeIdentifier: ArtworkOriginal.Format.jpeg.typeIdentifier, visibility: .all) { [chooser] deliver in
            let deliver = Delivery(send: deliver)
            Task { @MainActor in
                do {
                    let original = try await chooser.original(of: pick.choice)
                    let jpeg = original.format == .jpeg ? original.data : UIImage(data: original.data)?.jpegData(compressionQuality: 0.95)
                    deliver.send(jpeg, nil)
                } catch {
                    deliver.send(nil, error)
                }
            }
            return nil
        }
        return provider
    }

    private struct Delivery: @unchecked Sendable {
        let send: (Data?, (any Error)?) -> Void
    }

    private static func clear(_ files: [URL]) {
        files.forEach { try? FileManager.default.removeItem(at: $0) }
    }

    /// Brings the files of `picks` here and hands them to `use`, which clears them. One export runs at a time.
    private func export(_ picks: [Pick], from host: UIViewController, failure: String, progress: (@MainActor (Int) -> Void)?,
                        use: @MainActor ([URL]) async -> Void) async {
        guard !isBusy, !picks.isEmpty else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            await use(try await files(of: picks, progress: progress))
        } catch {
            MidgarLog.error("Artwork export failed: \(error.localizedDescription)", category: .networking)
            Haptics.error()
            host.presentSimpleAlert(title: failure, message: ConnectionError.message(for: error))
        }
    }

    /// The files of `picks` in their order, a few fetched at a time. One that cannot be had is left out; none at all is a failure.
    private func files(of picks: [Pick], progress: (@MainActor (Int) -> Void)?) async throws -> [URL] {
        try? FileManager.default.removeItem(at: Self.folder)
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let place = chooser.place
        var files: [Int: URL] = [:]
        var failure: (any Error)?
        var done = 0
        for start in stride(from: 0, to: picks.count, by: Self.atOnce) {
            let fetches = picks[start..<min(start + Self.atOnce, picks.count)].map { pick in (pick.number, Task { try await self.file(of: pick, in: place) }) }
            for (number, fetch) in fetches {
                do { files[number] = try await fetch.value } catch { failure = error }
                done += 1
                progress?(done)
            }
        }
        if files.isEmpty, let failure { throw failure }
        return picks.compactMap { files[$0.number] }
    }

    private func file(of pick: Pick, in place: ArtworkPlace) async throws -> URL {
        let original = try await chooser.original(of: pick.choice, in: place)
        let url = Self.folder.appendingPathComponent(original.fileName(title: heading, place: place, number: pick.number))
        try await Task.detached { try original.data.write(to: url) }.value
        return url
    }

    private func say(_ text: String, detail: String? = nil, symbol: String, over host: UIViewController) {
        let bar = host.navigationController
        TraktToast.show(text, detail: detail, symbol: symbol, in: bar?.view ?? host.view, belowBar: bar != nil)
    }
}
