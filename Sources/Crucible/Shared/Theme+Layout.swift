import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

extension Theme {
    enum Size {
        static let posterRailWidth: CGFloat = 120
        static let landscapeCardWidth: CGFloat = 232
        static let landscapeCardHeight: CGFloat = 130
        static let episodeThumbWidth: CGFloat = 132
        static let castAvatar: CGFloat = 72
        static let primaryButtonHeight: CGFloat = 52
        static let iconButton: CGFloat = 44
        static let minTarget: CGFloat = 44
        static let heroCardHeight: CGFloat = 288
        static let posterAspect: CGFloat = 1.5
        static let captionBlockHeight: CGFloat = 50
    }

    static let cornerRadius: CGFloat = Radius.s
    static let cornerRadiusSmall: CGFloat = Radius.xs
    static let cornerRadiusLarge: CGFloat = Radius.m

    /// How much room a screen has, read from its own size (an iPad window, a Split View half, a phone) and never from the device, so a
    /// narrow iPad window lays out like a phone and a large one gets bigger artwork. A short screen (a phone on its side) stays compact.
    enum Room: Comparable {
        case compact, regular, wide

        init(width: CGFloat, height: CGFloat = .greatestFiniteMagnitude) {
            if width < 600 || height < 500 {
                self = .compact
            } else {
                self = width < 1000 ? .regular : .wide
            }
        }

        @MainActor
        init(_ environment: NSCollectionLayoutEnvironment) {
            let size = environment.container.effectiveContentSize
            self.init(width: size.width, height: environment.container.contentSize.height)
        }

        /// The side margin of content: the phone's 16 points, or the system's 20 once there is room, so rows line up with the large title.
        var gutter: CGFloat { self == .compact ? Space.m : 20 }

        var posterRailWidth: CGFloat {
            switch self {
            case .compact: return Size.posterRailWidth
            case .regular: return 150
            case .wide: return 170
            }
        }

        var landscapeCardWidth: CGFloat {
            switch self {
            case .compact: return Size.landscapeCardWidth
            case .regular: return 288
            case .wide: return 328
            }
        }

        var castWidth: CGFloat { self == .compact ? 78 : 96 }
    }

    /// The widest a column of running text or controls grows on a large screen before it reads as a banner.
    static let readableWidth: CGFloat = 720

    /// The least room a column held to `maxWidth` may leave beside it: less reads as a margin gone wrong, as on an 11-inch iPad held upright.
    private static let leastRoomBeside: CGFloat = 100

    /// How much of `available` a column takes that should grow no wider than `maxWidth`: all of it where that would leave only a strip.
    static func columnWidth(of available: CGFloat, maxWidth: CGFloat) -> CGFloat {
        available < maxWidth + leastRoomBeside ? available : maxWidth
    }

    /// The room the system's side bar takes from a screen, as insets a section can add to its own. Only the bar's own edge
    /// counts: a sidebar column already shrinks the view and shows up in its safe area too, and insetting for it again
    /// would push the content into the middle. The bar's edge is directional and the safe area is physical.
    @MainActor static func barInsets(of view: UIView) -> NSDirectionalEdgeInsets {
        #if canImport(UIKit, _version: 9127.0.85)
        guard #available(iOS 27.1, *) else { return .zero }
        let safe = view.safeAreaInsets
        let leadingIsLeft = view.effectiveUserInterfaceLayoutDirection == .leftToRight
        switch view.traitCollection.verticalBarEdge {
        case .leading:
            return NSDirectionalEdgeInsets(top: 0, leading: leadingIsLeft ? safe.left : safe.right, bottom: 0, trailing: 0)
        case .trailing:
            return NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: 0, trailing: leadingIsLeft ? safe.right : safe.left)
        case .unspecified:
            return .zero
        @unknown default:
            return .zero
        }
        #else
        return .zero
        #endif
    }

    /// A rail's card width for the room it really has beside the bar: whole cards fill the visible width instead of the
    /// last one running under the bar, and no card grows past the width the room asked for.
    static func railWidth(preferred: CGFloat, minimum: CGFloat, available: CGFloat, gap: CGFloat) -> CGFloat {
        guard available > 0 else { return preferred }
        var count = max(1, Int(((available + gap) / (preferred + gap)).rounded(.down)))
        while CGFloat(count + 1) * minimum + CGFloat(count) * gap <= available { count += 1 }
        let width = (available - gap * CGFloat(count - 1)) / CGFloat(count)
        return min(preferred, max(minimum, width))
    }

    /// Insets that start a section at the gutter and, when `maxWidth` is given, stop it there so text and buttons keep a readable
    /// length on a large screen. On a phone this is the usual 16 points on both sides.
    @MainActor static func sideInsets(_ environment: NSCollectionLayoutEnvironment, maxWidth: CGFloat? = nil) -> NSDirectionalEdgeInsets {
        let room = Room(environment)
        let width = environment.container.effectiveContentSize.width
        let leading = room.gutter
        var trailing = room.gutter
        if let maxWidth, room != .compact {
            trailing = width - leading - columnWidth(of: width - leading - trailing, maxWidth: maxWidth)
        }
        return NSDirectionalEdgeInsets(top: 0, leading: leading, bottom: 0, trailing: trailing)
    }

    /// A list section kept to the readable width and centred once the screen is wide enough; a phone keeps the system list insets.
    @MainActor static func centerReadable(_ section: NSCollectionLayoutSection, _ environment: NSCollectionLayoutEnvironment, maxWidth: CGFloat = readableWidth) {
        let width = environment.container.effectiveContentSize.width
        let spare = width - section.contentInsets.leading - section.contentInsets.trailing - maxWidth
        guard Room(environment) != .compact, spare > 0 else { return }
        section.contentInsets.leading += spare / 2
        section.contentInsets.trailing += spare / 2
    }

    static let padding: CGFloat = Space.m
    static let spacingSmall: CGFloat = Space.xs
    static let spacingMedium: CGFloat = Space.s
    static let spacing: CGFloat = 10
    static let buttonHeight: CGFloat = Size.iconButton

    @MainActor static func quickPlay(
        api: APIClient,
        item: PlexMetadata,
        from vc: UIViewController,
        resumePosition override: Double? = nil,
        queue: PlaybackQueue? = nil
    ) -> PlayerCoordinator {
        MidgarLog.notice("Quick play tapped ratingKey=\(item.id) type=\(item.mediaType)", category: .playback)
        let meta = PlayerCoordinator.Metadata(
            title: item.visibleTitle,
            showName: item.grandparentTitle,
            seasonNumber: item.parentIndex,
            episodeNumber: item.index,
            posterPath: item.plainThumb ?? item.grandparentThumb,
            duration: item.durationSecs
        )
        let offlineAsset = DownloadManager.shared.offlineAsset(for: item.id)
        let offlineResume = offlineAsset != nil ? DownloadManager.shared.item(for: item.id)?.resumeSecs : nil
        let resumePosition = override ?? (item.isWatched ? 0 : offlineResume ?? item.positionSecs)
        let coordinator = PlayerCoordinator(
            api: api,
            ratingKey: item.id,
            mediaType: item.mediaType,
            showRatingKey: item.grandparentRatingKey,
            seasonRatingKey: item.parentRatingKey,
            resumePosition: resumePosition,
            metadata: meta,
            offlineAsset: offlineAsset,
            queue: queue,
            serverStart: override == nil ? .resume : nil
        )
        coordinator.present(from: vc)
        return coordinator
    }

    /// Plays `item` as a Play button does: a show or season starts the episode its page's Play button offers
    /// (`StartEpisode`), anything else plays itself. `started` keeps the coordinator once playback is on its way.
    @MainActor static func playTitle(
        api: APIClient,
        item: PlexMetadata,
        from vc: UIViewController,
        resumePosition: Double? = nil,
        started: @escaping @MainActor (PlayerCoordinator) -> Void
    ) {
        guard StartEpisode.applies(to: item) else {
            started(quickPlay(api: api, item: item, from: vc, resumePosition: resumePosition))
            return
        }
        Task { @MainActor [weak vc] in
            guard let found = await StartEpisode.find(item, api: api), let vc, vc.viewIfLoaded?.window != nil else { return }
            started(quickPlay(api: api, item: found.episode, from: vc, resumePosition: StartEpisode.position(for: found)))
        }
    }

    /// Poster grid whose column count follows the library-density preference, so a phone shows three
    /// columns by default, two or four on request; wider containers add columns on top of that. `aspect` is the
    /// height over width every card's artwork takes, the shape most of the grid's artwork has; `captions` is false for
    /// a grid whose cards show artwork alone.
    ///
    /// Rows of poster cards have an exact height, so the list never measures a card, never moves one it has placed and knows its
    /// length however fast it is scrolled; `fitsCards` measures them instead, for cards of another kind. `trailing` keeps at least
    /// that much room at the trailing edge.
    @MainActor static func gridLayout(
        environment: NSCollectionLayoutEnvironment,
        aspect: CGFloat = Size.posterAspect,
        captions: Bool = true,
        fitsCards: Bool = false,
        trailing: CGFloat = 0
    ) -> NSCollectionLayoutSection {
        let containerWidth = environment.container.effectiveContentSize.width
        let columns = gridColumns(forWidth: containerWidth, aspect: aspect)
        let gutter: CGFloat = 10
        let margin = Room(environment).gutter
        let trailingMargin = max(margin, trailing)
        let availableWidth = containerWidth - margin - trailingMargin - (gutter * CGFloat(columns - 1))
        let itemWidth = max(1, availableWidth / CGFloat(columns))
        let caption = captions ? PosterCaption.gap + PosterCaption.height(environment.traitCollection) : 0
        let rowHeight = ceil(itemWidth * aspect + caption)
        let height = fitsCards ? NSCollectionLayoutDimension.estimated(rowHeight) : .absolute(rowHeight)

        let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0 / CGFloat(columns)), heightDimension: height)
        let item = NSCollectionLayoutItem(layoutSize: itemSize)
        let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: height)
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, repeatingSubitem: item, count: columns)
        group.interItemSpacing = .fixed(gutter)
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = Space.s + 2
        section.contentInsets = NSDirectionalEdgeInsets(top: Space.s, leading: margin, bottom: Space.m, trailing: trailingMargin)
        return section
    }

    /// A horizontally scrolling rail; at the largest accessibility sizes it becomes a vertical grid
    /// of `columns` so captions have room to wrap.
    @MainActor static func railSection(
        width: CGFloat,
        estimatedHeight: CGFloat,
        columns: Int?,
        gutter: CGFloat = Space.m
    ) -> NSCollectionLayoutSection {
        let layoutSection: NSCollectionLayoutSection
        if let columns {
            let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0 / CGFloat(columns)), heightDimension: .estimated(estimatedHeight))
            let item = NSCollectionLayoutItem(layoutSize: itemSize)
            let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(estimatedHeight))
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, repeatingSubitem: item, count: columns)
            group.interItemSpacing = .fixed(Theme.Space.s)
            layoutSection = NSCollectionLayoutSection(group: group)
            layoutSection.interGroupSpacing = Theme.Space.m
        } else {
            let size = NSCollectionLayoutSize(widthDimension: .absolute(width), heightDimension: .estimated(estimatedHeight))
            let item = NSCollectionLayoutItem(layoutSize: size)
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [item])
            layoutSection = NSCollectionLayoutSection(group: group)
            layoutSection.orthogonalScrollingBehavior = .continuousGroupLeadingBoundary
            layoutSection.interGroupSpacing = Theme.Space.s
        }
        layoutSection.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: gutter, bottom: Theme.Space.xs, trailing: gutter)
        let headerSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(51))
        layoutSection.boundarySupplementaryItems = [
            NSCollectionLayoutBoundarySupplementaryItem(layoutSize: headerSize, elementKind: UICollectionView.elementKindSectionHeader, alignment: .top),
        ]
        return layoutSection
    }

    /// A phone keeps the preferred count, one fewer for landscape artwork; wider containers add columns so a card stays near its
    /// target width (larger for the two-column preference, and wider the flatter its artwork), never fewer than the phone's count
    /// plus two, or plus one for landscape artwork.
    @MainActor static func gridColumns(forWidth width: CGFloat, preferred: Int = Preferences.libraryColumns, aspect: CGFloat = Size.posterAspect) -> Int {
        let landscape = aspect < 1
        let phone = landscape ? max(preferred - 1, 1) : preferred
        if width < 500 { return phone }
        let target = gridCardTarget(preferred: preferred) * artworkWidthFactor(aspect)
        let fitting = Int((width - 30) / (target + 10))
        return max(phone + (landscape ? 1 : 2), fitting)
    }

    /// The card width a wide container aims for: the dense grid's cards, 150 over the square root of two, cover half the default's area.
    private static func gridCardTarget(preferred: Int) -> CGFloat {
        switch preferred {
        case 2: return 200
        case 4: return 106
        default: return 150
        }
    }

    /// How much wider than a poster a card of `aspect` artwork is drawn so it covers about the same area; never narrower than a poster.
    static func artworkWidthFactor(_ aspect: CGFloat) -> CGFloat {
        max(1, (Size.posterAspect / aspect).squareRoot())
    }

    /// Standard flat-card surface for grouped list cells so every inset-grouped screen shares one look.
    @MainActor static func groupedCellBackground(cornerRadius: CGFloat = Radius.m) -> UIBackgroundConfiguration {
        var background = UIBackgroundConfiguration.listGroupedCell()
        background.backgroundColor = Color.surface
        background.cornerRadius = cornerRadius
        return background
    }

    @MainActor static func groupedListConfiguration() -> UICollectionLayoutListConfiguration {
        var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        config.backgroundColor = Color.canvas
        return config
    }
}

extension NSLayoutConstraint {
    func withPriority(_ priority: UILayoutPriority) -> NSLayoutConstraint {
        self.priority = priority
        return self
    }
}
