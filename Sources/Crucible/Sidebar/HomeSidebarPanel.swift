import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// The panel of the phone's sidebar: who is watching and on which server, then the outline as a list. It leads with a
/// card of the title Home leads with, its Library, You and Crucible Server headings fold, Crucible Server is a card of
/// its own, a shortcut that needs Pro shows a lock, and Crucible's own mark and version are its last row. Which headings
/// are folded is kept across launches.
final class HomeSidebarPanel: UIView {
    enum Part: Hashable {
        case outline(SidebarOutline.Section.Kind)
        case about
    }

    enum Item: Hashable {
        case heading(SidebarOutline.Section.Kind)
        case row(SidebarOutline.Destination)
        case about
    }

    var onSelect: ((SidebarOutline.Destination) -> Void)?
    /// A tap on a shortcut that needs Pro.
    var onLocked: ((SidebarOutline.Destination) -> Void)?
    var onProfile: (() -> Void)?
    var onAbout: (() -> Void)?

    static let fallbackRadius: CGFloat = 30

    /// Crucible's crystal at the size of a row's symbol.
    private static let crystal: UIImage? = CrystalGlyphView.picture(side: 22, scale: 3).map { UIImage(cgImage: $0, scale: 3, orientation: .up) }

    /// A row's highlight as the system's sidebar draws it, kept off the panel's trailing edge. From iOS 26 the system
    /// runs the highlight to the list's own trailing edge, counting on a margin outside the list that this panel
    /// does not have; before that it insets both sides itself.
    static func rowBackground() -> UIBackgroundConfiguration {
        var background = UIBackgroundConfiguration.listSidebarCell()
        if #available(iOS 26.0, *) {
            background.backgroundInsets.trailing = 12
        }
        return background
    }

    private let glass = Glass.effectView(fallback: .systemChromeMaterial)
    private let profile = SidebarProfileButton()
    private lazy var list = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
    private var dataSource: UICollectionViewDiffableDataSource<Part, Item>!
    private(set) var outline = SidebarOutline(.init())
    private var rows: [SidebarOutline.Destination: SidebarOutline.Row] = [:]

    override init(frame: CGRect) {
        super.init(frame: frame)
        build()
        configureDataSource()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The element VoiceOver lands on when the sidebar opens.
    var firstElement: UIView { profile }

    private func build() {
        tintColor = Theme.Color.accentText
        Glass.concentricCorners(glass, fallbackRadius: Self.fallbackRadius, minimum: Self.fallbackRadius)
        glass.clipsToBounds = true
        glass.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)
        if !Glass.isAvailable {
            layer.shadowColor = UIColor.black.cgColor
            layer.shadowOpacity = 0.3
            layer.shadowRadius = 24
            layer.shadowOffset = CGSize(width: 0, height: 8)
        }

        list.backgroundColor = .clear
        list.delegate = self
        list.alwaysBounceVertical = true
        list.showsVerticalScrollIndicator = false
        list.isPrefetchingEnabled = false
        list.contentInset.top = Theme.Space.xxs
        list.accessibilityIdentifier = "sidebar.list"

        profile.addAction(UIAction { [weak self] _ in self?.onProfile?() }, for: .primaryActionTriggered)

        let content = glass.contentView
        for view in [profile, list] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        let safe = content.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),

            profile.topAnchor.constraint(equalTo: safe.topAnchor, constant: Theme.Space.xs),
            profile.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            profile.trailingAnchor.constraint(equalTo: safe.trailingAnchor),

            list.topAnchor.constraint(equalTo: profile.bottomAnchor),
            list.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            list.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !Glass.isAvailable else { return }
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: Self.fallbackRadius).cgPath
    }

    /// Every section is a list of the system's sidebar kind on the panel's own glass; the lead and the places at the top
    /// and Crucible's mark at the end have no heading.
    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] index, environment in
            var configuration = UICollectionLayoutListConfiguration(appearance: .sidebar)
            configuration.backgroundColor = .clear
            configuration.showsSeparators = false
            switch self?.dataSource?.sectionIdentifier(for: index) {
            case .outline(.resume), .outline(.places), .about, nil: configuration.headerMode = .none
            case .outline: configuration.headerMode = .firstItemInSection
            }
            return NSCollectionLayoutSection.list(using: configuration, layoutEnvironment: environment)
        }
    }

    private func configureDataSource() {
        let heading = UICollectionView.CellRegistration<UICollectionViewListCell, SidebarOutline.Section.Kind> { [weak self] cell, _, kind in
            var content = UIListContentConfiguration.sidebarHeader()
            content.text = self?.outline.sections.first { $0.kind == kind }?.title
            cell.contentConfiguration = content
            cell.accessories = [.outlineDisclosure(options: UICellAccessory.OutlineDisclosureOptions(style: .header))]
            cell.accessibilityIdentifier = "sidebar.section.\(kind.rawValue)"
        }
        let row = UICollectionView.CellRegistration<UICollectionViewListCell, SidebarOutline.Destination> { [weak self] cell, _, destination in
            self?.draw(cell, destination)
        }
        let lead = UICollectionView.CellRegistration<SidebarLeadCell, SidebarOutline.Destination> { [weak self] cell, _, destination in
            self?.draw(cell, destination)
        }
        let invitation = UICollectionView.CellRegistration<SidebarServerInvitationCell, SidebarOutline.Destination> { [weak self] cell, _, destination in
            self?.draw(cell, destination)
        }
        let server = UICollectionView.CellRegistration<SidebarServerCell, SidebarOutline.Destination> { [weak self] cell, _, destination in
            self?.draw(cell, destination)
        }
        let about = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { cell, _, _ in
            var content = UIListContentConfiguration.sidebarCell()
            content.text = "Crucible \(AppInfo.versionSummary)"
            content.textProperties.font = Theme.Font.footnote
            content.textProperties.color = Theme.Color.labelSecondary
            content.image = Self.crystal
            cell.contentConfiguration = content
            cell.backgroundConfiguration = Self.rowBackground()
            cell.accessibilityLabel = String(localized: "About Crucible")
            cell.accessibilityValue = AppInfo.versionSummary
            cell.accessibilityIdentifier = "sidebar.about"
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: list) { collectionView, indexPath, item in
            switch item {
            case .heading(let kind): collectionView.dequeueConfiguredReusableCell(using: heading, for: indexPath, item: kind)
            case .row(let destination):
                switch destination {
                case .resume: collectionView.dequeueConfiguredReusableCell(using: lead, for: indexPath, item: destination)
                case .serverSetup: collectionView.dequeueConfiguredReusableCell(using: invitation, for: indexPath, item: destination)
                case .server: collectionView.dequeueConfiguredReusableCell(using: server, for: indexPath, item: destination)
                default: collectionView.dequeueConfiguredReusableCell(using: row, for: indexPath, item: destination)
                }
            case .about: collectionView.dequeueConfiguredReusableCell(using: about, for: indexPath, item: item)
            }
        }
        dataSource.sectionSnapshotHandlers.willCollapseItem = { [weak self] item in self?.keep(item, folded: true) }
        dataSource.sectionSnapshotHandlers.willExpandItem = { [weak self] item in self?.keep(item, folded: false) }
    }

    #if DEBUG
    /// Scrolls the list to its end. A launch slowed for a recording (`MidgarFilmPace`) animates the way there itself,
    /// because a scroll view's own animation keeps life speed inside a slowed window, and eases out as a flick does.
    func debugScrollToEnd() {
        list.layoutIfNeeded()
        let end = CGPoint(x: 0, y: max(-list.adjustedContentInset.top, list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height))
        guard MidgarFilmPace.isSlowed else { return list.setContentOffset(end, animated: true) }
        UIView.animate(withDuration: 0.6, delay: 0, options: .curveEaseOut) { self.list.contentOffset = end }
    }
    #endif

    /// Draws the cell of `destination` from the outline as it is now: a card for the lead and for Crucible Server, a row
    /// of the system's sidebar for everything else, with a lock where the row needs Pro.
    private func draw(_ cell: UICollectionViewCell, _ destination: SidebarOutline.Destination) {
        cell.accessibilityIdentifier = "sidebar.\(destination.identifier)"
        switch cell {
        case let cell as SidebarLeadCell:
            outline.lead.map(cell.show)
        case let cell as SidebarServerInvitationCell:
            cell.show()
        case let cell as SidebarServerCell:
            guard case .paired(let card) = outline.server else { return }
            cell.show(card)
        case let cell as UICollectionViewListCell:
            guard let row = rows[destination] else { return }
            var content = UIListContentConfiguration.sidebarCell()
            content.text = row.title
            content.image = UIImage(systemName: row.symbol)
            cell.contentConfiguration = content
            cell.backgroundConfiguration = Self.rowBackground()
            cell.accessories = (row.badge.map { [.label(text: $0)] } ?? []) + (row.isLocked ? [Self.lock()] : [])
            cell.accessibilityLabel = row.isLocked ? HomeSidebarCopy.locked(row.title) : nil
        default:
            break
        }
    }

    /// The small lock at the end of a shortcut that comes with Pro.
    private static func lock() -> UICellAccessory {
        let image = UIImageView(image: UIImage(systemName: "lock.fill", withConfiguration: UIImage.SymbolConfiguration(font: Theme.Font.caption1)))
        image.tintColor = Theme.Color.labelTertiary
        image.isAccessibilityElement = false
        return .customView(configuration: .init(customView: image, placement: .trailing(displayed: .always)))
    }

    /// Shows `outline` under who is watching, with the tab in front marked as where the viewer is. An outline already showing is
    /// left as it is, folds and scroll position with it; a row that stays but shows something else is drawn again.
    func show(_ outline: SidebarOutline, standingOn place: String?, name: String, server: String) {
        profile.show(name: name, server: server)
        defer { stand(on: place) }
        guard outline != self.outline else { return }
        let redrawn = outline.redrawn(since: self.outline)
        let sameRows = outline.sections.map { [$0.title ?? ""] + $0.rows.map(\.destination.identifier) } == self.outline.sections.map { [$0.title ?? ""] + $0.rows.map(\.destination.identifier) }
        self.outline = outline
        rows = outline.rows
        if !sameRows { applySnapshots() }
        redraw(redrawn)
    }

    /// Marks the row of the tab the viewer is on, by the tab's name, and no row when the sidebar has none for it.
    func stand(on place: String?) {
        let standing = place.flatMap { outline.row($0) }.flatMap { dataSource.indexPath(for: .row($0.destination)) }
        for selected in list.indexPathsForSelectedItems ?? [] where selected != standing {
            list.deselectItem(at: selected, animated: false)
        }
        if let standing { list.selectItem(at: standing, animated: false, scrollPosition: []) }
    }

    private func applySnapshots() {
        var sections = NSDiffableDataSourceSnapshot<Part, Item>()
        sections.appendSections(outline.sections.map { .outline($0.kind) } + [.about])
        sections.appendItems([.about], toSection: .about)
        dataSource.apply(sections, animatingDifferences: false)
        let folded = SidebarFolds.folded
        for section in outline.sections {
            var snapshot = NSDiffableDataSourceSectionSnapshot<Item>()
            let items = section.rows.map { Item.row($0.destination) }
            if section.title == nil {
                snapshot.append(items)
            } else {
                let heading = Item.heading(section.kind)
                snapshot.append([heading])
                snapshot.append(items, to: heading)
                if !folded.contains(section.kind.rawValue) { snapshot.expand([heading]) }
            }
            dataSource.apply(snapshot, to: .outline(section.kind), animatingDifferences: false)
        }
    }

    /// Draws again the cells on screen of rows that kept their place and changed what they show. The list makes no cell
    /// ahead of showing it, so a row out of sight is drawn from the new outline when it comes in.
    private func redraw(_ destinations: [SidebarOutline.Destination]) {
        for destination in destinations {
            guard let indexPath = dataSource.indexPath(for: .row(destination)), let cell = list.cellForItem(at: indexPath) else { continue }
            draw(cell, destination)
        }
    }

    private func keep(_ item: Item, folded: Bool) {
        guard case .heading(let kind) = item else { return }
        SidebarFolds.set(kind.rawValue, folded: folded)
        Haptics.selection()
    }
}

extension HomeSidebarPanel: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .row, .about: true
        case .heading, nil: false
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .row(let destination):
            Haptics.selection()
            if rows[destination]?.isLocked == true {
                onLocked?(destination)
            } else {
                onSelect?(destination)
            }
        case .about:
            Haptics.selection()
            onAbout?()
        case .heading, nil:
            break
        }
    }
}

/// Which of the sidebar's headings the viewer has folded, kept across launches.
enum SidebarFolds {
    private static let key = "phone.sidebarFoldedSections"

    static var folded: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }

    static func set(_ section: String, folded isFolded: Bool) {
        var all = folded
        if isFolded { all.insert(section) } else { all.remove(section) }
        UserDefaults.standard.set(all.sorted(), forKey: key)
    }
}

/// The head of the sidebar: the viewer's monogram and name over the server they are on. It opens You.
private final class SidebarProfileButton: UIControl {
    private let avatar = MonogramView(diameter: 44, font: Theme.Font.scaled(.headline, 17, .bold, maximum: 22))
    private let nameLabel = UILabel()
    private let serverLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        avatar.isUserInteractionEnabled = false
        nameLabel.font = Theme.Font.headline
        nameLabel.textColor = Theme.Color.label
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.numberOfLines = 2
        serverLabel.font = Theme.Font.footnote
        serverLabel.textColor = Theme.Color.labelSecondary
        serverLabel.adjustsFontForContentSizeCategory = true
        serverLabel.numberOfLines = 2

        let text = UIStackView(arrangedSubviews: [nameLabel, serverLabel])
        text.axis = .vertical
        text.spacing = 2
        let chevron = UIImageView(image: UIImage(systemName: "chevron.forward", withConfiguration: UIImage.SymbolConfiguration(font: Theme.Font.footnoteSemibold)))
        chevron.tintColor = Theme.Color.labelTertiary
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [avatar, text, chevron])
        row.axis = .horizontal
        row.spacing = Theme.Space.s
        row.alignment = .center
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: Theme.Space.s),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Theme.Space.s),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityIdentifier = "sidebar.profile"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.55 : 1 }
    }

    func show(name: String, server: String) {
        avatar.configure(name: name)
        nameLabel.text = name
        serverLabel.text = server
        accessibilityLabel = String(localized: "Profile & Settings", comment: "Sidebar row that opens the You page")
        accessibilityValue = "\(name), \(server)"
    }
}
