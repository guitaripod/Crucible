import CrucibleCore
import UIKit

/// A card whose artwork can give way to scenes of its title.
@MainActor
package protocol MontageCard: UIView {
    /// The title it plays; nil for a card without one, or while the card has something else to say (one being picked).
    var montageSubject: MontageSubject? { get }
    var montageCornerRadius: CGFloat { get }
    /// Lays `scenes` over the artwork and under its badges, filling it.
    func layMontage(_ scenes: UIView)
}

extension MontageCard {
    /// Lays `scenes` in `artwork`, edge to edge, under `overlay`.
    package func lay(_ scenes: UIView, in artwork: UIView, under overlay: UIView) {
        scenes.translatesAutoresizingMaskIntoConstraints = false
        artwork.insertSubview(scenes, belowSubview: overlay)
        NSLayoutConstraint.activate([
            scenes.topAnchor.constraint(equalTo: artwork.topAnchor),
            scenes.leadingAnchor.constraint(equalTo: artwork.leadingAnchor),
            scenes.trailingAnchor.constraint(equalTo: artwork.trailingAnchor),
            scenes.bottomAnchor.constraint(equalTo: artwork.bottomAnchor),
        ])
    }
}

/// The one montage that can play at a time: on the card a pointer or the focus rests on, or the one held. Moving on ends
/// it, and so do leaving the screen and the app, or three minutes.
@MainActor
package final class MontageStage {
    package static let shared = MontageStage()

    private var api: APIClient?
    private let director = MontageDirector()
    private weak var card: (any MontageCard)?
    private var scenes: MontageView?
    private var preparing: Task<Void, Never>?
    private var ending: Task<Void, Never>?

    private init() {
        Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: UIApplication.didEnterBackgroundNotification).map({ _ in () }) {
                self?.leave()
            }
        }
    }

    /// The session the cards belong to.
    package func configure(api: APIClient) {
        leave()
        self.api = api
    }

    /// The viewer rests on `card`; its scenes start once they have for as long as `settling`.
    package func rest(on card: any MontageCard, settling: Duration = MontageMotion.rest) {
        guard let api, let subject = card.montageSubject, card.window != nil, Self.isWelcome else { return leave(card) }
        guard self.card !== card || director.subject != subject else { return }
        leave()
        self.card = card
        director.rest(on: subject, api: api, settling: settling, savesPower: ProcessInfo.processInfo.isLowPowerModeEnabled) { [weak self] arrival in
            guard let self else { return }
            switch arrival {
            case .stills(let pictures): self.show(pictures)
            case .moving(let film): self.stage()?.play(film)
            }
        }
        ending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(MontageMotion.longest))
            if !Task.isCancelled { self?.leave() }
        }
    }

    /// The viewer left `card`, or it shows another title now; nothing happens when another one plays.
    package func leave(_ card: any MontageCard) {
        if self.card === card { leave() }
    }

    package func leave() {
        director.leave()
        preparing?.cancel()
        preparing = nil
        ending?.cancel()
        ending = nil
        card = nil
        scenes?.leave()
        scenes = nil
    }

    /// Whether the system lets pictures move by themselves.
    private static var isWelcome: Bool { !UIAccessibility.isReduceMotionEnabled && UIAccessibility.isVideoAutoplayEnabled }

    private func show(_ pictures: [MontagePicture]) {
        preparing = Task { [weak self] in
            let (stills, zoom) = await Self.decoded(pictures)
            guard !Task.isCancelled else { return }
            self?.stage()?.show(stills, zoom: zoom)
        }
    }

    /// The view the scenes play in, laid on the card when the first of them arrives.
    private func stage() -> MontageView? {
        if let scenes { return scenes }
        guard let card, card.window != nil else { return nil }
        let made = MontageView(cornerRadius: card.montageCornerRadius)
        card.layMontage(made)
        scenes = made
        return made
    }

    private nonisolated static func decoded(_ pictures: [MontagePicture]) async -> ([UIImage], CGFloat) {
        await Task.detached(priority: .userInitiated) {
            let images = pictures.flatMap(stills)
            return (images, CGFloat(MontageBars.zoom(for: images.compactMap(brightness))))
        }.value
    }

    private nonisolated static func stills(in picture: MontagePicture) -> [UIImage] {
        switch picture {
        case .still(let file): return UIImage(data: file)?.preparingForDisplay().map { [$0] } ?? []
        case .sheet(let file, let sheets, let places):
            guard let sheet = StillSheets.decoded(file) else { return [] }
            return places.compactMap { sheets.cut($0, from: sheet).map { UIImage(cgImage: $0) } }
        }
    }

    private nonisolated static func brightness(of image: UIImage) -> MontageBars.Still? {
        guard let picture = image.cgImage else { return nil }
        let width = picture.width, height = picture.height
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? MontageBars.Still(width: width, height: height, brightness: pixels) : nil
    }
}
