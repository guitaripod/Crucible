import CrucibleCore
import CrucibleDesign
import UIKit

/// Move House: the two servers and how far the move between them is on the left, what to do and what comes along on the right.
final class TVMoveHouseViewController: TVSettingsScaffold {
    private let env: TVAppEnvironment
    private let model: MoveHouseModel
    private let panel = TVMoveHousePanel()
    private var isOpening = false

    init(env: TVAppEnvironment) {
        self.env = env
        model = MoveHouseModel.underWay ?? MoveHouseModel(api: env.api)
        super.init()
        title = MoveHouseCopy.title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var preferredFocusRowID: String? { "moveHouse.action" }

    override func viewDidLoad() {
        super.viewDidLoad()
        installContext(panel)
        model.onChange = { [weak self] in self?.render() }
        model.onStep = { [weak self] in self?.showStep() }
        model.onMoving = { UIApplication.shared.isIdleTimerDisabled = $0 }
        if !model.isMoving { model.start() }
        render()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard isMovingFromParent else { return }
        if !model.isMoving { model.stop() }
        if model.isHomeNew, !isOpening { env.session.reconnect() }
    }

    private func render() {
        showStep()
        setRows(model.rows.map { row in
            TVRowItem(
                id: row.id, title: row.title, subtitle: row.subtitle, value: row.isOn.map { $0 ? String(localized: "On") : String(localized: "Off") } ?? row.value,
                symbol: row.symbol, accessory: row.opens ? .chevron : .none, isEnabled: row.isEnabled
            )
        })
    }

    private func showStep() {
        panel.configure(MoveHouseCopy.status(of: model), isKnown: model.new != nil)
    }

    override func rowDidSelect(_ id: String) {
        guard let row = model.row(id) else { return }
        switch row.kind {
        case .action(let action): perform(action)
        case .from: choose(MoveHouseCopy.from, except: model.old) { [model] in model.choose(old: $0) }
        case .to: choose(MoveHouseCopy.to, except: model.new) { [model] in model.choose(new: $0) }
        case .turnAround: model.turnAround()
        case .belonging(let what): model.setTaken(row.isOn == false, what)
        case .inStep: setInStep(row.isOn == false)
        case .behind: show(row.title, nil, model.behind)
        case .guesses:
            guard let plan = model.plan else { return }
            show(row.title, MoveHouseCopy.foundByNameBody, MoveHouseCopy.guesses(plan))
        }
    }

    private func perform(_ action: MoveHouseModel.Action) {
        switch action {
        case .signIn: signIn()
        case .move: model.move()
        case .stop: model.stop()
        case .again: model.again()
        case .open: open()
        }
    }

    private func open() {
        guard model.open() != nil else { return }
        isOpening = true
        env.session.reconnect()
    }

    /// Both servers stand in Home from now on, which is part of Crucible Pro.
    private func setInStep(_ isOn: Bool) {
        guard isOn else { return model.setInStep(false) }
        ProAccess.shared.requestUnlock(.severalServers) { [weak self] isUnlocked in
            if isUnlocked { self?.model.setInStep(true) }
        }
    }

    private func choose(_ title: String, except chosen: Home?, _ choose: @escaping (Home) -> Void) {
        let sheet = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)
        for home in model.homes where home != chosen {
            sheet.addAction(UIAlertAction(title: home.name, style: .default) { _ in choose(home) })
        }
        sheet.addAction(UIAlertAction(title: MoveHouseCopy.anotherServer, style: .default) { [weak self] _ in self?.signIn() })
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(sheet, animated: TVMotion.animationsEnabled)
    }

    /// The server to move to takes part in the move and stands nowhere else, so this needs no Pro.
    private func signIn() {
        let onboarding = TVScreens.onboarding(mode: .moveHouse) { [weak self] _ in
            self?.dismiss(animated: true) { self?.model.welcome() }
        }
        let navigation = TVNavigation.makeNavigationController(root: onboarding)
        navigation.modalPresentationStyle = .fullScreen
        present(navigation, animated: true)
    }

    private func show(_ title: String, _ body: String?, _ lines: [MoveHouseCopy.Line]) {
        TVNavigation.push(TVMoveHouseLinesViewController(title: title, body: body, lines: lines), from: self)
    }
}

/// What stays behind, or what was recognised by its name alone: a line for each.
private final class TVMoveHouseLinesViewController: TVSettingsScaffold {
    private let heading: TVSettingsHeading
    private let lines: [MoveHouseCopy.Line]

    init(title: String, body: String?, lines: [MoveHouseCopy.Line]) {
        heading = TVSettingsHeading(title: title, body: body)
        self.lines = lines
        super.init()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        installHeading(heading)
        setRows(lines.map { TVRowItem(id: $0.id, title: $0.title, subtitle: $0.detail, isStatic: true) })
    }
}

/// Both servers with a path between them that fills as the move goes on, and what is going on in words.
private final class TVMoveHousePanel: TVReadOnlyPanel {
    private static let wellSize: CGFloat = 140

    private let oldWell = TVMoveHousePanel.well(tint: Theme.Color.accentText, background: Theme.Color.accentTint)
    private let newWell = TVMoveHousePanel.well(tint: .white, background: Theme.Color.accent)
    private let path = UIProgressView(progressViewStyle: .default)
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        path.progressTintColor = Theme.Color.accent
        path.trackTintColor = Theme.Color.surfaceRaised
        let servers = UIStackView(arrangedSubviews: [oldWell, path, newWell])
        servers.alignment = .center
        servers.spacing = Theme.Space.m
        titleLabel.font = Theme.Font.title2
        detailLabel.font = Theme.Font.callout
        detailLabel.textColor = Theme.Color.labelSecondary
        titleLabel.numberOfLines = 0
        detailLabel.numberOfLines = 0
        let root = UIStackView(arrangedSubviews: [servers, titleLabel, detailLabel])
        root.axis = .vertical
        root.spacing = Theme.Space.s
        root.setCustomSpacing(Theme.Space.l, after: servers)
        root.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: contentView.topAnchor),
            root.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            root.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
        accessibilityIdentifier = "moveHouse.status"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ status: MoveHouseCopy.Status, isKnown: Bool) {
        let share = Float(status.path)
        path.setProgress(share, animated: window != nil && share > path.progress)
        newWell.alpha = isKnown ? 1 : 0.4
        let isNews = titleLabel.text != nil && titleLabel.text != status.title
        titleLabel.text = status.title
        titleLabel.textColor = status.tone == .failure ? Theme.Color.destructive : Theme.Color.label
        detailLabel.text = status.detail
        detailLabel.isHidden = status.detail == nil
        accessibilityLabel = [status.title, status.detail].compactMap(\.self).joined(separator: ". ")
        accessibilityValue = status.progress.map { $0.formatted(.percent.precision(.fractionLength(0))) }
        if isNews { UIAccessibility.post(notification: .announcement, argument: status.title) }
    }

    private static func well(tint: UIColor, background: UIColor) -> UIView {
        let well = UIImageView(image: UIImage(systemName: "server.rack"))
        well.contentMode = .center
        well.tintColor = tint
        well.backgroundColor = background
        well.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 64, weight: .semibold)
        well.layer.cornerRadius = Theme.Radius.l
        well.layer.cornerCurve = .continuous
        well.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([well.widthAnchor.constraint(equalToConstant: wellSize), well.heightAnchor.constraint(equalToConstant: wellSize)])
        return well
    }
}
