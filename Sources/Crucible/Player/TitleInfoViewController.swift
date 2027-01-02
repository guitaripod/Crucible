import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// The player's info panel: what the title is and how its stream reaches the screen, in sections of label and value.
/// It opens from the player's menu over the playing title, which keeps playing underneath: on an iPhone held upright it comes up to
/// the film's lower edge, so the picture stays in sight, and is pulled up for the rest. On an iPad it hangs from the menu's button at the
/// edge, no taller than what it says.
@MainActor
final class TitleInfoViewController: UIViewController {
    /// A line in its place, because two lines may say the same.
    private struct Row: Hashable {
        let section: Int
        let place: Int
        let line: StreamInfoLine
    }

    /// As high as the film's lower edge. An iPhone held sideways has no room under the film, so there the panel is whole at once.
    private static let underTheFilm = UISheetPresentationController.Detent.custom(identifier: .init("underTheFilm")) {
        $0.containerTraitCollection.verticalSizeClass == .compact ? nil : $0.maximumDetentValue * 0.42
    }

    private static let popoverWidth: CGFloat = 460
    private static let tallestPopover: CGFloat = 720

    private let sections: [TitleInfoSection]
    private lazy var collectionView: UICollectionView = {
        let view = UICollectionView(frame: .zero, collectionViewLayout: Self.makeLayout())
        view.backgroundColor = .clear
        view.translatesAutoresizingMaskIntoConstraints = false
        view.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "line")
        view.register(HeaderView.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                      withReuseIdentifier: String(describing: HeaderView.self))
        return view
    }()
    private lazy var dataSource = UICollectionViewDiffableDataSource<Int, Row>(collectionView: collectionView) {
        collectionView, indexPath, row in
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "line", for: indexPath)
        cell.contentConfiguration = LineConfiguration(line: row.line)
        return cell
    }

    /// The panel for `sections`, hanging from `button` on an iPad.
    init(sections: [TitleInfoSection], from button: UIView?) {
        self.sections = sections
        super.init(nibName: nil, bundle: nil)
        overrideUserInterfaceStyle = .dark
        if UIDevice.current.userInterfaceIdiom == .pad, let button {
            modalPresentationStyle = .popover
            preferredContentSize = CGSize(width: Self.popoverWidth, height: Self.tallestPopover)
            popoverPresentationController?.sourceView = button
            popoverPresentationController?.permittedArrowDirections = .right
        } else {
            modalPresentationStyle = .pageSheet
            sheetPresentationController?.detents = [Self.underTheFilm, .large()]
            sheetPresentationController?.prefersGrabberVisible = true
            sheetPresentationController?.largestUndimmedDetentIdentifier = Self.underTheFilm.identifier
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.Color.canvas
        view.accessibilityIdentifier = "player.titleInfo"

        let heading = UILabel()
        heading.text = TitleInfo.title
        heading.font = Theme.Font.title3
        heading.textColor = Theme.Color.label
        heading.accessibilityTraits = .header
        heading.translatesAutoresizingMaskIntoConstraints = false

        var done = UIButton.Configuration.plain()
        done.title = String(localized: "Done")
        done.baseForegroundColor = Theme.Color.accent
        let doneButton = UIButton(configuration: done, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        doneButton.translatesAutoresizingMaskIntoConstraints = false

        let bar = UIStackView(arrangedSubviews: [heading, doneButton])
        bar.axis = .horizontal
        bar.distribution = .equalSpacing
        bar.alignment = .center
        bar.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(bar)
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            bar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            bar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            collectionView.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 8),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        dataSource.supplementaryViewProvider = { [sections] collectionView, kind, indexPath in
            let header = collectionView.dequeueReusableSupplementaryView(
                ofKind: kind, withReuseIdentifier: String(describing: HeaderView.self), for: indexPath) as? HeaderView
            header?.label.text = sections[indexPath.section].name
            return header
        }

        var snapshot = NSDiffableDataSourceSnapshot<Int, Row>()
        snapshot.appendSections(Array(sections.indices))
        for (index, section) in sections.enumerated() {
            snapshot.appendItems(section.lines.enumerated().map { Row(section: index, place: $0.offset, line: $0.element) }, toSection: index)
        }
        dataSource.apply(snapshot)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        fitPopover()
    }

    /// Takes the height of the lines, once they have been measured.
    private func fitPopover() {
        guard modalPresentationStyle == .popover, collectionView.contentSize.height > 0 else { return }
        let bar = collectionView.frame.minY - view.safeAreaInsets.top
        let height = min((collectionView.contentSize.height + bar).rounded(.up), Self.tallestPopover)
        if abs(preferredContentSize.height - height) > 1 { preferredContentSize.height = height }
    }

    private static func makeLayout() -> UICollectionViewCompositionalLayout {
        let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .estimated(44)))
        let group = NSCollectionLayoutGroup.vertical(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .estimated(44)),
                                                     subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = .init(top: 4, leading: 20, bottom: 20, trailing: 20)
        section.boundarySupplementaryItems = [
            .init(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .estimated(34)),
                  elementKind: UICollectionView.elementKindSectionHeader, alignment: .top),
        ]
        return UICollectionViewCompositionalLayout(section: section)
    }
}

/// One label and value of the panel, drawn as a row: the configuration's content view.
private final class LineContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply(configuration) }
    }
    private let stack = UIStackView()
    private let label = UILabel()
    private let value = UILabel()

    init(configuration: UIContentConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        stack.axis = .horizontal
        stack.spacing = 16
        stack.alignment = .top
        stack.translatesAutoresizingMaskIntoConstraints = false
        label.font = Theme.Font.callout
        label.textColor = Theme.Color.labelSecondary
        label.numberOfLines = 0
        label.widthAnchor.constraint(equalToConstant: 120).isActive = true
        label.setContentHuggingPriority(.required, for: .horizontal)
        value.font = Theme.Font.callout
        value.textColor = Theme.Color.label
        value.numberOfLines = 3
        stack.addArrangedSubview(label)
        stack.addArrangedSubview(value)
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
        ])
        apply(configuration)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply(_ configuration: UIContentConfiguration) {
        guard let configuration = configuration as? LineConfiguration else { return }
        label.text = configuration.line.label
        value.text = configuration.line.value
        value.numberOfLines = configuration.line.wraps ? 0 : 3
    }
}

private struct LineConfiguration: UIContentConfiguration {
    let line: StreamInfoLine

    func makeContentView() -> any UIView & UIContentView {
        LineContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> Self { self }
}

private final class HeaderView: UICollectionReusableView {
    let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = Theme.Font.caption1
        label.textColor = Theme.Color.labelSecondary
        label.accessibilityTraits = .header
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
