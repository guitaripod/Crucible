import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// Saves the pictures of Change Artwork to the desktop's Pictures folder as the full-size files they are, and copies one to
/// the clipboard to paste into another app. One of the two runs at a time.
@MainActor
final class ArtworkFiles {
    /// A picture to keep and its place among the others, which its file is named after.
    struct Pick {
        let choice: PlexArtworkChoice
        let number: Int
    }

    private struct Unreadable: Error {}

    private let chooser: ArtworkChooser
    private let heading: String
    private(set) var isBusy = false

    init(chooser: ArtworkChooser, heading: String) {
        self.chooser = chooser
        self.heading = heading
    }

    private static let atOnce = 4

    /// Writes `picks` to Pictures, a few at a time, and says so over `window`. One that cannot be had is left out and the
    /// rest are counted. `progress` hears how many are done.
    func save(_ picks: [Pick], in window: Window, progress: (@MainActor (Int) -> Void)? = nil) async {
        guard !isBusy, !picks.isEmpty else { return }
        isBusy = true
        defer { isBusy = false }
        let place = chooser.place
        var saved = 0
        var done = 0
        var failure: (any Error)?
        for start in stride(from: 0, to: picks.count, by: Self.atOnce) {
            let writes = picks[start..<min(start + Self.atOnce, picks.count)].map { pick in Task { try await self.write(pick, of: place) } }
            for write in writes {
                do {
                    try await write.value
                    saved += 1
                } catch {
                    failure = error
                }
                done += 1
                progress?(done)
            }
        }
        MidgarLog.info("Artwork saved \(saved) of \(picks.count)", category: .ui)
        guard saved > 0 else {
            if let failure { tell(String(localized: "Couldn’t Save the Image"), failure, in: window) }
            return
        }
        let count = saved < picks.count ? " · \(saved) / \(picks.count)" : ""
        PlayerToast.flash(String(localized: "Saved to Pictures", comment: "Player message after saving a screenshot") + count, symbol: "checkmark", in: window)
    }

    private func write(_ pick: Pick, of place: ArtworkPlace) async throws {
        let original = try await chooser.original(of: pick.choice, in: place)
        let file = URL(fileURLWithPath: original.fileName(title: heading, place: place, number: pick.number))
        try await Task.detached {
            _ = try PicturesFolder.write(original.data, named: file.deletingPathExtension().lastPathComponent, fileExtension: file.pathExtension)
        }.value
    }

    /// Puts `pick` on the clipboard as a PNG, the one kind of picture every app takes in a paste.
    func copy(_ pick: Pick, in window: Window) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let original = try await chooser.original(of: pick.choice)
            window.copy(try await Self.png(of: original), mimeType: "image/png")
            PlayerToast.flash(String(localized: "Picture Copied", comment: "Player message after copying the picture"), symbol: "doc.on.doc", in: window)
        } catch {
            tell(ManageCopy.failed, error, in: window)
        }
    }

    private static func png(of original: ArtworkOriginal) async throws -> Data {
        guard original.format != .png else { return original.data }
        return try await Task.detached {
            let image = try ImageDecoder.decode(original.data)
            guard let png = PNGWriter.encode(rgba8: image.pixels, width: image.width, height: image.height) else { throw Unreadable() }
            return png
        }.value
    }

    private func tell(_ title: String, _ error: any Error, in window: Window) {
        MidgarLog.error("Artwork could not be kept: \(error.localizedDescription)", category: .ui)
        AlertView.notice(title: title, message: ConnectionError.message(for: error), in: window)
    }
}
