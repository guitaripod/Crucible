import CrucibleCore
import CrucibleDesign
import UIKit

/// A tab under the player's scrubber with one row of cards: the season's episodes, the chapters, the people in the title, or titles like it.
final class TVPlayerShelfPanel: UIViewController, UICollectionViewDelegate {
    enum Card: Hashable {
        case title(TVCardItem)
        case person(TVDetailPerson)

        var id: String {
            switch self {
            case .title(let card): card.id
            case .person(let person): person.id
            }
        }
    }

    /// A 16:9 card that leaves the height for two lines of what the episode is about.
    static let episode = TVCardStyle(artworkSize: CGSize(width: 380, height: 214), itemWidth: 380, kind: .backdrop, shape: .rounded,
                                     titleLines: 1, showsEyebrow: true, centersCaption: false, scrimsArtwork: true, noteLines: 2)
    static let chapter = TVCardStyle(artworkSize: CGSize(width: 420, height: 236), itemWidth: 420, kind: .backdrop, shape: .rounded,
                                     titleLines: 1, showsEyebrow: true, centersCaption: false, scrimsArtwork: true)
    static let poster = TVCardStyle(artworkSize: CGSize(width: 190, height: 285), itemWidth: 190, kind: .poster, shape: .rounded,
                                    titleLines: 1, showsEyebrow: false, centersCaption: false, scrimsArtwork: false, noteLines: 1)
    private static let inset: CGFloat = 24
    /// How far the row reaches under the tab, towards the bottom of the screen.
    private static let bleed: CGFloat = 50

    var onPick: (String) -> Void = { _ in }
    /// Runs every time the tab opens, for cards that are only worth reading once someone looks.
    var onOpen: () -> Void = {}

    var isEmpty: Bool { order.isEmpty }

    private let style: TVCardStyle
    private let identifier: String
    private var cards: [String: Card] = [:]
    private var order: [String] = []
    private var current: String?
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private lazy var collectionView = TVCollectionView(frame: .zero, collectionViewLayout: makeLayout())
    private let note = UILabel()

    init(title: String, style: TVCardStyle, identifier: String) {
        self.style = style
        self.identifier = identifier
        super.init(nibName: nil, bundle: nil)
        self.title = title
        preferredContentSize = CGSize(width: 1_920, height: style.itemSize.height + Self.inset * 2)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.accessibilityIdentifier = identifier
        collectionView.delegate = self
        note.font = TVFont.cardSubtitle
        note.textColor = Theme.Color.labelSecondary
        note.textAlignment = .center
        for child in [collectionView, note] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
        }
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: Self.bleed),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            note.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            note.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
        let style = style
        let title = TVCardCell.registration(of: TVCardCell.self, style: { style })
        let person = TVDetailPersonCell.registration()
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { [weak self] collectionView, indexPath, id in
            switch self?.cards[id] {
            case .person(let model): collectionView.dequeueConfiguredReusableCell(using: person, for: indexPath, item: model)
            case .title(let card): collectionView.dequeueConfiguredReusableCell(using: title, for: indexPath, item: card)
            case nil: collectionView.dequeueConfiguredReusableCell(using: title, for: indexPath, item: TVCardItem(id: id, title: ""))
            }
        }
        draw()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        onOpen()
        reveal()
    }

    /// Shows `cards`, the one named `current` in view and first to take the focus. `message` stands in for a row with nothing in it.
    func show(_ cards: [Card], current: String? = nil, message: String? = nil) {
        let moved = current != self.current || order.isEmpty
        self.cards = Dictionary(cards.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        order = cards.map(\.id).filter { seen.insert($0).inserted }
        self.current = current
        note.text = cards.isEmpty ? message : nil
        draw()
        if moved {
            reveal()
            collectionView.setNeedsFocusUpdate()
        }
    }

    private func draw() {
        guard dataSource != nil else { return }
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        snapshot.appendItems(order)
        snapshot.reconfigureItems(order)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func reveal() {
        guard isViewLoaded, let index = current.flatMap(order.firstIndex) else { return }
        collectionView.layoutIfNeeded()
        collectionView.scrollToItem(at: IndexPath(item: index, section: 0), at: .left, animated: false)
    }

    private func makeLayout() -> UICollectionViewLayout {
        let section = TVShelf.cards(style, header: false)
        section.contentInsets = NSDirectionalEdgeInsets(top: Self.inset, leading: 0, bottom: 0, trailing: 0)
        return UICollectionViewCompositionalLayout(section: section)
    }

    func indexPathForPreferredFocusedView(in collectionView: UICollectionView) -> IndexPath? {
        current.flatMap(order.firstIndex).map { IndexPath(item: $0, section: 0) }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let id = dataSource.itemIdentifier(for: indexPath) else { return }
        onPick(id)
    }
}
