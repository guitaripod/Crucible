import CrucibleDesign
import UIKit

/// The screen for a link that leaves Crucible on a device with a browser. tvOS carries no browser engine or Safari view, so
/// the page names where the link goes and hands the URL to the system when the viewer asks for it.
@MainActor
final class TVWebViewController: UIViewController {
    private let url: URL
    private let pageTitle: String?
    private let titleLabel = UILabel()
    private let urlLabel = UILabel()
    private let openButton = UIButton(type: .system)

    init(url: URL, title: String?) {
        self.url = url
        pageTitle = title
        super.init(nibName: nil, bundle: nil)
        self.title = title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.Color.canvas
        titleLabel.font = Theme.Font.title1
        titleLabel.textColor = Theme.Color.label
        titleLabel.numberOfLines = 2
        titleLabel.textAlignment = .center
        titleLabel.text = pageTitle ?? url.host ?? url.absoluteString
        urlLabel.font = Theme.Font.callout
        urlLabel.textColor = Theme.Color.labelSecondary
        urlLabel.numberOfLines = 3
        urlLabel.textAlignment = .center
        urlLabel.text = url.absoluteString
        openButton.configuration = TVButton.configuration(.primary, title: String(localized: "Open"), symbol: "arrow.up.right")
        openButton.addAction(UIAction { [weak self] _ in self?.open() }, for: .primaryActionTriggered)
        let stack = UIStackView(arrangedSubviews: [titleLabel, urlLabel, openButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 24
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 80),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -80),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 1100),
        ])
    }

    private func open() {
        UIApplication.shared.open(url, options: [:]) { [weak self] opened in
            guard !opened, let self, self.presentedViewController == nil else { return }
            self.presentAlert(title: String(localized: "Couldn\u{2019}t Load"), message: self.url.absoluteString)
        }
    }
}
