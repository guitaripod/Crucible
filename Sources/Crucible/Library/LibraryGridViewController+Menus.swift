import CrucibleCore
import CrucibleDesign
import UIKit

/// The chips above the posters and the menus they and the navigation bar open.
extension LibraryGridViewController {
    func selectChip(_ id: String) {
        if id == Self.collectionsChip {
            openCollections()
            return
        }
        guard let filter = LibraryWatchFilter(rawValue: id) else { return }
        model.selectChip(filter)
    }

    func chips() -> [FilterChipsView.Chip] {
        let options = model.options
        var chips = LibraryWatchFilter.allCases.map { filter in
            FilterChipsView.Chip(id: filter.rawValue, title: filter.title, isSelected: options.isChipSelected(filter))
        }
        if !model.genres.isEmpty {
            chips.append(FilterChipsView.Chip(id: "genre", title: options.genreTitle(in: model.genres), isSelected: options.genre != nil, menu: genreMenu(title: String(localized: "Genre"))))
        }
        for facet in model.availableFacets {
            let choices = model.facetChoices[facet] ?? []
            chips.append(FilterChipsView.Chip(
                id: "facet.\(facet.rawValue)",
                title: options.facetTitle(facet, in: choices),
                isSelected: options.facets[facet] != nil,
                menu: facetMenu(facet, title: facet.title)
            ))
        }
        chips.append(FilterChipsView.Chip(id: Self.collectionsChip, title: String(localized: "Collections")))
        chips.append(FilterChipsView.Chip(id: "sort", title: String(localized: "Sort: \(options.sortTitle(for: kind, sources: model.ratingSources))"), menu: sortMenu()))
        return chips
    }

    func optionsMenu() -> UIMenu {
        var children: [UIMenuElement] = [
            sortMenu(),
            UIMenu(title: String(localized: "Show"), options: .displayInline, children: LibraryWatchFilter.allCases.map { filter in
                UIAction(title: filter.title, image: UIImage(systemName: filter.symbol), state: model.options.watch == filter ? .on : .off) { [weak self] _ in
                    Haptics.selection()
                    self?.model.setWatch(filter)
                }
            }),
        ]
        if !model.genres.isEmpty {
            children.append(genreMenu(title: model.options.genreTitle(in: model.genres), image: UIImage(systemName: "tag")))
        }
        for facet in model.availableFacets {
            children.append(facetMenu(facet, title: model.options.facetTitle(facet, in: model.facetChoices[facet] ?? []), image: UIImage(systemName: facet.symbol)))
        }
        if host == nil {
            children.append(UIMenu(options: .displayInline, children: [
                UIAction(title: String(localized: "Collections"), image: UIImage(systemName: "rectangle.stack")) { [weak self] _ in
                    self?.openCollections()
                },
                UIAction(title: String(localized: "Browse Folders"), image: UIImage(systemName: "folder")) { [weak self] _ in
                    self?.openFolderBrowser()
                },
            ]))
        }
        children.append(UIMenu(options: .displayInline, children: [
            UIAction(title: ArrangeCopy.arrangeButtons, image: UIImage(systemName: "arrow.left.arrow.right")) { [weak self] _ in
                self?.arrangeButtons()
            },
        ]))
        return UIMenu(children: children)
    }

    private func sortMenu() -> UIMenu {
        var children = SortMenu.elements(sortChoices, titled: false, onSelect: { [weak self] in self?.model.setSort($0) })
        if model.options.isForYou {
            children.append(UIAction(title: String(localized: "About This Order"), image: UIImage(systemName: "info.circle")) { [weak self] _ in
                self?.showForYouReport()
            })
        }
        return UIMenu(title: ListSortMenu.title, image: SortMenu.symbol, children: children)
    }

    private func showForYouReport() {
        present(ForYouReportSheet(report: ForYouReport(record: ForYouStore.shared.record(model.sectionId), kind: kind)), animated: true)
    }

    private var sortChoices: ListSortMenu { model.options.sortMenu(for: kind, sources: model.ratingSources) }

    private func genreMenu(title: String, image: UIImage? = nil) -> UIMenu {
        var actions = [UIAction(title: String(localized: "All Genres"), state: model.options.genre == nil ? .on : .off) { [weak self] _ in
            Haptics.selection()
            self?.model.setGenre(nil)
        }]
        actions += model.genres.map { genre in
            UIAction(title: genre.title, state: model.options.genre == genre.key ? .on : .off) { [weak self] _ in
                Haptics.selection()
                self?.model.setGenre(genre.key)
            }
        }
        return UIMenu(title: title, image: image, children: actions)
    }

    private func facetMenu(_ facet: LibraryFacet, title: String, image: UIImage? = nil) -> UIMenu {
        var actions = [UIAction(title: facet.allTitle, state: model.options.facets[facet] == nil ? .on : .off) { [weak self] _ in
            Haptics.selection()
            self?.model.setFacet(facet, nil)
        }]
        actions += (model.facetChoices[facet] ?? []).map { choice in
            UIAction(title: facet.display(choice.title), state: model.options.facets[facet] == choice.key ? .on : .off) { [weak self] _ in
                Haptics.selection()
                self?.model.setFacet(facet, choice.key)
            }
        }
        return UIMenu(title: title, image: image, children: actions)
    }

    /// Shows the row of chips and makes it wiggle, for whoever finds it in the menu before they hold a chip.
    private func arrangeButtons() {
        scrollToTop()
        collectionView.layoutIfNeeded()
        let header = collectionView.visibleCells.lazy.compactMap { $0.contentView as? LibraryHeaderContentView }.first
        header?.arrangeChips()
    }
}
