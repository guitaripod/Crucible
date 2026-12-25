import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// Settings › Appearance › Tile Size: the four sizes as small Apple TV screens drawn to scale from the viewer's own artwork,
/// two by two beside the page's title. Select takes a size at once, and every shelf and grid of the app is drawn in it.
final class TVTileSizeViewController: TVScreenViewController {
    private static let columns = 2
    private static let pictureCount = 14
    private static let previewWidth = (TVMetrics.gridWidth - TVSettingsScaffold.Layout.contextWidth - TVSettingsScaffold.Layout.columnGap
        - TVMetrics.gutter * CGFloat(columns - 1)) / CGFloat(columns)

    private let api: APIClient
    private let heading = TVSettingsHeading(title: SettingsCatalog.title(.tileSize), body: SettingsCatalog.explanation(.tileSize))
    private var dataSource: UICollectionViewDiffableDataSource<Int, TileSize>!
    private var posters: [UIImage] = []
    private var stills: [UIImage] = []
    private lazy var artworkSlot = makeTaskSlot()

    init(api: APIClient) {
        self.api = api
        super.init(layout: Self.makeLayout())
        title = SettingsCatalog.title(.tileSize)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func installViews() {
        super.installViews()
        heading.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(heading)
        NSLayoutConstraint.activate([
            heading.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            heading.widthAnchor.constraint(equalToConstant: TVSettingsScaffold.Layout.contextWidth),
            heading.topAnchor.constraint(equalTo: view.topAnchor, constant: TVSettingsScaffold.Layout.contentTop),
        ])
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let cell = UICollectionView.CellRegistration<TVTileSizeCell, TileSize> { [weak self] cell, _, size in
            guard let self else { return }
            let isSelected = size == TileSize.saved()
            let preview = TVTileSizePreview(size: size, isSelected: isSelected, posters: posters, stills: stills)
            cell.show(size, picture: preview.image(width: Self.previewWidth, traits: traitCollection), isSelected: isSelected)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, size in
            collectionView.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: size)
        }
        adopt(dataSource)
        var snapshot = NSDiffableDataSourceSnapshot<Int, TileSize>()
        snapshot.appendSections([0])
        snapshot.appendItems(TileSize.allCases)
        dataSource.apply(snapshot, animatingDifferences: false)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (screen: TVTileSizeViewController, _: UITraitCollection) in
            screen.coversChanged()
        }
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        if posters.isEmpty { loadArtwork() }
    }

    override func initialFocusIndexPath() -> IndexPath? {
        dataSource.indexPath(for: TileSize.saved())
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let size = dataSource.itemIdentifier(for: indexPath), size != TileSize.saved() else { return }
        TileSize.select(size)
        MidgarLog.info("Tile size \(size.rawValue)", category: .ui)
    }

    /// Fills the previews with what was added last to the libraries the viewer shows, covered pictures out of focus as anywhere.
    private func loadArtwork() {
        artworkSlot.run { [weak self, api] in
            let recent = (try? await api.requestContainer(.recentlyAdded(start: 0, size: 60)).Metadata) ?? []
            let shown = recent.filter { $0.librarySectionID.map(LibraryVisibility.isIncluded) ?? true }
            let posterPaths = shown.compactMap { TVHomeContent.card(for: $0, bucket: .recentlyAdded).artworkPath }
            let stillPaths = shown.compactMap { TVHomeContent.card(for: $0, bucket: .continueWatching).artworkPath }
            async let posters = Self.pictures(posterPaths, kind: .poster)
            async let stills = Self.pictures(stillPaths, kind: .backdrop)
            let loaded = await (posters: posters, stills: stills)
            guard let self, !Task.isCancelled else { return }
            self.posters = loaded.posters
            self.stills = loaded.stills
            coversChanged()
        }
    }

    private static func pictures(_ paths: [String], kind: TVImagePipeline.Kind) async -> [UIImage] {
        var pictures: [Int: UIImage] = [:]
        await withTaskGroup(of: (Int, UIImage?).self) { group in
            for (index, path) in paths.uniqued(by: \.self).prefix(pictureCount).enumerated() {
                group.addTask { (index, await TVImagePipeline.load(path: path, pointWidth: 160, scale: 2, kind: kind)) }
            }
            for await (index, picture) in group { pictures[index] = picture }
        }
        return pictures.sorted { $0.key < $1.key }.map(\.value)
    }

    private static func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { _, _ in
            let section = TVShelf.grid(columns: columns, itemHeight: TVTileSizeCell.height(previewWidth: previewWidth))
            section.contentInsets.top = TVSettingsScaffold.Layout.contentTop
            section.contentInsets.leading = TVSettingsScaffold.Layout.contextWidth + TVSettingsScaffold.Layout.columnGap
            return section
        }
    }
}

/// One size: its preview, which lifts with focus as a poster does, over its name and how many posters it puts side by side.
final class TVTileSizeCell: UICollectionViewCell {
    private let preview = UIImageView()
    private let checkmark = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()

    static func height(previewWidth: CGFloat) -> CGFloat {
        (previewWidth * 9 / 16).rounded() + TVMetrics.Card.captionSpacing + ceil(TVFont.cardTitle.lineHeight + TVFont.cardSubtitle.lineHeight) + TVMetrics.Card.captionLabelSpacing
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundConfiguration = .clear()
        clipsToBounds = false
        contentView.clipsToBounds = false
        isAccessibilityElement = true
        preview.adjustsImageWhenAncestorFocused = true
        preview.masksFocusEffectToContents = true
        preview.contentMode = .scaleAspectFit
        checkmark.tintColor = Theme.Color.accent
        checkmark.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: TVFont.cardTitle)
        checkmark.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.font = TVFont.cardTitle
        titleLabel.textColor = Theme.Color.label
        detailLabel.font = TVFont.cardSubtitle
        detailLabel.textColor = Theme.Color.labelSecondary

        let name = UIStackView(arrangedSubviews: [checkmark, titleLabel])
        name.axis = .horizontal
        name.alignment = .center
        name.spacing = Theme.Space.xxs
        let caption = UIStackView(arrangedSubviews: [name, detailLabel])
        caption.axis = .vertical
        caption.alignment = .leading
        caption.spacing = TVMetrics.Card.captionLabelSpacing
        [preview, caption].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview($0)
        }
        NSLayoutConstraint.activate([
            preview.topAnchor.constraint(equalTo: contentView.topAnchor),
            preview.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            preview.heightAnchor.constraint(equalTo: preview.widthAnchor, multiplier: 9.0 / 16),
            caption.topAnchor.constraint(equalTo: preview.focusedFrameGuide.bottomAnchor, constant: TVMetrics.Card.captionSpacing),
            caption.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            caption.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ size: TileSize, picture: UIImage, isSelected: Bool) {
        preview.image = picture
        checkmark.isHidden = !isSelected
        titleLabel.text = size.title
        detailLabel.text = size.detail
        accessibilityIdentifier = "tileSize.\(size.rawValue)"
        accessibilityLabel = size.title
        accessibilityValue = size.detail
        accessibilityTraits = isSelected ? [.button, .selected] : .button
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        coordinator.addCoordinatedAnimations({ self.contentView.layoutIfNeeded() })
    }
}
