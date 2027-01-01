import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// A cast or crew member's page (`TVPersonViewController`): their portrait down the right over the canvas, name, department
/// and life line as the hero, the biography as the synopsis, links to their pages as the actions, then Known For, a shelf
/// per department, their titles on the server, the rest of the title's cast and the facts. Plex's person record fills it
/// when the account is signed in; without it the page falls back to the server's titles.
@MainActor
final class PersonScreen: DetailScreen {
    private let seed: PersonSeed
    private var person: PersonPage
    private let portrait = PersonPortraitView()
    private let knownFor = ShelfView(header: SectionHeader(title: PersonCopy.knownFor), style: .landscape)
    private var departments: [String: ShelfView] = [:]
    private let library = ShelfView(header: SectionHeader(title: PersonCopy.inYourLibrary), style: .poster)
    private let castmates = ShelfView(header: nil, style: .person)
    /// On a board: the portrait at the top of the side column, and the filmography as one grid under a chip per department
    /// instead of a shelf for each.
    private let portraitCard = PortraitCardView()
    private let departmentChips = ChipRowView()
    private let filmography = ShelfView(header: nil, style: .poster)
    private var department: String?
    private static let sortID = "sort"

    init(api: APIClient, seed: PersonSeed) {
        self.seed = seed
        person = PersonPage(seed: seed)
        super.init(api: api, placeholder: nil)
        insertSubview(portrait, at: 1)
        portrait.source = seed.role.thumb.map { .path($0, .poster) }
        let scrolled = page.onScroll
        page.onScroll = { [weak self] offset in
            scrolled?(offset)
            self?.portrait.scrollOffset = offset
        }
        configureTitleShelf(knownFor)
        knownFor.onFocus = { [weak self] _ in self?.showPortrait() }
        configureLibrary()
        configureCastmates()
        configureTitleShelf(filmography)
        filmography.wraps = true
        filmography.collapsedLines = nil
        departmentChips.onSelect = { [weak self] chip in
            guard let self, self.department != chip.id else { return }
            guard chip.id != Self.sortID else { return self.presentSort() }
            self.department = chip.id
            self.rebuild()
        }
    }

    override var boardPage: DetailBoard.Page? { .person }

    override func boardDidChange() {
        rebuild()
    }

    override var preferredFocusView: View? {
        guard hasContent else { return super.preferredFocusView }
        return startingView ?? super.preferredFocusView
    }

    /// Where the page starts: the person's links when Plex has any, else the first title.
    private var startingView: View? { person.links.isEmpty ? firstCard : actions }

    /// The first card of the first shelf on the page, which the focus starts on when there are no links to begin with.
    private var firstCard: View? {
        let shelves = [knownFor, filmography] + person.filmography.compactMap { departments[$0.type] } + [library, castmates]
        for shelf in shelves where !shelf.isHidden && shelf.superview != nil {
            if let first = shelf.items.first, let card = shelf.card(for: first.id) { return card }
        }
        return nil
    }

    override func fetch() async {
        for await next in PersonPageLoader.pages(seed, api: api) {
            guard !Task.isCancelled else { return }
            adopt(next)
        }
    }

    override func playFromKey() {}

    override func layoutSubviews() {
        super.layoutSubviews()
        portrait.frame = bounds
        portrait.isHidden = board != nil
    }

    override func descendantFocusDidChange(to view: View?) {
        guard let view else { return }
        let titleShelves = [library, filmography] + Array(departments.values)
        if !titleShelves.contains(where: { view.isDescendant(of: $0) }) { showPortrait() }
    }

    private func adopt(_ next: PersonPage) {
        let opening = startingView
        person = next
        if next.isEmpty {
            showUnavailable(unansweredText(next) ?? PersonCopy.noProfile)
            return
        }
        portrait.source = next.portraitPath.map { .path($0, .poster) }
        rebuild()
        settleFocus(opening: opening)
    }

    /// Moves the focus to where the page starts as the person's record arrives, while it still rests where the page put it
    /// before (`opening`), on nothing, or on the empty row of links: the server's titles can come first and the links or
    /// Known For after them. Focus the person moved, here or to the sidebar, stays where they put it.
    private func settleFocus(opening: View?) {
        guard let start = startingView, let window else { return }
        let focused = window.focusedView
        if let focused, focused.isDescendant(of: start) { return }
        if let focused, focused.window === window, focused.isVisible, !(opening.map { focused.isDescendant(of: $0) } ?? false),
           !focused.isDescendant(of: actions), focused.isDescendant(of: page) || !focused.isDescendant(of: self) {
            return
        }
        window.focus.focus(start, animated: false)
        page.setOffset(0, animated: true)
    }

    private func rebuild() {
        let board = boardFor(bounds.size)
        knownFor.setItems(person.knownFor.map(Self.landscapeCard))
        var sections: [(DetailBoard.Slot, View)] = []
        if board != nil, let path = person.portraitPath {
            portraitCard.source = .path(path, .poster)
            sections.append((.portrait, portraitCard))
        }
        if !person.knownFor.isEmpty { sections.append((.knownFor, knownFor)) }
        if board != nil, !person.filmography.isEmpty {
            sections += boardFilmography()
        } else {
            if let sort = sortChip {
                departmentChips.setChips([sort])
                sections.append((.filmography, departmentChips))
            }
            for section in person.filmography {
                let shelf = department(section.type)
                shelf.header = SectionHeader(title: section.title, secondaryText: PersonCopy.credits(section.cards.count))
                shelf.setItems(SortableList.filmography.sorted(section.cards).map(Self.posterCard))
                sections.append((.filmography, shelf))
            }
        }
        library.header = SectionHeader(title: PersonCopy.inYourLibrary, secondaryText: PersonCopy.titles(person.libraryTitles.count))
        library.setItems(person.libraryTitles.map(TitleCards.card))
        if !person.libraryTitles.isEmpty { sections.append((.library, library)) }
        castmates.header = SectionHeader(title: seed.fromTitle.map(PersonCopy.moreFrom) ?? PersonCopy.castAndCrew)
        castmates.setItems(person.castmates.enumerated().map { DetailMapping.person($1, index: $0) })
        if !person.castmates.isEmpty, !person.isLoadingProfile, !person.isLoadingCredits { sections.append((.castmates, castmates)) }
        information.facts = person.facts.map { (key: $0.label, value: $0.value) }
        if !information.facts.isEmpty { sections.append((.information, information)) }
        present(hero: hero(), remoteArtwork: nil, synopsis: synopsisText.map { CoverableText($0) }, synopsisTitle: person.name, actions: linkActions(),
                sections: sections.map(\.1), slots: sections.map(\.0))
    }

    /// The filmography on a board: one grid of the chosen department's titles under a chip per department, so the whole of
    /// it is one click away rather than a shelf for each further down the page.
    private func boardFilmography() -> [(DetailBoard.Slot, View)] {
        let sections = person.filmography
        let chosen = sections.first { $0.type == department } ?? sections[0]
        department = chosen.type
        filmography.header = SectionHeader(title: chosen.title, secondaryText: PersonCopy.credits(chosen.cards.count))
        filmography.setItems(SortableList.filmography.sorted(chosen.cards).map(Self.posterCard))
        let departments = sections.count > 1 ? sections.map {
            ChipRowView.Chip(id: $0.type, title: "\($0.title)  ·  \($0.cards.count)", isSelected: $0.type == chosen.type)
        } : []
        let chips = departments + [sortChip].compactMap { $0 }
        guard !chips.isEmpty else { return [(.filmography, filmography)] }
        departmentChips.setChips(chips)
        return [(.filmography, departmentChips), (.filmography, filmography)]
    }

    /// The filmography's order is the same for every department, so its menu offers what any of them can be sorted by.
    private var sortMenu: ListSortMenu { SortableList.filmography.menu(for: person.filmography.flatMap(\.cards)) }

    private var sortChip: ChipRowView.Chip? {
        let menu = sortMenu
        return menu.isWorthShowing ? ChipRowView.Chip(id: Self.sortID, title: SortMenu.title(menu), opensMenu: true) : nil
    }

    private func presentSort() {
        SortMenu.present(sortMenu, from: departmentChips.frameInWindow(of: Self.sortID) ?? departmentChips.frameInWindow, in: window) { [weak self] key in
            SortableList.filmography.select(key: key)
            self?.rebuild()
        }
    }

    private func hero() -> HeroInfo {
        HeroInfo(eyebrow: person.eyebrow, title: person.name, metaParts: [person.lifeLine, person.sourceLine].compactMap { $0 },
                 titleStyle: .title1, spokenText: person.accessibilityLabel)
    }

    /// Why nothing could be read of the person: nobody to ask without a Plex account, or no answer.
    private func unansweredText(_ page: PersonPage) -> String? {
        guard page.isFallback else { return nil }
        return PersonProfileStore.shared.canAsk(seed.tagKey) ? PersonCopy.profileUnavailable : PersonCopy.signInForProfile
    }

    /// The biography with its Wikipedia credit; when Plex has no profile, why the page holds only the server's titles.
    private var synopsisText: String? {
        if let body = person.biography { return [body, person.biographyCredit].compactMap { $0 }.joined(separator: "\n\n") }
        guard !person.isLoading else { return nil }
        if let unanswered = unansweredText(person) { return unanswered }
        return person.libraryTitles.isEmpty ? PersonCopy.noLibraryTitles : nil
    }

    /// One button per page Plex links the person to, each opening in the browser.
    private func linkActions() -> [DetailAction] {
        person.links.map { link in
            DetailAction(id: "link.\(link.kind)", title: PersonCopy.linkTitle(link.kind), symbol: Self.linkSymbol(link.kind),
                         behaviour: .run { Browser.open(link.url) })
        }
    }

    /// The brand mark for an encyclopedia's link, else the symbol the other platforms draw.
    private static func linkSymbol(_ kind: PlexPersonLink.Kind) -> Symbol {
        Symbol(PersonCopy.linkMark(kind).map { "brand.\($0)" } ?? PersonCopy.linkSymbol(kind))
    }

    private func department(_ type: String) -> ShelfView {
        if let shelf = departments[type] { return shelf }
        let shelf = ShelfView(header: nil, style: .poster)
        configureTitleShelf(shelf)
        departments[type] = shelf
        return shelf
    }

    // MARK: - Cards

    private static func landscapeCard(_ card: PersonCreditCard) -> CardItem {
        var item = CardItem(id: card.id, artwork: card.backdropPath.map { .path($0, .backdrop) }, title: card.title, subtitle: card.caption,
                            progress: card.progress, badgeText: card.isOnServer ? PersonCopy.onServer : nil,
                            placeholderSymbol: card.isShow ? "tv" : "film")
        if let local = card.local { item = item.linked(to: local) }
        return item
    }

    private static func posterCard(_ card: PersonCreditCard) -> CardItem {
        var item = CardItem(id: card.id, artwork: card.posterPath.map { .path($0, .poster) }, title: card.title, subtitle: card.caption,
                            progress: card.progress, badgeText: card.isOnServer ? PersonCopy.onServer : nil,
                            placeholderSymbol: card.isShow ? "tv" : "film")
        if let local = card.local { item = item.linked(to: local) }
        return item
    }

    private func credit(_ id: String) -> PersonCreditCard? {
        person.knownFor.first { $0.id == id } ?? person.filmography.lazy.flatMap(\.cards).first { $0.id == id }
    }

    // MARK: - Shelves

    private func configureTitleShelf(_ shelf: ShelfView) {
        shelf.onActivate = { [weak self] card in
            guard let self, let credit = self.credit(card.id) else { return }
            self.open(credit)
        }
        shelf.onPlay = { [weak self] card in
            guard let self, let local = self.credit(card.id)?.local else { return false }
            return ItemActions.playPause(local, api: self.api, from: self)
        }
        shelf.onContextMenu = { [weak self] card, point in
            guard let self, let credit = self.credit(card.id) else { return }
            self.presentMenu(for: credit, at: point)
        }
        shelf.onFocus = { [weak self] card in self?.showBackdrop(self?.credit(card.id)?.backdropPath) }
    }

    private func configureLibrary() {
        library.onActivate = { [weak self] card in
            guard let self, let title = self.libraryTitle(card.id) else { return }
            ItemActions.openDetail(title, api: self.api, from: self)
        }
        library.onPlay = { [weak self] card in
            guard let self, let title = self.libraryTitle(card.id) else { return false }
            return ItemActions.playPause(title, api: self.api, from: self)
        }
        library.onContextMenu = { [weak self] card, point in
            guard let self, let title = self.libraryTitle(card.id) else { return }
            ItemActions.present(for: title, api: self.api, at: point, in: self) { [weak self] in self?.reload() }
        }
        library.onFocus = { [weak self] card in
            let title = self?.libraryTitle(card.id)
            self?.showBackdrop(title?.art ?? title?.thumb)
        }
    }

    private func configureCastmates() {
        castmates.onActivate = { [weak self] card in
            guard let self, let mate = self.castmate(card.id) else { return }
            self.rootView?.push(PersonScreen(api: self.api, seed: PersonSeed(role: mate, castmates: self.seed.castmates, fromTitle: self.seed.fromTitle)))
        }
        castmates.onContextMenu = { [weak self] card, point in self?.presentPersonMenu(card, at: point) }
    }

    private func libraryTitle(_ id: String) -> PlexMetadata? {
        person.libraryTitles.first { $0.entryID == id }
    }

    private func castmate(_ id: String) -> PlexRole? {
        guard let index = Int(id.dropFirst("cast.".count)), person.castmates.indices.contains(index) else { return nil }
        let mate = person.castmates[index]
        return PersonSeed(role: mate).canOpen ? mate : nil
    }

    // MARK: - Actions

    /// A title the server has opens its page; one it lacks is looked for by name first, then requested from Seerr at once.
    private func open(_ credit: PersonCreditCard) {
        if let local = credit.local {
            ItemActions.openDetail(local, api: api, from: self)
            return
        }
        let api = api
        Task { [weak self] in
            do {
                let local = try await WatchlistService.localMatch(for: credit.target, api: api)
                guard let self else { return }
                if let local {
                    ItemActions.openDetail(local, api: api, from: self)
                } else {
                    SeerrQuickRequest.send(credit.target, api: api, isOnServer: false, from: self)
                }
            } catch {
                self?.alert(String(localized: "Couldn’t Load"), message: ConnectionError.message(for: error))
            }
        }
    }

    /// The server's menu for a title it has; Copy Title and Copy Link for one it lacks.
    private func presentMenu(for credit: PersonCreditCard, at point: Point?) {
        if let local = credit.local {
            ItemActions.present(for: local, api: api, at: point, in: self) { [weak self] in self?.reload() }
            return
        }
        guard let window else { return }
        let frame = window.focusedView?.frameInWindow ?? frameInWindow
        let anchor = Rect(x: point.map { $0.x } ?? frame.minX, y: point.map { $0.y } ?? frame.maxY, width: 1, height: 1)
        let items = [MenuView.Item(id: "copy", title: String(localized: "Copy Title"), symbol: "doc.on.doc")] + (SharedTitles.isAvailable ? [ShareLinks.item] : [])
        let menu = MenuView(title: credit.title, items: items, anchor: anchor)
        menu.onSelect = { [weak self, weak window] chosen in
            guard chosen.id == ShareLinks.item.id else { return window?.copy(credit.title) ?? () }
            if let self { ShareLinks.copy(watchlisted: credit.target, from: self) }
        }
        menu.present(in: window)
    }

    // MARK: - Backdrop

    private func showBackdrop(_ path: String?) {
        guard let path else { return showPortrait() }
        backdrop.show(.path(path, .backdrop))
        portrait.setReceded(true)
    }

    private func showPortrait() {
        backdrop.show(nil)
        portrait.setReceded(false)
    }
}

/// The person's portrait as a card at the top of the board's side column, where the page's own portrait down the right
/// would sit under the column.
@MainActor
private final class PortraitCardView: View {
    private let image = ArtworkView()

    override init(frame: Rect = .zero) {
        super.init(frame: frame)
        image.cornerRadius = Theme.current.metrics.radiusM
        addSubview(image)
    }

    var source: ArtworkSource? {
        get { image.source }
        set { image.source = newValue }
    }

    private func imageSize(width: Float) -> Size {
        let metrics = Theme.current.metrics
        let imageWidth = min(width - pageSideMargin * 2, metrics.tv(620))
        return Size(width: imageWidth, height: (imageWidth * 4 / 3).rounded())
    }

    override func sizeThatFits(_ size: Size) -> Size {
        Size(width: size.width, height: imageSize(width: size.width).height + Theme.current.metrics.tv(24) + Theme.current.metrics.sectionSpacing)
    }

    override func layoutSubviews() {
        let size = imageSize(width: bounds.width)
        image.frame = Rect(x: pageSideMargin, y: Theme.current.metrics.tv(24), width: size.width, height: size.height)
    }
}
