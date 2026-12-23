import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// A Discover person's page (`DiscoveryPersonViewController`): their name and portrait, where and when they were born, what
/// they have done, and the movies and shows Trakt credits them with, each opening where it belongs.
@MainActor
final class DiscoverPersonScreen: ScreenView {
    private let personID: Int
    private let api: APIClient
    private let page = PageView()
    private let header = DiscoverPersonHeader()
    private let biography = DiscoverParagraphView(text: "")
    private let biographySection: DiscoverHeadingStack
    private let knownFor = SectionTitleView(title: DiscoveryCopy.knownFor)
    private let movies = ShelfView(header: SectionHeader(title: DiscoveryCopy.movies), style: .discoverPoster)
    private let shows = ShelfView(header: SectionHeader(title: DiscoveryCopy.shows), style: .discoverPoster)
    private let skeleton = SkeletonShelfView(style: .poster)
    private let availability: DiscoverAvailabilityLoader
    private var coverWatch: CoverWatch?

    private var person: DiscoveryPerson?
    private var isLoading = true
    private var liveTask: Task<Void, Never>?
    private var presentedFailure = false

    init(personID: Int, api: APIClient, name: String?, headshot: URL?) {
        self.personID = personID
        self.api = api
        availability = DiscoverAvailabilityLoader(api: api)
        biographySection = DiscoverHeadingStack(title: DiscoveryCopy.biography, content: biography)
        super.init()
        addSubview(page)
        skeleton.count = 4
        page.onScroll = { [weak self] offset in self?.rootView?.contentScrolled(offset: offset) }
        header.configure(name: name ?? "", headshot: headshot, birthday: nil, birthplace: nil)
        availability.onChange = { [weak self] in self?.updateCards() }
        coverWatch = CoverWatch { [weak self] in self?.updateCards() }
        movies.onActivate = { [weak self] card in self?.open(card) }
        shows.onActivate = { [weak self] card in self?.open(card) }
        movies.onContextMenu = { [weak self] card, point in self?.menu(card, at: point) }
        shows.onContextMenu = { [weak self] card, point in self?.menu(card, at: point) }
        movies.onPlay = { [weak self] card in self?.primary(card) ?? false }
        shows.onPlay = { [weak self] card in self?.primary(card) ?? false }
        rebuild()
    }

    override var preferredFocusView: View? {
        if let first = firstCard(of: movies) { return first }
        return firstCard(of: shows)
    }

    private func firstCard(of shelf: ShelfView) -> View? {
        shelf.items.first.flatMap { shelf.card(for: $0.id) }
    }

    override var remembersFocus: Bool { true }

    override func screenDidAppear() {
        if let person {
            availability.reset()
            availability.seed(person.movies + person.shows)
            availability.load(person.movies + person.shows)
            updateCards()
            return
        }
        guard liveTask == nil else { return }
        load()
    }

    override func screenWillDisappear() {
        liveTask?.cancel()
        liveTask = nil
        availability.cancelAll()
    }

    private func load() {
        liveTask?.cancel()
        isLoading = true
        presentedFailure = false
        rebuild()
        let id = personID
        liveTask = Task { [weak self] in
            do {
                let loaded = try await DiscoveryStore.shared.person(id: id)
                guard !Task.isCancelled, let self else { return }
                self.adopt(loaded)
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.fail(error)
            }
        }
    }

    private func adopt(_ loaded: DiscoveryPerson) {
        person = loaded
        isLoading = false
        liveTask = nil
        presentedFailure = false
        header.configure(name: loaded.name, headshot: loaded.headshotURL, birthday: loaded.birthday, birthplace: loaded.birthplace)
        biography.text = loaded.biography ?? ""
        availability.seed(loaded.movies + loaded.shows)
        availability.load(loaded.movies + loaded.shows)
        rebuild()
        if !containsFocus, let target = preferredFocusView { window?.focus.focus(target, animated: false) }
    }

    private func fail(_ error: Error) {
        isLoading = false
        liveTask = nil
        rebuild()
        guard !presentedFailure, let window else { return }
        presentedFailure = true
        AlertView(title: DiscoveryCopy.loadFailed, message: error.localizedDescription, actions: [
            AlertView.Action(String(localized: "Retry", comment: "Button that tries loading a Discover person again"), handler: { [weak self] in
                self?.presentedFailure = false
                self?.load()
            }),
            AlertView.Action(String(localized: "Cancel"), role: .cancel, handler: { [weak self] in self?.presentedFailure = false }),
        ]).present(in: window)
    }

    func reload() {
        person = nil
        presentedFailure = false
        load()
    }

    private func rebuild() {
        biographySection.isHidden = biography.text.isEmpty
        knownFor.isHidden = movies.items.isEmpty && shows.items.isEmpty
        movies.isHidden = movies.items.isEmpty
        shows.isHidden = shows.items.isEmpty
        if person != nil { updateCards() }
        var sections: [View] = [header]
        if isLoading, person == nil {
            sections.append(skeleton)
        } else if person != nil {
            sections.append(contentsOf: [biographySection, knownFor, movies, shows])
        }
        page.setSections(sections)
        page.setNeedsLayout()
    }

    private func updateCards() {
        guard let person else { return }
        var seen = Set<String>()
        movies.setItems(person.movies.filter { seen.insert($0.id).inserted }
            .map { DiscoverCards.card(for: $0, availability: availability.state(for: $0.id)) })
        shows.setItems(person.shows.filter { seen.insert($0.id).inserted }
            .map { DiscoverCards.card(for: $0, availability: availability.state(for: $0.id)) })
        movies.isHidden = movies.items.isEmpty
        shows.isHidden = shows.items.isEmpty
        knownFor.isHidden = movies.items.isEmpty && shows.items.isEmpty
        page.setNeedsLayout()
    }

    private func item(_ card: CardItem) -> DiscoveryItem? {
        guard let person else { return nil }
        return (person.movies + person.shows).first { $0.id == card.id }
    }

    private func open(_ card: CardItem) {
        guard let item = item(card) else { return }
        DiscoverActions.open(item, api: api, from: self, availability: availability.state(for: item.id))
    }

    private func menu(_ card: CardItem, at point: Point?) {
        guard let item = item(card) else { return }
        DiscoverActions.menu(for: item, api: api, from: self, availability: availability.state(for: item.id), at: point,
                             allowsNotInterested: false)
    }

    private func primary(_ card: CardItem) -> Bool {
        guard let item = item(card) else { return false }
        DiscoverActions.primary(item, api: api, from: self, availability: availability.state(for: item.id))
        return true
    }

    override func layoutSubviews() {
        page.frame = bounds
        page.topInset = Theme.current.metrics.tabBarClearance
    }
}

/// A person's portrait, their name and, when Trakt knows them, where and when they were born (`DiscoveryPersonHeader`).
@MainActor
final class DiscoverPersonHeader: View {
    private let headshot = ArtworkView()
    private var name = ""
    private var birthday: String?
    private var birthplace: String?

    override init(frame: Rect = .zero) {
        super.init(frame: frame)
        headshot.cornerRadius = Theme.current.metrics.cardCornerRadius
        headshot.fillsUntilLoaded = false
        addSubview(headshot)
    }

    override var accessibilityRole: AccessibilityRole { name.isEmpty ? .none : .heading }
    override var accessibilityLabel: String? {
        [name, birthday.map { "\(DiscoveryCopy.born) \($0)" }, birthplace.map { "\(DiscoveryCopy.birthplace) \($0)" }]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". ")
    }

    func configure(name: String, headshot url: URL?, birthday: Date?, birthplace: String?) {
        self.name = name
        self.birthday = birthday.map(DiscoverFacts.day)
        self.birthplace = birthplace
        headshot.source = DiscoverArt.headshot(url)
        setNeedsLayout()
        superview?.setNeedsLayout()
        setNeedsDisplay()
    }

    private struct Layout {
        var portrait: Rect
        var name: TextLayout
        var born: TextLayout?
        var place: TextLayout?
        var height: Float
    }

    private func layout(width: Float, scale: Float) -> Layout {
        let metrics = Theme.current.metrics
        let type = Theme.current.type
        let margin = metrics.sideMargin
        let portraitWidth = metrics.tv(180)
        let portrait = Rect(x: margin, y: 0, width: portraitWidth, height: (portraitWidth * 1.5).rounded())
        let textX = portrait.maxX + metrics.tv(40)
        let column = max(width - textX - margin, metrics.tv(200))
        let name = TextLayout(self.name, font: type.title2, maxWidth: column, maxLines: 2, scale: scale)
        let born = birthday.map { TextLayout("\(DiscoveryCopy.born) \($0)", font: type.callout, maxWidth: column, scale: scale) }
        let place = birthplace.map { TextLayout("\(DiscoveryCopy.birthplace) \($0)", font: type.callout, maxWidth: column, maxLines: 2, scale: scale) }
        var y = name.size.height
        if let born {
            y += metrics.tv(10)
            y += born.size.height
        }
        if let place {
            y += metrics.tv(6)
            y += place.size.height
        }
        return Layout(portrait: portrait, name: name, born: born, place: place, height: max(portrait.maxY, y) + metrics.tv(32))
    }

    override func sizeThatFits(_ size: Size) -> Size {
        Size(width: size.width, height: layout(width: size.width, scale: window?.scale ?? 1).height)
    }

    override func layoutSubviews() {
        headshot.frame = layout(width: frame.width, scale: window?.scale ?? 1).portrait
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let palette = Theme.current.palette
        let metrics = Theme.current.metrics
        let laidOut = layout(width: frame.width, scale: scale)
        let textX = laidOut.portrait.maxX + metrics.tv(40)
        var y: Float = 0
        context.text(laidOut.name, at: Point(x: textX, y: y), color: palette.label)
        y += laidOut.name.size.height
        if let born = laidOut.born {
            y += metrics.tv(10)
            context.text(born, at: Point(x: textX, y: y), color: palette.labelSecondary)
            y += born.size.height
        }
        if let place = laidOut.place {
            y += metrics.tv(6)
            context.text(place, at: Point(x: textX, y: y), color: palette.labelSecondary)
        }
    }
}

extension DiscoverPersonScreen: Reloadable {}
