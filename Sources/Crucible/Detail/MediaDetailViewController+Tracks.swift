import CrucibleCore
import CrucibleMedia
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// The audio and subtitle menus of a film's or an episode's page, and the subtitle search they open.
extension MediaDetailViewController {
    func tracksConfiguration(_ model: MovieDetailModel) -> DetailTracksConfiguration {
        var config = DetailTracksConfiguration()
        if let value = model.audioButtonValue(selectedId: selectedAudioTrackId) {
            config.audioValue = value
            config.audioMenu = audioMenu(model.audioOptions(selectedId: selectedAudioTrackId))
        }
        if let value = model.subtitleButtonValue(selectedId: selectedSubtitleId) {
            config.subtitleValue = value
            config.subtitleMenu = subtitleMenu(model.subtitleOptions(selectedId: selectedSubtitleId))
        }
        return config
    }

    func audioMenu(_ options: [TrackOption]) -> UIMenu {
        let actions = options.map { option in
            let action = UIAction(title: option.title, state: option.isSelected ? .on : .off) { [weak self] _ in
                Haptics.selection()
                self?.selectedAudioTrackId = option.id
                self?.tracksPicked = true
                self?.reconfigure([.tracks])
                self?.warmPlay()
            }
            action.subtitle = option.detail
            return action
        }
        return UIMenu(title: String(localized: "Audio"), options: .singleSelection, children: actions)
    }

    func subtitleMenu(_ options: [TrackOption]) -> UIMenu {
        let off = UIAction(title: String(localized: "Off"), state: selectedSubtitleId == nil ? .on : .off) { [weak self] _ in
            Haptics.selection()
            self?.selectedSubtitleId = nil
            self?.tracksPicked = true
            self?.reconfigure([.tracks])
            self?.warmPlay()
        }
        let actions = options.map { option in
            let action = UIAction(
                title: option.title,
                attributes: option.isEnabled ? [] : .disabled,
                state: option.isSelected ? .on : .off
            ) { [weak self] _ in
                guard option.isEnabled else { return }
                Haptics.selection()
                self?.selectedSubtitleId = option.id
                self?.tracksPicked = true
                self?.reconfigure([.tracks])
                self?.warmPlay()
            }
            action.subtitle = option.detail
            return action
        }
        let search = UIAction(title: SubtitleSearch.title, image: UIImage(systemName: "magnifyingglass")) { [weak self] _ in
            self?.searchSubtitles()
        }
        let choices = UIMenu(title: "", options: [.singleSelection, .displayInline], children: [off] + actions)
        guard loadedFromServer else { return UIMenu(title: String(localized: "Subtitles"), children: [choices]) }
        return UIMenu(title: String(localized: "Subtitles"), children: [choices, UIMenu(options: .displayInline, children: [search])])
    }

    func searchSubtitles() {
        guard let model, loadedFromServer else { return }
        subtitlesBeforeSearch = Set(model.item.subtitleStreams.compactMap(\.id))
        let search = SubtitleSearchViewController(api: api, ratingKey: ratingKey) { [weak self] in self?.loadData() }
        let navigation = UINavigationController(rootViewController: search)
        navigation.modalPresentationStyle = .pageSheet
        navigation.sheetPresentationController?.detents = [.medium(), .large()]
        navigation.sheetPresentationController?.prefersGrabberVisible = true
        present(navigation, animated: true)
    }

    /// Once a downloaded subtitle shows up in the title's tracks it is the one selected, so the viewer's choice takes effect at once.
    func selectDownloadedSubtitle(in model: MovieDetailModel) {
        guard let before = subtitlesBeforeSearch else { return }
        guard let added = model.item.subtitleStreams.compactMap(\.id).first(where: { !before.contains($0) }) else { return }
        subtitlesBeforeSearch = nil
        selectedSubtitleId = added
        tracksPicked = true
    }
}
