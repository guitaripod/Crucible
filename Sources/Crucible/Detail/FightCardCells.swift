import CrucibleCore
import CrucibleDesign
import UIKit

/// What heads one part of a fight card on a title page.
struct FightSegmentHeading: Hashable {
    var title: String
    var detail: String?
    var badge: String?
}

/// A bout of the fight card as a row of a title page: the card dims under a finger, and a tap opens its tale of the tape.
final class FightBoutCell: UICollectionViewCell {
    private let bout = FightBoutView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        bout.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(bout)
        NSLayoutConstraint.activate([
            bout.topAnchor.constraint(equalTo: contentView.topAnchor),
            bout.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            bout.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Theme.Space.m),
            bout.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Theme.Space.m),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.15, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.bout.alpha = self.isHighlighted ? 0.6 : 1
            }
        }
    }

    func show(_ model: FightCardSheet.Bout) {
        bout.show(model)
        bout.accessibilityIdentifier = "detail.fightCard.bout.\(model.id)"
    }
}

/// The heading of one part of the fight card as a row of a title page.
final class FightSegmentCell: UICollectionViewCell {
    private let heading = FightSegmentHeaderView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        heading.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(heading)
        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Theme.Space.xs),
            heading.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            heading.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Theme.Space.m),
            heading.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Theme.Space.m),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(_ model: FightSegmentHeading) {
        heading.show(title: model.title, detail: model.detail, badge: model.badge)
    }
}

/// A line of small print in the fight card: where the event is held above the bouts, the note about records under them.
final class FightWordsCell: UICollectionViewCell {
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = Theme.Font.footnote
        label.textColor = Theme.Color.labelSecondary
        label.numberOfLines = 0
        label.adjustsFontForContentSizeCategory = true
        label.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: contentView.topAnchor),
            label.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            label.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Theme.Space.m),
            label.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Theme.Space.m),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(_ text: String) {
        label.text = text
    }
}

/// A bout's tale of the tape over the title page: a sheet that opens half way on a phone and can be pulled up, and a
/// form sheet on an iPad.
final class TaleOfTheTapeViewController: UIViewController {
    private let bout: FightCardSheet.Bout
    private let note: String?

    init(bout: FightCardSheet.Bout, note: String?) {
        self.bout = bout
        self.note = note
        super.init(nibName: nil, bundle: nil)
        title = SportsCardFormat.taleOfTheTape
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        let tape = TaleOfTheTapeView(bout: bout, note: note)
        tape.accessibilityIdentifier = "detail.fightCard.tape"
        view = tape
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
    }

    /// The tape in a navigation stack of its own, shaped as a sheet for the window it opens over.
    static func sheet(bout: FightCardSheet.Bout, note: String?) -> UIViewController {
        let navigation = UINavigationController(rootViewController: TaleOfTheTapeViewController(bout: bout, note: note))
        navigation.modalPresentationStyle = .formSheet
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
            sheet.prefersScrollingExpandsWhenScrolledToEdge = true
        }
        return navigation
    }
}
