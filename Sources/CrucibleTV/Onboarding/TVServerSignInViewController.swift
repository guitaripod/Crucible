import CrucibleCore
import CrucibleDesign
import UIKit

/// The left side of both sign-in steps: what the screen asks, how it goes, and below it whatever a step adds.
private final class TVSignInContext: UIStackView {
    private let heading: TVSettingsHeading
    private let status = TVStatusRow()

    init(title: String, body: String?, below: [UIView] = []) {
        heading = TVSettingsHeading(title: title, body: body)
        super.init(frame: .zero)
        axis = .vertical
        spacing = Theme.Space.l
        status.accessibilityIdentifier = "signin.status"
        ([heading, status] + below).forEach(addArrangedSubview)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func render(_ model: ServerSignInModel) {
        if model.isBusy {
            status.show(String(localized: "Connecting…"), isBusy: true)
        } else {
            status.show(model.message, tone: .error)
        }
    }
}

/// Signing in to Jellyfin or Emby on Apple TV, first step: the servers heard at home, and an address for any other. A server already
/// known is opened by itself.
final class TVFindServerViewController: TVSettingsScaffold, TVSignInStep {
    private enum RowID {
        static let searching = "signin.searching"
        static let address = "signin.address"
        static let serverPrefix = "signin.server."
    }

    fileprivate let signIn: ServerSignInModel
    private let context = TVSignInContext(title: ServerSignInCopy.serverTitle, body: ServerSignInCopy.serverBody)

    init(model: ServerSignInModel) {
        signIn = model
        super.init()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        installContext(context)
        render()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if case .viewer = signIn.step { signIn.back() }
        signIn.onChange = { [weak self] in self?.render() }
        render()
        signIn.start()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isMovingFromParent || navigationController?.isBeingDismissed == true { signIn.stop() }
    }

    override func rowDidSelect(_ id: String) {
        guard !signIn.isBusy else { return }
        if id == RowID.address {
            navigationController?.pushViewController(TVServerAddressViewController(model: signIn), animated: true)
        } else if let server = signIn.nearby.first(where: { RowID.serverPrefix + $0.id == id }) {
            signIn.open(server)
        }
    }

    private func render() {
        context.render(signIn)
        let searching = TVRowItem(id: RowID.searching, title: ServerSignInCopy.searching, symbol: "antenna.radiowaves.left.and.right", isStatic: true)
        let servers = signIn.nearby.map {
            TVRowItem(id: RowID.serverPrefix + $0.id, title: $0.name, subtitle: $0.addresses.first?.host, symbol: "server.rack", accessory: .chevron)
        }
        let address = TVRowItem(
            id: RowID.address, title: String(localized: "Add by Address"), subtitle: String(localized: "Type an IP address or hostname"),
            symbol: "plus", accessory: .chevron
        )
        setRows((servers.isEmpty ? [searching] : servers) + [address])
        goOnToViewer()
    }
}

/// A step that leads to who is watching.
@MainActor
private protocol TVSignInStep: UIViewController {
    var signIn: ServerSignInModel { get }
}

private extension TVSignInStep {
    /// Goes on to who is watching once a server let itself be known; back from there leads to the list of servers.
    func goOnToViewer() {
        guard let navigationController, navigationController.topViewController === self, case .viewer(let door, let accounts) = signIn.step else { return }
        let before = navigationController.viewControllers.filter { !($0 is TVServerAddressViewController) }
        navigationController.setViewControllers(before + [TVViewerViewController(model: signIn, door: door, accounts: accounts)], animated: true)
    }
}

/// The address of a server that was not heard, typed on the system keyboard or a phone's.
private final class TVServerAddressViewController: UIViewController, TVSignInStep {
    let signIn: ServerSignInModel
    private let form = TVAddressForm(identifierPrefix: "signin", layout: .leading, initialText: nil, placeholder: ServerSignInCopy.addressPlaceholder)

    init(model: ServerSignInModel) {
        signIn = model
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] { [form] }

    override func viewDidLoad() {
        super.viewDidLoad()
        form.onSubmit = { [weak self] text in self?.submit(text) }
        installColumns(TVSettingsHeading(title: String(localized: "Add by Address"), body: ServerSignInCopy.addressBody), form)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        signIn.onChange = { [weak self] in self?.render() }
    }

    private func submit(_ text: String) {
        guard !signIn.isBusy else { return }
        signIn.open(text)
        setNeedsFocusUpdate()
    }

    private func render() {
        form.setBusy(signIn.isBusy)
        if let message = signIn.message { form.showError(message) }
        goOnToViewer()
    }
}

/// Second step: a code to approve on a phone, which spares the viewer typing on a television, and the accounts the server shows.
private final class TVViewerViewController: TVSettingsScaffold {
    private static let otherID = "signin.other"
    private static let accountPrefix = "signin.account."
    private static let codeLength = 6

    private let model: ServerSignInModel
    private let accounts: [JellyfinAccount]
    private let tiles: TVCodeTilesView
    private let codeBox: UIStackView
    private let context: TVSignInContext

    init(model: ServerSignInModel, door: ServerDoor, accounts: [JellyfinAccount]) {
        self.model = model
        self.accounts = accounts
        let body = ServerSignInCopy.codeBody(door)
        tiles = TVCodeTilesView(length: Self.codeLength, hint: body)
        let bodyLabel = UILabel()
        bodyLabel.text = body
        bodyLabel.font = Theme.Font.body
        bodyLabel.textColor = Theme.Color.labelSecondary
        bodyLabel.numberOfLines = 0
        codeBox = UIStackView(arrangedSubviews: [tiles, bodyLabel])
        codeBox.axis = .vertical
        codeBox.alignment = .leading
        codeBox.spacing = Theme.Space.m
        codeBox.isHidden = true
        context = TVSignInContext(title: ServerSignInCopy.viewerTitle(door), body: door.address.host, below: [codeBox])
        super.init()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        installContext(context)
        setRows(accounts.map {
            TVRowItem(id: Self.accountPrefix + $0.name, title: $0.name, symbol: "person.crop.circle.fill", accessory: .chevron)
        } + [TVRowItem(id: Self.otherID, title: ServerSignInCopy.otherAccount, symbol: "person.crop.circle.badge.plus", accessory: .chevron)])
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        model.onChange = { [weak self] in self?.render() }
        render()
    }

    override func rowDidSelect(_ id: String) {
        guard !model.isBusy else { return }
        let account = accounts.first { Self.accountPrefix + $0.name == id }
        if let account, !account.hasPassword { return model.signIn(name: account.name, password: "") }
        navigationController?.pushViewController(TVPasswordViewController(model: model, name: account?.name), animated: true)
    }

    private func render() {
        context.render(model)
        codeBox.isHidden = model.code == nil
        tiles.setCode(model.code)
    }
}

/// A name and a password. Both fields say what they are, so an iPhone nearby offers the saved ones.
private final class TVPasswordViewController: UIViewController {
    private let model: ServerSignInModel
    private let isNameKnown: Bool
    private let name: UITextField
    private let password: UITextField
    private let status = TVStatusRow()
    private lazy var button = TVButton.make(.primary, title: ServerSignInCopy.signIn) { [weak self] in self?.submit() }

    init(model: ServerSignInModel, name known: String?) {
        self.model = model
        isNameKnown = known != nil
        name = Self.field(ServerSignInCopy.name, .username)
        password = Self.field(ServerSignInCopy.password, .password)
        name.text = known
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] {
        model.isBusy || password.text?.isEmpty == false ? [button] : isNameKnown ? [password] : [name]
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        password.isSecureTextEntry = true
        password.returnKeyType = .go
        password.addAction(UIAction { [weak self] _ in self?.submit() }, for: .editingDidEndOnExit)
        name.accessibilityIdentifier = "signin.name"
        password.accessibilityIdentifier = "signin.password"
        status.accessibilityIdentifier = "signin.status"
        button.accessibilityIdentifier = "signin.submit"
        let form = UIStackView(arrangedSubviews: [name, password, status, button])
        form.axis = .vertical
        form.alignment = .leading
        form.spacing = Theme.Space.m
        NSLayoutConstraint.activate([name, password].map { $0.widthAnchor.constraint(equalTo: form.widthAnchor) })
        installColumns(TVSettingsHeading(title: name.text.flatMap { $0.isEmpty ? nil : $0 } ?? ServerSignInCopy.signIn, body: ServerSignInCopy.passwordBody), form)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        model.onChange = { [weak self] in self?.render() }
    }

    private static func field(_ label: String, _ type: UITextContentType) -> UITextField {
        let field = UITextField()
        field.font = Theme.Font.callout
        field.attributedPlaceholder = NSAttributedString(string: label, attributes: [.font: Theme.Font.callout])
        field.textContentType = type
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.accessibilityLabel = label
        field.translatesAutoresizingMaskIntoConstraints = false
        field.heightAnchor.constraint(greaterThanOrEqualToConstant: TVMetrics.Control.primaryHeight).isActive = true
        return field
    }

    private func submit() {
        guard !model.isBusy, let name = name.text, !name.isEmpty else { return }
        model.signIn(name: name, password: password.text ?? "")
    }

    private func render() {
        var configuration = TVButton.configuration(.primary, title: ServerSignInCopy.signIn)
        configuration.showsActivityIndicator = model.isBusy
        button.configuration = configuration
        status.show(model.message, tone: .error)
        setNeedsFocusUpdate()
    }
}

private extension UIViewController {
    /// A heading on the left and a form beside it, where the settings screens have theirs.
    func installColumns(_ heading: UIView, _ form: UIView) {
        view.backgroundColor = Theme.Color.canvas
        [heading, form].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview($0)
        }
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            heading.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            heading.widthAnchor.constraint(equalToConstant: TVSettingsScaffold.Layout.contextWidth),
            heading.topAnchor.constraint(equalTo: view.topAnchor, constant: TVSettingsScaffold.Layout.contentTop),
            form.leadingAnchor.constraint(equalTo: heading.trailingAnchor, constant: TVSettingsScaffold.Layout.columnGap),
            form.topAnchor.constraint(equalTo: view.topAnchor, constant: TVSettingsScaffold.Layout.contentTop),
            form.widthAnchor.constraint(equalToConstant: TVMetrics.Column.form),
        ])
    }
}
