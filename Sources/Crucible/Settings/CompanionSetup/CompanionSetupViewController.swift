import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// Setting Crucible Server up, as three steps on one screen: start it on the computer with Plex, scan the code that
/// computer shows, done. The first step says each thing to do there in plain words and sends them to the computer;
/// the screen watches for the server beside Plex and ticks that step by itself, pairs from a scanned code or a typed
/// one without another tap, and asks at the end how it went. On the device of the Plex server's owner the scan also
/// signs the server in to Plex, so the computer never asks for an account.
final class CompanionSetupViewController: UIViewController, UITextFieldDelegate {
    private static let lookEvery: Duration = .seconds(3)
    private static let copiedFor: Duration = .seconds(2)
    private static let keyboardLeaves: Duration = .milliseconds(450)

    private var setup = CompanionSetup()
    private var verdict: SetupVerdict?
    private var looking: Task<Void, Never>?
    private var pairing: Task<Void, Never>?
    private var copiedReturn: Task<Void, Never>?
    private var statusReveal: Task<Void, Never>?
    private let scanner = CompanionCodeScanner()
    nonisolated(unsafe) private var changeObserver: (any NSObjectProtocol)?

    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private let installStep = CompanionSetupStepView(number: 1, title: CompanionSetupCopy.installTitle, body: CompanionSetupCopy.installBody)
    private let pairStep = CompanionSetupStepView(number: 2, title: CompanionSetupCopy.pairTitle, body: CompanionSetupCopy.pairBody)
    private let doneStep = CompanionSetupStepView(number: 3, title: CompanionSetupCopy.doneTitle, body: CompanionSetupCopy.doneBody, isLast: true)
    private let installTools = UIStackView()
    private let pairTools = UIStackView()
    private let doneTools = UIStackView()
    private let foundStatus = CompanionSetupStatusView()
    private let pairStatus = CompanionSetupStatusView()
    private let feedback = CompanionSetupFeedbackView()
    private let codeField = UITextField()
    private let copyButton = UIButton()
    private let sendButton = UIButton()
    private let scanButton = UIButton()
    private let stuckButton = UIButton(configuration: CompanionSetupFeedbackView.plain(CompanionSetupCopy.stuck, symbol: "bubble.left"))

    deinit {
        if let changeObserver { NotificationCenter.default.removeObserver(changeObserver) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = CompanionCopy.title
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = Theme.Color.canvas
        view.accessibilityIdentifier = "companionSetup"
        setup.paired = CompanionStore.current()?.name
        layOut()
        fillInstallStep()
        fillPairStep()
        fillDoneStep()
        show(animated: false)
        changeObserver = NotificationCenter.default.addObserver(forName: .companionChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.pairingChanged() }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("companion_setup")
        CompanionSetupSignal.opened.send()
        look()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        looking?.cancel()
        looking = nil
    }

    // MARK: - Layout

    private func layOut() {
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = true
        scroll.keyboardDismissMode = .interactive
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(stack)
        let fills = stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -Theme.Space.m * 2)
        fills.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: Theme.Space.m),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -Theme.Space.l),
            stack.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 560),
            stack.widthAnchor.constraint(lessThanOrEqualTo: scroll.frameLayoutGuide.widthAnchor, constant: -Theme.Space.m * 2),
            fills,
        ])
        stack.addArrangedSubview(makeHero())
        stack.setCustomSpacing(Theme.Space.l, after: stack.arrangedSubviews[0])
        for step in [installStep, pairStep, doneStep] { stack.addArrangedSubview(step) }
        stuckButton.addAction(UIAction { [weak self] _ in self?.writeToMe() }, for: .primaryActionTriggered)
        stuckButton.contentHorizontalAlignment = .leading
        stuckButton.accessibilityIdentifier = "companionSetup.stuck"
        stack.addArrangedSubview(stuckButton)
        for tools in [installTools, pairTools, doneTools] {
            tools.axis = .vertical
            tools.alignment = .fill
            tools.spacing = Theme.Space.xs
        }
    }

    /// What the server is for, above the steps: its mark, the promise in a line, and the longer word on it.
    private func makeHero() -> UIView {
        let mark = UIImageView(image: UIImage(systemName: "server.rack", withConfiguration: UIImage.SymbolConfiguration(pointSize: 24, weight: .semibold)))
        mark.tintColor = Theme.Color.accentText
        mark.contentMode = .center
        mark.backgroundColor = Theme.accentSubtle
        mark.layer.cornerRadius = 14
        mark.layer.cornerCurve = .continuous
        mark.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([mark.widthAnchor.constraint(equalToConstant: 56), mark.heightAnchor.constraint(equalToConstant: 56)])
        let markRow = UIStackView(arrangedSubviews: [mark, UIView()])
        let headline = Self.label(ServerCardCopy.invitationTitle, Theme.Font.title2, Theme.Color.label)
        headline.accessibilityTraits = .header
        let hero = UIStackView(arrangedSubviews: [markRow, headline, Self.label(CompanionCopy.pitch, Theme.Font.subheadline, Theme.Color.labelSecondary)])
        hero.axis = .vertical
        hero.spacing = Theme.Space.xs
        hero.setCustomSpacing(Theme.Space.s, after: markRow)
        return hero
    }

    private func fillInstallStep() {
        let command = Self.label(CompanionCopy.installCommand, Theme.Font.scaled(.footnote, .monospacedSystemFont(ofSize: 13, weight: .regular)), Theme.Color.label)
        command.lineBreakMode = .byCharWrapping
        let box = Self.boxed(command)
        box.accessibilityIdentifier = "companionSetup.command"
        copyButton.addAction(UIAction { [weak self] _ in self?.copyCommand() }, for: .primaryActionTriggered)
        copyButton.accessibilityIdentifier = "companionSetup.copy"
        sendButton.addAction(UIAction { [weak self] _ in self?.sendGuide() }, for: .primaryActionTriggered)
        sendButton.accessibilityIdentifier = "companionSetup.send"
        let docker = UIButton(configuration: CompanionSetupFeedbackView.plain(CompanionSetupCopy.dockerSteps, symbol: "shippingbox"))
        docker.addAction(UIAction { _ in UIApplication.shared.open(CompanionCopy.installURL) }, for: .primaryActionTriggered)
        docker.contentHorizontalAlignment = .leading
        docker.accessibilityIdentifier = "companionSetup.docker"
        let platforms = Self.label(CompanionSetupCopy.platforms, Theme.Font.footnote, Theme.Color.labelSecondary)
        let pasteHint = Self.hint(CompanionSetupCopy.pasteHint, symbol: "doc.on.clipboard")
        let terminalHint = Self.hint(CompanionSetupCopy.terminalHint, symbol: "apple.terminal")
        for view in [Self.hint(CompanionSetupCopy.sendHint, symbol: "paperplane"), sendButton, terminalHint, pasteHint, box, copyButton, platforms, docker] {
            installTools.addArrangedSubview(view)
        }
        installTools.setCustomSpacing(Theme.Space.m, after: sendButton)
        installTools.setCustomSpacing(Theme.Space.m, after: terminalHint)
        installTools.setCustomSpacing(Theme.Space.s, after: copyButton)
        installTools.setCustomSpacing(0, after: platforms)
        installStep.add(installTools)
        foundStatus.accessibilityIdentifier = "companionSetup.found"
        installStep.add(foundStatus)
    }

    private func fillPairStep() {
        scanButton.addAction(UIAction { [weak self] _ in self?.scan() }, for: .primaryActionTriggered)
        scanButton.accessibilityIdentifier = "companionSetup.scan"
        scanButton.isHidden = !CompanionCodeScanner.isSupported

        codeField.font = Theme.Font.scaled(.body, .monospacedSystemFont(ofSize: 17, weight: .medium))
        codeField.adjustsFontForContentSizeCategory = true
        codeField.textColor = Theme.Color.label
        codeField.attributedPlaceholder = NSAttributedString(string: CompanionCopy.codePlaceholder, attributes: [.foregroundColor: Theme.Color.labelTertiary])
        codeField.autocapitalizationType = .allCharacters
        codeField.autocorrectionType = .no
        codeField.spellCheckingType = .no
        codeField.smartDashesType = .no
        codeField.returnKeyType = .done
        codeField.clearButtonMode = .whileEditing
        codeField.delegate = self
        codeField.accessibilityLabel = CompanionCopy.enterCode
        codeField.accessibilityIdentifier = "companionSetup.code"
        codeField.addAction(UIAction { [weak self] _ in self?.codeChanged() }, for: .editingChanged)
        let box = Self.boxed(codeField)
        codeField.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true

        let typeInstead = Self.label(CompanionSetupCopy.typeInstead, Theme.Font.footnote, Theme.Color.labelSecondary)
        pairTools.addArrangedSubview(scanButton)
        pairTools.addArrangedSubview(typeInstead)
        pairTools.addArrangedSubview(box)
        pairTools.setCustomSpacing(Theme.Space.s, after: scanButton)
        typeInstead.isHidden = !CompanionCodeScanner.isSupported
        pairStep.add(pairTools)
        pairStatus.accessibilityIdentifier = "companionSetup.pairStatus"
        pairStep.add(pairStatus)
    }

    private func fillDoneStep() {
        feedback.onVerdict = { [weak self] verdict in
            self?.verdict = verdict
            (verdict == .easy ? CompanionSetupSignal.easy : .hard).send()
            self?.revealAnswered()
        }
        feedback.onTellMore = { [weak self] in self?.writeToMe() }
        let done = ThemeButton.primary(title: CompanionSetupCopy.done)
        done.addAction(UIAction { [weak self] _ in self?.finish() }, for: .primaryActionTriggered)
        done.accessibilityIdentifier = "companionSetup.done"
        doneTools.spacing = Theme.Space.m
        doneTools.addArrangedSubview(feedback)
        doneTools.addArrangedSubview(done)
        doneStep.add(doneTools)
    }

    private static func label(_ text: String, _ font: UIFont, _ color: UIColor) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = font
        label.textColor = color
        label.numberOfLines = 0
        label.adjustsFontForContentSizeCategory = true
        return label
    }

    /// One thing to do on the computer: a symbol and a sentence, read as one.
    private static func hint(_ text: String, symbol: String) -> UIView {
        let mark = UIImageView(image: UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(textStyle: .subheadline, scale: .medium)))
        mark.tintColor = Theme.Color.accentText
        mark.contentMode = .center
        mark.setContentHuggingPriority(.required, for: .horizontal)
        mark.setContentCompressionResistancePriority(.required, for: .horizontal)
        mark.widthAnchor.constraint(greaterThanOrEqualToConstant: 24).isActive = true
        mark.isAccessibilityElement = false
        let row = UIStackView(arrangedSubviews: [mark, label(text, Theme.Font.subheadline, Theme.Color.label)])
        row.alignment = .firstBaseline
        row.spacing = Theme.Space.xs
        return row
    }

    /// `content` on a raised shape of its own, as the command and the code field sit.
    private static func boxed(_ content: UIView) -> UIView {
        let box = UIView()
        box.backgroundColor = Theme.Color.surface
        box.layer.cornerRadius = Theme.Radius.s
        box.layer.cornerCurve = .continuous
        content.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: box.topAnchor, constant: Theme.Space.s),
            content.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -Theme.Space.s),
            content.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: Theme.Space.s),
            content.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -Theme.Space.s),
        ])
        return box
    }

    // MARK: - State

    /// Draws where setup stands: each step's badge, the tools of the steps still to do, and which button leads. Once
    /// paired, the first two steps keep only their ticks and the last one opens.
    private func show(animated: Bool) {
        let paired = setup.paired != nil
        let change = { [self] in
            installStep.show(setup.phase(of: .install))
            pairStep.show(setup.phase(of: .pair))
            doneStep.show(setup.phase(of: .done))
            installTools.isHidden = paired
            pairTools.isHidden = paired
            doneTools.isHidden = !paired
            stuckButton.isHidden = paired
            drawLeadingButtons()
            if paired, foundStatus.state?.isWaiting == true { foundStatus.show(nil) }
        }
        guard animated, !UIAccessibility.isReduceMotionEnabled, view.window != nil else {
            change()
            return
        }
        UIView.animate(withDuration: 0.4, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0, options: .beginFromCurrentState) { [self] in
            change()
            stack.layoutIfNeeded()
        } completion: { [weak self] _ in
            self?.revealCurrentStep()
        }
    }

    /// The button of the step to do now is the filled one: Send to My Computer until the server is found, Scan Code
    /// after.
    private func drawLeadingButtons() {
        let installs = setup.current == .install
        sendButton.configuration = Self.action(CompanionSetupCopy.send, symbol: "square.and.arrow.up", leads: installs)
        copyButton.configuration = Self.action(CompanionSetupCopy.copy, symbol: "doc.on.doc", leads: false)
        scanButton.configuration = Self.action(CompanionSetupCopy.scan, symbol: "qrcode.viewfinder", leads: !installs)
    }

    private static func action(_ title: String, symbol: String, leads: Bool) -> UIButton.Configuration {
        var configuration = leads ? ThemeButton.primaryConfiguration(title: title, symbol: symbol) : UIButton.Configuration.gray()
        if !leads {
            configuration.title = title
            configuration.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold))
            configuration.imagePadding = 8
            configuration.cornerStyle = .capsule
            configuration.baseForegroundColor = Theme.Color.label
            configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var outgoing = incoming
                outgoing.font = Theme.Font.buttonLabel
                return outgoing
            }
        }
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20)
        return configuration
    }

    private func revealCurrentStep() {
        let step = setup.paired != nil ? doneStep : setup.found != nil ? pairStep : installStep
        guard step !== installStep else { return }
        bringUp(step)
    }

    /// Asks beside Plex whether Crucible Server answers yet, every few seconds until it does or this device is paired.
    /// A Plex server reached from away has nothing beside it to ask, so the line stays out.
    private func look() {
        guard looking == nil, setup.paired == nil, setup.found == nil else { return }
        guard !PreviouslyOnRequest.hostsBesidePlex().isEmpty, let plex = ServerBootstrap.connection()?.serverName else {
            foundStatus.show(nil)
            return
        }
        foundStatus.show(.waiting(CompanionSetupCopy.looking(plex)))
        looking = Task { [weak self] in
            while !Task.isCancelled {
                let hello = await PreviouslyOnRequest.lookBesidePlex()
                guard !Task.isCancelled, let self else { return }
                if let hello {
                    found(CompanionSetup.Found(name: hello.name, version: hello.version))
                    return
                }
                try? await Task.sleep(for: Self.lookEvery)
            }
        }
    }

    private func found(_ found: CompanionSetup.Found) {
        looking = nil
        guard setup.paired == nil, setup.found == nil else { return }
        setup.found = found
        foundStatus.show(.good(CompanionSetupCopy.found(found)))
        Haptics.light()
        CompanionSetupSignal.found.send()
        show(animated: true)
    }

    /// A pairing made or dropped anywhere: here, from a code scanned with the Camera, or on another screen.
    private func pairingChanged() {
        let name = CompanionStore.current()?.name
        guard name != setup.paired else { return }
        setup.paired = name
        if name != nil {
            looking?.cancel()
            looking = nil
            codeField.resignFirstResponder()
        } else {
            pairStatus.show(nil)
            look()
        }
        show(animated: true)
    }

    // MARK: - Install

    /// Puts the install command on the clipboard, which Universal Clipboard carries to a Mac nearby, and says so on the
    /// button for a moment.
    private func copyCommand() {
        UIPasteboard.general.string = CompanionCopy.installCommand
        Haptics.light()
        CompanionSetupSignal.commandCopied.send()
        copyButton.configuration?.title = CompanionSetupCopy.copied
        copyButton.configuration?.image = UIImage(systemName: "checkmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold))
        UIAccessibility.post(notification: .announcement, argument: CompanionCopy.installCommandCopied)
        copiedReturn?.cancel()
        copiedReturn = Task { [weak self] in
            try? await Task.sleep(for: Self.copiedFor)
            guard !Task.isCancelled else { return }
            self?.drawLeadingButtons()
        }
    }

    /// Shares the page with these same steps, which AirDrop opens on a Mac at once and Mail or Messages carry anywhere
    /// else, so the line is copied on the computer that needs it.
    private func sendGuide() {
        let share = UIActivityViewController(activityItems: [CompanionCopy.setupGuideURL], applicationActivities: nil)
        share.popoverPresentationController?.sourceView = sendButton
        share.popoverPresentationController?.sourceRect = sendButton.bounds
        share.completionWithItemsHandler = { _, completed, _, _ in
            if completed { CompanionSetupSignal.commandCopied.send() }
        }
        present(share, animated: true)
    }

    // MARK: - Pair

    private func scan() {
        codeField.resignFirstResponder()
        scanner.present(from: self, onInvite: { [weak self] invite in self?.pair(invite) }, onDenied: { [weak self] in self?.cameraDenied() })
    }

    private func cameraDenied() {
        let alert = UIAlertController(title: CompanionSetupCopy.cameraOff, message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Open Settings"), style: .default) { _ in
            guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
            UIApplication.shared.open(url)
        })
        present(alert, animated: true)
    }

    /// Shows what was typed as the terminal prints the code, and pairs the moment its last character is there.
    private func codeChanged() {
        let typed = codeField.text ?? ""
        let formatted = PairingCode.formatted(typed)
        if formatted != typed { codeField.text = formatted }
        if pairing == nil { pairStatus.show(nil) }
        guard PairingCode.isComplete(typed) else { return }
        pairTyped()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if PairingCode.isComplete(textField.text ?? "") {
            pairTyped()
        } else {
            textField.resignFirstResponder()
        }
        return false
    }

    private func pairTyped() {
        guard let invite = PreviouslyOnRequest.invite(code: PairingCode.cleaned(codeField.text ?? "")) else {
            say(.bad(CompanionError.codeRefused.message))
            return
        }
        codeField.resignFirstResponder()
        pair(invite)
    }

    /// Pairs in place, with the line under the field saying how it goes, so a refused code can be fixed where it was
    /// typed.
    private func pair(_ invite: CompanionInvite) {
        guard pairing == nil, setup.paired == nil else { return }
        say(.waiting(CompanionCopy.pairing))
        pairing = Task { [weak self] in
            do throws(CompanionError) {
                let server = try await PreviouslyOnRequest.pair(invite, deviceName: UIDevice.current.name, platform: UIDevice.current.userInterfaceIdiom == .pad ? "ipados" : "ios") // duo-audit:ignore the platform Crucible Server lists, not layout
                Haptics.success()
                CompanionSetupSignal.paired.send()
                self?.say(.good(CompanionCopy.paired(server.name)))
            } catch {
                Haptics.error()
                CompanionSetupSignal.pairFailed.send()
                self?.say(.bad(error.message))
            }
            CompanionAdvertiser.shared.refresh()
            self?.pairing = nil
            self?.pairingChanged()
        }
    }

    /// Says how pairing stands under the code field and brings the line into view once the keyboard that covered it
    /// has gone, since the list comes to rest wherever the keyboard left it.
    private func say(_ state: CompanionSetupStatusView.State) {
        pairStatus.show(state)
        statusReveal?.cancel()
        statusReveal = Task { [weak self] in
            try? await Task.sleep(for: Self.keyboardLeaves)
            guard !Task.isCancelled, let self else { return }
            view.layoutIfNeeded()
            bringUp(pairStatus)
        }
    }

    /// Keeps Done in reach on a small phone, where the answer's own line pushes it under the tab bar.
    private func revealAnswered() {
        view.layoutIfNeeded()
        bringUp(doneStep)
    }

    /// Scrolls up just far enough that `line` and some room under it clear the bottom of the list.
    private func bringUp(_ line: UIView) {
        let rect = line.convert(line.bounds, to: scroll)
        let room = scroll.bounds.height - scroll.adjustedContentInset.bottom
        let most = scroll.contentSize.height - room
        let needed = min(rect.maxY + Theme.Space.l - room, most)
        guard needed > scroll.contentOffset.y else { return }
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: needed), animated: !UIAccessibility.isReduceMotionEnabled)
    }

    // MARK: - Done

    /// Leaves for the server's own page: back to it when setup was opened from there, else in this screen's place.
    private func finish() {
        guard let navigationController, let index = navigationController.viewControllers.firstIndex(of: self) else {
            dismiss(animated: true)
            return
        }
        var screens = navigationController.viewControllers
        if index > 0, screens[index - 1] is CompanionViewController {
            navigationController.popViewController(animated: true)
            return
        }
        screens[index] = CompanionViewController()
        navigationController.setViewControllers(screens, animated: true)
    }

    /// Opens a message to me that begins with where setup stands, for whatever the two buttons cannot say.
    private func writeToMe() {
        tellMarcus(CompanionSetupFeedback.opening(setup, verdict: verdict))
    }

    #if DEBUG
    /// Shows the screen as it stands once a server was found, and once paired when `paired` is true, without a server:
    /// how a debug walk looks at those states.
    func debugShow(found name: String, paired: Bool) {
        loadViewIfNeeded()
        looking?.cancel()
        looking = nil
        setup.found = CompanionSetup.Found(name: name, version: "0.10.0")
        foundStatus.show(.good(CompanionSetupCopy.found(CompanionSetup.Found(name: name, version: "0.10.0"))))
        if paired {
            setup.paired = name
            pairStatus.show(.good(CompanionCopy.paired(name)))
        }
        show(animated: true)
    }
    #endif
}

/// The guided setup's moments as Lifestream counts them, each once for an install: how many open it, copy the command,
/// see the server found, pair, fail to, and what they say of it after.
enum CompanionSetupSignal {
    case opened, commandCopied, found, paired, pairFailed, easy, hard

    private var step: MidgarSignal.FunnelStep {
        switch self {
        case .opened: .companionSetupOpened
        case .commandCopied: .companionCommandCopied
        case .found: .companionFound
        case .paired: .companionPaired
        case .pairFailed: .companionPairFailed
        case .easy: .companionSetupEasy
        case .hard: .companionSetupHard
        }
    }

    nonisolated func send() {
        let step = step
        Task { await MidgarSignals.shared?.send(.funnelStep(step: step)) }
    }
}

private extension CompanionSetupStatusView.State {
    var isWaiting: Bool {
        if case .waiting = self { return true }
        return false
    }
}
