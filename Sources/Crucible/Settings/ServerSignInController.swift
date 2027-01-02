import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// The sheet that signs in to Jellyfin or Emby: the servers heard at home and an address first, who is watching second.
final class ServerSignInController: UINavigationController {
    private let model: ServerSignInModel
    private let finder: FindServerViewController
    private var viewer: ViewerSignInViewController?

    init(known: [URL] = [], id: String? = nil, onSignedIn: @escaping (ServerPass) -> Void) {
        model = ServerSignInModel(known: known, id: id, onSignedIn: onSignedIn)
        finder = FindServerViewController(model: model)
        super.init(nibName: nil, bundle: nil)
        setViewControllers([finder], animated: false)
        modalPresentationStyle = .formSheet
        sheetPresentationController?.prefersGrabberVisible = true
        model.onChange = { [weak self] in self?.render() }
        finder.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        model.start()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed { model.stop() }
    }

    override func popViewController(animated: Bool) -> UIViewController? {
        let popped = super.popViewController(animated: animated)
        if popped === viewer { watchForReturn() }
        return popped
    }

    /// A back swipe may still be let go; the model returns to the servers once the second step is really gone.
    private func watchForReturn() {
        guard let transitionCoordinator else { return forgetViewer() }
        transitionCoordinator.animate(alongsideTransition: nil) { [weak self] context in
            if !context.isCancelled { self?.forgetViewer() }
        }
    }

    private func forgetViewer() {
        viewer = nil
        model.back()
    }

    private func render() {
        finder.render()
        guard case .viewer(let door, let accounts) = model.step else { return }
        if let viewer { return viewer.render() }
        let next = ViewerSignInViewController(model: model, door: door, accounts: accounts)
        viewer = next
        pushViewController(next, animated: true)
    }
}

/// A column of form pieces that scrolls above the keyboard, as both steps are laid out.
private class SignInPage: UIViewController {
    private static let columnWidth: CGFloat = 440

    let model: ServerSignInModel
    let errorLabel = UILabel()
    let column = UIStackView()

    init(model: ServerSignInModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.Color.canvas
        navigationItem.largeTitleDisplayMode = .never
        errorLabel.style(Theme.Font.footnote, Theme.Color.destructive)
        errorLabel.isHidden = true
        column.axis = .vertical
        column.spacing = Theme.Space.s
        install(column)
    }

    private func install(_ column: UIStackView) {
        let scroll = UIScrollView()
        scroll.keyboardDismissMode = .interactive
        scroll.translatesAutoresizingMaskIntoConstraints = false
        column.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(column)
        let fills = column.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -48)
        fills.priority = .defaultHigh
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            column.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: Theme.Space.m),
            column.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -Theme.Space.l),
            column.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
            column.widthAnchor.constraint(lessThanOrEqualToConstant: Self.columnWidth),
            fills,
            scroll.contentLayoutGuide.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
        ])
    }

    func header(_ title: String, _ detail: String?) -> UIView {
        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.style(Theme.Font.title2, Theme.Color.label)
        titleLabel.accessibilityTraits = .header
        let detailLabel = UILabel()
        detailLabel.text = detail
        detailLabel.style(Theme.Font.subheadline, Theme.Color.labelSecondary)
        detailLabel.isHidden = detail == nil
        let stack = UIStackView(arrangedSubviews: [titleLabel, detailLabel])
        stack.axis = .vertical
        stack.spacing = Theme.Space.xxs
        return stack
    }

    /// Says what went wrong under the fields, aloud too, once for each new trouble.
    func renderMessage() {
        guard errorLabel.text != model.message || errorLabel.isHidden != (model.message == nil) else { return }
        errorLabel.text = model.message
        errorLabel.isHidden = model.message == nil
        guard let message = model.message else { return }
        Haptics.error()
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    func renderButton(_ button: UIButton, title: String, isReady: Bool) {
        var config = ThemeButton.primaryConfiguration(title: title)
        config.showsActivityIndicator = model.isBusy
        button.configuration = config
        button.isEnabled = isReady && !model.isBusy
    }
}

private extension UILabel {
    func style(_ font: UIFont, _ color: UIColor) {
        self.font = font
        textColor = color
        adjustsFontForContentSizeCategory = true
        numberOfLines = 0
    }
}

/// Which server: a row for each one that answers at home, and a field for any other.
private final class FindServerViewController: SignInPage {
    private let servers = UIStackView()
    private let searching = UIStackView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let field = SignInField(placeholder: ServerSignInCopy.addressPlaceholder, label: String(localized: "Server address"))
    private let button = ThemeButton.primary(title: ServerSignInCopy.continueButton)
    private var shown: [NearbyServer] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        field.keyboardType = .URL
        field.returnKeyType = .go
        field.addAction(UIAction { [weak self] _ in self?.render() }, for: .editingChanged)
        field.addAction(UIAction { [weak self] _ in self?.submit() }, for: .editingDidEndOnExit)
        button.addAction(UIAction { [weak self] _ in self?.submit() }, for: .primaryActionTriggered)
        servers.axis = .vertical
        servers.spacing = Theme.Space.xs
        let searchingLabel = UILabel()
        searchingLabel.text = ServerSignInCopy.searching
        searchingLabel.style(Theme.Font.subheadline, Theme.Color.labelSecondary)
        spinner.startAnimating()
        [spinner, searchingLabel].forEach(searching.addArrangedSubview)
        searching.spacing = Theme.Space.s
        spinner.setContentHuggingPriority(.required, for: .horizontal)
        let header = header(ServerSignInCopy.serverTitle, ServerSignInCopy.serverBody)
        [header, searching, servers, field, errorLabel, button].forEach(column.addArrangedSubview)
        column.setCustomSpacing(Theme.Space.l, after: header)
        column.setCustomSpacing(Theme.Space.l, after: searching)
        column.setCustomSpacing(Theme.Space.l, after: servers)
        column.setCustomSpacing(Theme.Space.m, after: field)
        render()
    }

    func render() {
        guard isViewLoaded else { return }
        if shown != model.nearby {
            model.nearby.dropFirst(shown.count).forEach { servers.addArrangedSubview(row(for: $0)) }
            shown = model.nearby
            UIAccessibility.post(notification: .layoutChanged, argument: nil)
        }
        searching.isHidden = !shown.isEmpty
        servers.isHidden = shown.isEmpty
        servers.isUserInteractionEnabled = !model.isBusy
        field.isEnabled = !model.isBusy
        renderButton(button, title: ServerSignInCopy.continueButton, isReady: field.text?.isEmpty == false)
        renderMessage()
    }

    private func submit() {
        guard let text = field.text, !text.isEmpty, !model.isBusy else { return }
        field.resignFirstResponder()
        model.open(text)
    }

    private func row(for server: NearbyServer) -> UIView {
        var config = UIButton.Configuration.filled()
        config.title = server.name
        config.subtitle = server.addresses.first?.host
        config.image = UIImage(systemName: "server.rack")
        config.imagePadding = Theme.Space.s
        config.baseBackgroundColor = Theme.Color.surfaceRaised
        config.baseForegroundColor = Theme.Color.label
        config.background.cornerRadius = SignInField.cornerRadius
        config.cornerStyle = .fixed
        config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = Theme.Font.headline
            return outgoing
        }
        config.imageColorTransformer = UIConfigurationColorTransformer { _ in Theme.Color.accentText }
        let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            self?.view.endEditing(true)
            self?.model.open(server)
        })
        button.contentHorizontalAlignment = .leading
        button.isPointerInteractionEnabled = true
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 60).isActive = true
        button.accessibilityIdentifier = "signin.server.\(server.id)"
        return button
    }
}

/// Who is watching: a face for each account the server shows, a name and a password for any other, and a code to approve where the
/// viewer is signed in already.
private final class ViewerSignInViewController: SignInPage {
    private let door: ServerDoor
    private let accounts: [JellyfinAccount]
    private let name = SignInField(placeholder: ServerSignInCopy.name, label: ServerSignInCopy.name)
    private let password = SignInField(placeholder: ServerSignInCopy.password, label: ServerSignInCopy.password)
    private let button = ThemeButton.primary(title: ServerSignInCopy.signIn)
    private let codeBox = UIStackView()
    private let codeLabel = UILabel()

    init(model: ServerSignInModel, door: ServerDoor, accounts: [JellyfinAccount]) {
        self.door = door
        self.accounts = accounts
        super.init(model: model)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        configureFields()
        configureCode()
        let header = header(ServerSignInCopy.viewerTitle(door), door.address.host)
        let people = PeopleStrip(accounts: accounts, of: door) { [weak self] in self?.choose($0) }
        people.isHidden = accounts.isEmpty
        [header, people, name, password, errorLabel, button, codeBox].forEach(column.addArrangedSubview)
        column.setCustomSpacing(Theme.Space.l, after: header)
        column.setCustomSpacing(Theme.Space.l, after: people)
        column.setCustomSpacing(Theme.Space.m, after: password)
        column.setCustomSpacing(Theme.Space.xl, after: button)
        render()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if accounts.isEmpty { name.becomeFirstResponder() }
    }

    private func configureFields() {
        name.textContentType = .username
        name.returnKeyType = .next
        name.addAction(UIAction { [weak self] _ in self?.render() }, for: .editingChanged)
        name.addAction(UIAction { [weak self] _ in self?.password.becomeFirstResponder() }, for: .editingDidEndOnExit)
        password.textContentType = .password
        password.isSecureTextEntry = true
        password.returnKeyType = .go
        password.addAction(UIAction { [weak self] _ in self?.submit() }, for: .editingDidEndOnExit)
        button.addAction(UIAction { [weak self] _ in self?.submit() }, for: .primaryActionTriggered)
    }

    private func configureCode() {
        let title = UILabel()
        title.text = ServerSignInCopy.codeTitle
        title.style(Theme.Font.headline, Theme.Color.label)
        codeLabel.style(Theme.Font.scaled(.largeTitle, 38, .bold, maximum: 56), Theme.Color.accentText)
        codeLabel.adjustsFontSizeToFitWidth = true
        codeLabel.numberOfLines = 1
        let body = UILabel()
        body.text = ServerSignInCopy.codeBody(door)
        body.style(Theme.Font.footnote, Theme.Color.labelSecondary)
        codeBox.axis = .vertical
        codeBox.spacing = Theme.Space.xs
        [title, codeLabel, body].forEach {
            $0.textAlignment = .center
            codeBox.addArrangedSubview($0)
        }
        codeBox.isHidden = true
    }

    /// An account without a password goes straight in; any other waits for it.
    private func choose(_ account: JellyfinAccount) {
        guard !model.isBusy else { return }
        name.text = account.name
        guard account.hasPassword else {
            view.endEditing(true)
            return model.signIn(name: account.name, password: "")
        }
        password.text = nil
        password.becomeFirstResponder()
        render()
    }

    private func submit() {
        guard let name = name.text, !name.isEmpty, !model.isBusy else { return }
        view.endEditing(true)
        model.signIn(name: name, password: password.text ?? "")
    }

    func render() {
        guard isViewLoaded else { return }
        name.isEnabled = !model.isBusy
        password.isEnabled = !model.isBusy
        renderButton(button, title: ServerSignInCopy.signIn, isReady: name.text?.isEmpty == false)
        renderMessage()
        codeBox.isHidden = model.code == nil
        guard let code = model.code else { return }
        codeLabel.attributedText = NSAttributedString(string: code, attributes: [.kern: 8])
        codeLabel.accessibilityLabel = code.map(String.init).joined(separator: " ")
    }
}

/// The accounts a server shows, side by side as faces.
private final class PeopleStrip: UIScrollView {
    init(accounts: [JellyfinAccount], of door: ServerDoor, onChoose: @escaping (JellyfinAccount) -> Void) {
        super.init(frame: .zero)
        showsHorizontalScrollIndicator = false
        alwaysBounceHorizontal = false
        clipsToBounds = false
        let row = UIStackView(arrangedSubviews: accounts.map { FaceButton(account: $0, picture: $0.picture(on: door.server.kind, at: door.address), onChoose: onChoose) })
        row.spacing = Theme.Space.m
        row.alignment = .top
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        let hugs = contentLayoutGuide.widthAnchor.constraint(equalTo: row.widthAnchor)
        hugs.priority = .defaultLow
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: contentLayoutGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: contentLayoutGuide.bottomAnchor),
            row.leadingAnchor.constraint(greaterThanOrEqualTo: contentLayoutGuide.leadingAnchor),
            row.trailingAnchor.constraint(lessThanOrEqualTo: contentLayoutGuide.trailingAnchor),
            contentLayoutGuide.widthAnchor.constraint(greaterThanOrEqualTo: frameLayoutGuide.widthAnchor),
            row.centerXAnchor.constraint(equalTo: contentLayoutGuide.centerXAnchor),
            row.heightAnchor.constraint(equalTo: frameLayoutGuide.heightAnchor),
            hugs,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// One account: its picture, or its initials until there is one, over its name.
private final class FaceButton: UIButton {
    private static let diameter: CGFloat = 72

    private let picture = UIImageView()

    init(account: JellyfinAccount, picture url: URL?, onChoose: @escaping (JellyfinAccount) -> Void) {
        super.init(frame: .zero)
        let face = MonogramView(diameter: Self.diameter, font: Theme.Font.title2)
        face.configure(name: account.name, fill: .person)
        let label = UILabel()
        label.text = account.name
        label.style(Theme.Font.footnoteSemibold, Theme.Color.label)
        label.numberOfLines = 2
        label.textAlignment = .center
        picture.contentMode = .scaleAspectFill
        picture.clipsToBounds = true
        picture.layer.cornerRadius = Self.diameter / 2
        picture.isHidden = true
        let stack = UIStackView(arrangedSubviews: [face, label])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = Theme.Space.xs
        stack.isUserInteractionEnabled = false
        [stack, picture].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            widthAnchor.constraint(equalToConstant: Self.diameter + 16),
            picture.topAnchor.constraint(equalTo: face.topAnchor),
            picture.bottomAnchor.constraint(equalTo: face.bottomAnchor),
            picture.leadingAnchor.constraint(equalTo: face.leadingAnchor),
            picture.trailingAnchor.constraint(equalTo: face.trailingAnchor),
        ])
        addAction(UIAction { _ in
            Haptics.selection()
            onChoose(account)
        }, for: .primaryActionTriggered)
        isPointerInteractionEnabled = true
        accessibilityLabel = account.name
        accessibilityIdentifier = "signin.account.\(account.name)"
        if let url { show(url) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.6 : 1 }
    }

    private func show(_ url: URL) {
        Task { [weak self] in
            guard let image = await RemoteImageLoader.shared.image(at: url), let self else { return }
            picture.image = image
            picture.isHidden = false
        }
    }
}

/// A text field as the sign-in forms draw it.
private final class SignInField: UITextField {
    static let cornerRadius: CGFloat = 14

    init(placeholder: String, label: String) {
        super.init(frame: .zero)
        self.placeholder = placeholder
        accessibilityLabel = label
        font = Theme.Font.body
        adjustsFontForContentSizeCategory = true
        textColor = Theme.Color.label
        tintColor = Theme.Color.accent
        backgroundColor = Theme.Color.surfaceRaised
        layer.cornerRadius = Self.cornerRadius
        layer.cornerCurve = .continuous
        autocapitalizationType = .none
        autocorrectionType = .no
        spellCheckingType = .no
        clearButtonMode = .whileEditing
        heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func textRect(forBounds bounds: CGRect) -> CGRect { super.textRect(forBounds: bounds).insetBy(dx: 16, dy: 0) }
    override func editingRect(forBounds bounds: CGRect) -> CGRect { super.editingRect(forBounds: bounds).insetBy(dx: 16, dy: 0) }
}
