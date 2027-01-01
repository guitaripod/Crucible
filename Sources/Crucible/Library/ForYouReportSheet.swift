import CrucibleCore
import CrucibleDesign
import UIKit

/// The sheet that explains one library's For You order: what it is learned from, how it differs from the usual one and
/// when it changes. The Sort menu of a library in that order opens it.
final class ForYouReportSheet: UIViewController {
    private let report: ForYouReport

    /// The sheet in a bar of its own, ready to present.
    static func presentable(_ report: ForYouReport) -> UIViewController {
        let navigation = UINavigationController(rootViewController: ForYouReportSheet(report: report))
        navigation.sheetPresentationController?.detents = [.medium(), .large()]
        navigation.sheetPresentationController?.prefersGrabberVisible = true
        return navigation
    }

    private init(report: ForYouReport) {
        self.report = report
        super.init(nibName: nil, bundle: nil)
        title = ForYouReport.title
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.Color.canvas
        view.accessibilityIdentifier = "library.forYouReport"

        let stack = UIStackView(arrangedSubviews: [label(report.headline, font: Theme.Font.title3, color: Theme.Color.label)]
            + report.sections.map(block))
        stack.axis = .vertical
        stack.spacing = Theme.Space.l
        stack.translatesAutoresizingMaskIntoConstraints = false

        let scroll = UIScrollView()
        scroll.alwaysBounceVertical = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        view.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: Theme.Space.m),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -Theme.Space.l),
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: Theme.Space.l),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -Theme.Space.l),
        ])
    }

    private func block(_ section: ForYouReport.Section) -> UIStackView {
        let heading = label(section.title, font: Theme.Font.headline, color: Theme.Color.label)
        heading.accessibilityTraits = .header
        let stack = UIStackView(arrangedSubviews: [heading] + section.lines.map {
            label($0, font: Theme.Font.body, color: Theme.Color.labelSecondary)
        })
        stack.axis = .vertical
        stack.spacing = Theme.Space.s
        return stack
    }

    private func label(_ text: String, font: UIFont, color: UIColor) -> UILabel {
        let label = UILabel()
        label.font = font
        label.textColor = color
        label.numberOfLines = 0
        label.adjustsFontForContentSizeCategory = true
        label.text = text
        return label
    }
}
