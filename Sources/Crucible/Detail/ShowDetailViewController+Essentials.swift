import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// The show page's Essentials bar and its menu: how much of the show to list, the retold range and the skipped episodes,
/// Highlights where there is no guide, and the spoiler shield.
extension ShowDetailViewController {
    func essentialsBarConfiguration(_ model: ShowDetailModel) -> EssentialsBarConfiguration {
        var config = EssentialsBarConfiguration()
        if let plan = model.essentials {
            config.title = EssentialsCopy.barTitle(plan)
            config.detail = EssentialsCopy.barDetail(plan)
            config.source = EssentialsCopy.sourceLine(plan.guide)
        } else {
            config.title = highlightsOnly ? Highlights.title : EssentialsLevel.all.title
        }
        config.menu = essentialsMenu(model)
        return config
    }

    func essentialsMenu(_ model: ShowDetailModel) -> UIMenu {
        var sections: [UIMenuElement] = []
        if let plan = model.essentials {
            let levels = EssentialsLevel.allCases.map { level in
                let action = UIAction(title: level.title, state: plan.choice.level == level ? .on : .off) { [weak self] _ in
                    var choice = plan.choice
                    choice.level = level
                    choice.offered = true
                    self?.saveEssentials(choice)
                }
                action.subtitle = EssentialsCopy.levelSubtitle(plan, level: level)
                return action
            }
            sections.append(UIMenu(options: .displayInline, children: levels))
            var toggles: [UIMenuElement] = []
            if let range = plan.guide.ranges.first {
                let retold = UIAction(title: EssentialsCopy.retoldTitle(range), image: UIImage(systemName: "film"), state: plan.choice.seenRetold ? .on : .off) { [weak self] _ in
                    var choice = plan.choice
                    choice.seenRetold.toggle()
                    choice.offered = true
                    self?.saveEssentials(choice)
                }
                retold.subtitle = EssentialsCopy.retoldSubtitle(range)
                toggles.append(retold)
            }
            if !plan.hiddenKeys.isEmpty {
                toggles.append(UIAction(title: EssentialsCopy.showSkipped, image: UIImage(systemName: "eye"), state: showsSkipped ? .on : .off) { [weak self] _ in
                    self?.showsSkipped.toggle()
                    self?.refreshEpisodes()
                })
            }
            if !toggles.isEmpty { sections.append(UIMenu(options: .displayInline, children: toggles)) }
        } else if !model.highlightKeys.isEmpty {
            let filters = [false, true].map { highlights in
                let action = UIAction(title: highlights ? Highlights.title : EssentialsLevel.all.title, state: highlightsOnly == highlights ? .on : .off) { [weak self] _ in
                    self?.highlightsOnly = highlights
                    self?.refreshEpisodes()
                }
                action.subtitle = highlights ? Highlights.subtitle : nil
                return action
            }
            sections.append(UIMenu(options: .displayInline, children: filters))
        }
        let shield = UIAction(title: SpoilerShield.title, image: UIImage(systemName: "eye.slash"), state: SpoilerShield.isOn(showRatingKey) ? .on : .off) { [weak self] _ in
            guard let self else { return }
            SpoilerShield.set(showRatingKey, on: !SpoilerShield.isOn(showRatingKey))
            Haptics.selection()
            refreshEpisodes()
        }
        shield.subtitle = SpoilerShield.subtitle
        sections.append(UIMenu(options: .displayInline, children: [shield]))
        if model.essentials != nil {
            sections.append(UIAction(title: EssentialsCopy.aboutGuides, image: UIImage(systemName: "info.circle")) { [weak self] _ in
                self?.view.window?.windowScene?.open(EssentialsCopy.guidesURL, options: nil)
            })
        }
        return UIMenu(title: EssentialsCopy.title, children: sections)
    }

    /// Saves a new Essentials choice for this show and redraws the list, Continue and the bar under it.
    func saveEssentials(_ choice: EssentialsChoice) {
        Haptics.selection()
        Task { [weak self] in
            guard let self else { return }
            let plan = await EssentialsCenter.shared.save(choice, showRatingKey: showRatingKey)
            model = model?.replacingEssentials(plan)
            await applySnapshot()
        }
    }

    func answerOffer(accepted: Bool) {
        guard let plan = model?.essentials else { return }
        var choice = plan.choice
        choice.offered = true
        if accepted { choice.level = .skipAnimeOnly }
        saveEssentials(choice)
    }
}
