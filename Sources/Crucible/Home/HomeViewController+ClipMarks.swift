import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// Clips to Make: the moments marked on a TV, at the top of Home until each has been made into a clip or sent away.
extension HomeViewController {
    static func clipMarkConfiguration(for clip: WaitingClip) -> LandscapeContentConfiguration {
        var config = LandscapeContentConfiguration()
        config.title = clip.title
        config.subtitle = clip.detail
        config.imagePath = clip.still ?? clip.artwork
        config.standInPath = clip.artwork
        config.placeholderIcon = clip.item.showName == nil ? "film" : "tv"
        config.chipSymbol = ClipMarkCopy.symbol
        return config
    }

    func clipMarksChanged() {
        guard !isShowingSkeleton else { return }
        rebuildSnapshot(animated: true) { _ in false }
    }

    func openClipMark(_ id: WaitingClip.ID) {
        guard let clip = ClipMarks.shared.waiting.first(where: { $0.id == id }) else { return }
        ClipMarkStudio.open(clip, api: api, over: self)
    }

    func clipMarkMenu(_ id: WaitingClip.ID) -> UIMenu? {
        guard let clip = ClipMarks.shared.waiting.first(where: { $0.id == id }) else { return nil }
        let make = UIAction(title: ClipMarkCopy.open, image: UIImage(systemName: ClipMarkCopy.symbol)) { [weak self] _ in self?.openClipMark(id) }
        let play = UIAction(title: String(localized: "Play from Here"), image: UIImage(systemName: "play")) { [weak self] _ in
            guard let self else { return }
            Theme.playTitle(api: api, item: clip.item, from: self, resumePosition: clip.mark.seconds) { [weak self] in self?.playerCoordinator = $0 }
        }
        let remove = UIAction(title: ClipMarkCopy.remove, image: UIImage(systemName: "trash"), attributes: .destructive) { _ in ClipMarks.shared.finish(id) }
        return UIMenu(children: [make, play, UIMenu(options: .displayInline, children: [remove])])
    }
}
