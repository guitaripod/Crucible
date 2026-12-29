import CrucibleCore
import CrucibleDesign
import MidgarCore
import MidgarUI
import UIKit

/// The code a phone scans to open a title's or a list's page on the web, from where it can be sent to anyone, with the
/// page's address beside it for a phone that does not read codes.
final class TVShareViewController: UIViewController {
    private static let codeSide: CGFloat = 480

    private let heading: String?
    private let name: String
    private let instruction: String
    private let link: @MainActor () async throws -> URL
    private let codeView = UIImageView()
    private let codeCard = UIView()
    private let spinner = UIActivityIndicatorView(style: .large)
    private let textLabel = UILabel()
    private let addressLabel = UILabel()
    private var making: Task<Void, Never>?
    private lazy var retryButton = TVButton.make(.primary, title: String(localized: "Try Again")) { [weak self] in self?.make() }
    private lazy var doneButton = TVButton.make(.glass, title: String(localized: "Done")) { [weak self] in
        guard let self else { return }
        TVNavigation.pop(from: self)
    }

    init(
        heading: String? = SharingCopy.scan, name: String, instruction: String = SharingCopy.scanText,
        link: @escaping @MainActor () async throws -> URL
    ) {
        self.heading = heading
        self.name = name
        self.instruction = instruction
        self.link = link
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        making?.cancel()
    }

    /// The code that opens the App Store's Write a Review page on a phone: tvOS has no rating prompt and no such page of its own.
    static func rating() -> TVShareViewController {
        let page = MidgarSettingsRow.writeReviewURL(appStoreID: AppInfo.appStoreID)
        return TVShareViewController(
            heading: nil, name: SettingsCatalog.title(SettingsDestination.rateApp), instruction: SharingCopy.scanToRate, link: { page }
        )
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        retryButton.isHidden ? [doneButton] : [retryButton]
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.Color.canvas
        let row = UIStackView(arrangedSubviews: [makeCodeCard(), makeText()])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Theme.Space.xl * 1.5
        row.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(row)
        NSLayoutConstraint.activate([
            row.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            row.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
        make()
    }

    private func makeCodeCard() -> UIView {
        codeCard.layer.cornerRadius = Theme.Radius.l
        codeCard.layer.cornerCurve = .continuous
        codeCard.clipsToBounds = true
        codeView.layer.magnificationFilter = .nearest
        codeView.contentMode = .scaleAspectFit
        codeView.isAccessibilityElement = true
        codeView.accessibilityLabel = instruction
        codeView.accessibilityIdentifier = "share.code"
        spinner.hidesWhenStopped = true
        spinner.color = Theme.Color.labelSecondary
        for view in [codeView, spinner] {
            view.translatesAutoresizingMaskIntoConstraints = false
            codeCard.addSubview(view)
        }
        NSLayoutConstraint.activate([
            codeCard.widthAnchor.constraint(equalToConstant: Self.codeSide),
            codeCard.heightAnchor.constraint(equalToConstant: Self.codeSide),
            codeView.leadingAnchor.constraint(equalTo: codeCard.leadingAnchor),
            codeView.trailingAnchor.constraint(equalTo: codeCard.trailingAnchor),
            codeView.topAnchor.constraint(equalTo: codeCard.topAnchor),
            codeView.bottomAnchor.constraint(equalTo: codeCard.bottomAnchor),
            spinner.centerXAnchor.constraint(equalTo: codeCard.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: codeCard.centerYAnchor),
        ])
        return codeCard
    }

    private func makeText() -> UIView {
        let headingLabel = UILabel()
        headingLabel.font = Theme.Font.headline
        headingLabel.textColor = Theme.Color.accent
        headingLabel.text = heading
        headingLabel.isHidden = heading == nil
        let title = UILabel()
        title.font = Theme.Font.title1
        title.textColor = Theme.Color.label
        title.numberOfLines = 3
        title.text = name
        title.accessibilityTraits = .header
        title.accessibilityIdentifier = "share.name"
        textLabel.font = Theme.Font.body
        textLabel.textColor = Theme.Color.labelSecondary
        textLabel.numberOfLines = 0
        textLabel.accessibilityIdentifier = "share.text"
        addressLabel.font = Theme.Font.callout
        addressLabel.textColor = Theme.Color.label
        addressLabel.adjustsFontSizeToFitWidth = true
        addressLabel.minimumScaleFactor = 0.6
        addressLabel.accessibilityIdentifier = "share.address"
        let buttons = UIStackView(arrangedSubviews: [retryButton, doneButton])
        buttons.spacing = Theme.Space.m
        let text = UIStackView(arrangedSubviews: [headingLabel, title, textLabel, addressLabel, buttons])
        text.axis = .vertical
        text.alignment = .leading
        text.spacing = Theme.Space.m
        text.setCustomSpacing(Theme.Space.xl, after: addressLabel)
        text.widthAnchor.constraint(equalToConstant: 860).isActive = true
        return text
    }

    private func make() {
        codeView.image = nil
        codeCard.backgroundColor = Theme.Color.surface
        spinner.startAnimating()
        textLabel.text = SharingCopy.makingLink
        addressLabel.isHidden = true
        retryButton.isHidden = true
        making?.cancel()
        making = Task { [weak self, link] in
            do {
                let url = try await link()
                guard !Task.isCancelled else { return }
                self?.show(url)
            } catch {
                guard !Task.isCancelled else { return }
                self?.show(error)
            }
        }
    }

    private func show(_ url: URL) {
        spinner.stopAnimating()
        codeCard.backgroundColor = .white
        codeView.image = TVQRCode.image(for: url.absoluteString, side: Self.codeSide, scale: traitCollection.displayScale)
        codeView.accessibilityValue = url.absoluteString
        textLabel.text = instruction
        addressLabel.text = SharedLink(url: url)?.typedAddress
        addressLabel.isHidden = addressLabel.text == nil
    }

    private func show(_ error: Error) {
        MidgarLog.notice("Share link not made: \(error.localizedDescription)", category: .networking)
        spinner.stopAnimating()
        let known = error as? SharingError
        textLabel.text = known?.errorDescription ?? ConnectionError.message(for: error)
        retryButton.isHidden = known != nil
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
    }
}
