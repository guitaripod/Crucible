import CrucibleDesign
import UIKit

/// A licence in full, with the way to the source it covers.
final class LicenseViewController: UIViewController {
    private let text: String
    private let source: URL?

    init(title: String, text: String, source: URL?) {
        self.text = text
        self.source = source
        super.init(nibName: nil, bundle: nil)
        self.title = title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = Theme.Color.canvas

        let textView = UITextView()
        textView.isEditable = false
        textView.alwaysBounceVertical = true
        textView.backgroundColor = .clear
        textView.font = Theme.Font.caption1Regular
        textView.adjustsFontForContentSizeCategory = true
        textView.textColor = Theme.Color.labelSecondary
        textView.text = text
        textView.accessibilityIdentifier = "license.text"
        textView.textContainerInset = UIEdgeInsets(top: Theme.Space.m, left: 0, bottom: Theme.Space.xl, right: 0)
        textView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(textView)
        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: view.topAnchor),
            textView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            textView.leadingAnchor.constraint(equalTo: view.readableContentGuide.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: view.readableContentGuide.trailingAnchor),
        ])

        guard let source else { return }
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: String(localized: "Source Code"),
            image: UIImage(systemName: "chevron.left.forwardslash.chevron.right"),
            primaryAction: UIAction { _ in UIApplication.shared.open(source) }
        )
    }
}
