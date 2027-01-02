import CLinuxServices
import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// Signing in on a desk: a welcome screen, then plex.tv in the browser (the code and a QR code stay on screen for signing
/// in from another device), then the account's servers, each probed for its fastest route.
@MainActor
final class OnboardingView: View {
    enum Mode { case signIn, switchServer, addServer, moveHouse, reauthenticate }

    let mode: Mode
    var onConnected: ((PlexConnection) -> Void)?
    /// The demo started from the welcome screen and the app is signed in to its library.
    var onDemo: ((PlexConnection) -> Void)?
    var onCancel: (() -> Void)?

    private let navigation: NavigationView
    private let purpose: ServerPurpose
    private var returnFocus: View?

    init(mode: Mode) {
        self.mode = mode
        purpose = switch mode {
        case .addServer: .beside
        case .moveHouse: .moving
        case .signIn, .switchServer, .reauthenticate: .first
        }
        switch mode {
        case .signIn:
            navigation = NavigationView(root: WelcomeScreen())
        case .addServer, .moveHouse:
            navigation = NavigationView(root: WelcomeScreen(purpose: purpose))
        case .reauthenticate where ServerKind.ofFirst != .plex:
            navigation = NavigationView(root: FindServerScreen(known: ServerPurpose.knownAddresses))
        case .reauthenticate:
            navigation = NavigationView(root: LinkScreen())
        case .switchServer:
            navigation = NavigationView(root: ServerBootstrap.accountToken.map { ServersScreen(discovery: ServerPurpose.first.discovery(token: $0), token: $0, offersOwnServer: true) } ?? WelcomeScreen())
        }
        super.init()
        addSubview(navigation)
        configure(navigation.screens[0])
    }

    override var preferredFocusView: View? { navigation }

    private func configure(_ screen: ScreenView) {
        if let welcome = screen as? WelcomeScreen {
            welcome.onSignIn = { [weak self] in self?.showPlex() }
            welcome.onOwnServer = { [weak self] in self?.showOwnServer() }
            welcome.onDemo = { [weak self] connection in self?.onDemo?(connection) }
        } else if let link = screen as? LinkScreen {
            link.onToken = { [weak self] token in self?.signedIn(token: token) }
        } else if let servers = screen as? ServersScreen {
            servers.onConnected = { [weak self] connection in self?.onConnected?(connection) }
            servers.onAddAddress = { [weak self, weak servers] known, message in
                guard let self, let servers else { return }
                self.addByAddress(token: servers.accountToken, known: known, message: message)
            }
            servers.onSignInAgain = { [weak self] in self?.showLink() }
            servers.onOwnServer = { [weak self] in self?.showOwnServer() }
        } else if let server = screen as? FindServerScreen {
            server.onSignedIn = { [weak self] pass in
                guard let self, let connection = self.purpose.admit(pass) else { return }
                self.onConnected?(connection)
            }
        } else if let address = screen as? AddressScreen {
            address.onConnected = { [weak self] connection in self?.onConnected?(connection) }
        }
    }

    /// Goes to the sign-in of the server somebody invited the viewer to.
    func take(_ invite: HouseInvite) {
        if invite.kind == .plex { showPlex() } else { showOwnServer(at: invite) }
    }

    /// Jellyfin and Emby: the server is found and signed in to without plex.tv.
    private func showOwnServer(at invite: HouseInvite? = nil) {
        let server = FindServerScreen(known: invite?.addresses ?? [], id: invite?.id)
        configure(server)
        navigation.push(server)
    }

    private func addByAddress(token: String, known: ServerChoice?, message: String?) {
        let address = AddressScreen(discovery: purpose.discovery(token: token), known: known, message: message)
        configure(address)
        navigation.push(address)
    }

    /// The window came back: a server list that could not reach its server looks again if Tailscale changed meanwhile.
    func windowBecameActive() {
        (navigation.top as? ServersScreen)?.windowBecameActive()
    }

    /// The code, or straight to the servers of an account that is signed in already.
    private func showPlex() {
        guard purpose != .first, let token = ServerBootstrap.accountToken else { return showLink() }
        let servers = ServersScreen(discovery: purpose.discovery(token: token), token: token)
        configure(servers)
        navigation.push(servers)
    }

    private func showLink() {
        let link = LinkScreen()
        configure(link)
        navigation.push(link)
    }

    /// The account token is saved: the link screen is replaced by the server list, so Back from the list returns to where
    /// sign-in started and never to a dead code.
    private func signedIn(token: String) {
        PlexSignIn.complete(token: token)
        let servers = ServersScreen(discovery: purpose.discovery(token: token), token: token)
        configure(servers)
        navigation.replaceTop(with: servers)
    }

    /// Escape walks back through the steps; at the first one it cancels a server switch or sign-in again.
    func handleBack() -> Bool {
        if let top = navigation.top, top.handleBack() { return true }
        if navigation.screens.count > 1 {
            if navigation.top is ServersScreen, mode == .signIn { AccountSessionReset.signOut(LinuxSession.collaborators) }
            navigation.pop()
            return true
        }
        guard mode != .signIn else { return false }
        onCancel?()
        return true
    }

    override func layoutSubviews() {
        navigation.frame = bounds
    }

    // MARK: Over the main app

    /// Covers the app in `window`, which goes on behind it, until `dismiss`; Escape walks back through the steps and out.
    func present(in window: Window) {
        returnFocus = window.focusedView
        window.contentView.addSubview(self)
        frame = window.contentView.bounds
        window.focus.focus(self, animated: false)
    }

    func dismiss() {
        guard superview != nil else { return }
        if let focus = returnFocus, focus.window != nil { window?.focus.focus(focus, animated: false) }
        removeFromSuperview()
    }

    override var isFocusScope: Bool { mode == .moveHouse }
    override var isPointerInteractive: Bool { isFocusScope }

    override func keyPressed(_ event: KeyEvent) -> Bool {
        guard isFocusScope, event.key == .escape || event.key == .back || (event.key == .left && event.modifiers == .alt) else { return false }
        return handleBack()
    }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        if isFocusScope, button == .back { _ = handleBack() }
        return isFocusScope
    }

    override func draw(_ context: inout DrawContext) {
        if isFocusScope { context.fill(bounds, color: Theme.current.palette.canvas) }
    }
}

/// The first screen, and the one that asks which kind of server to add beside the others: the breathing crystal, the wordmark, a line about the app, Sign in with Plex, Use Jellyfin or Emby and, when
/// the build carries the demo library, Try the demo with a line about it.
@MainActor
final class WelcomeScreen: ScreenView {
    var onSignIn: (() -> Void)?
    var onOwnServer: (() -> Void)?
    var onDemo: ((PlexConnection) -> Void)?
    private let purpose: ServerPurpose
    private let signIn = ButtonView(style: .primary, title: ServerSignInCopy.plexButton)
    private let ownServer = ButtonView(style: .glass, title: ServerSignInCopy.button)
    private let demo = ButtonView(style: .glass, title: DemoCopy.welcomeButton)
    private let glyph = CrystalGlyphView()
    private var isEnteringDemo = false

    init(purpose: ServerPurpose = .first) {
        self.purpose = purpose
        super.init()
        signIn.onPress = { [weak self] in self?.onSignIn?() }
        ownServer.onPress = { [weak self] in self?.onOwnServer?() }
        demo.onPress = { [weak self] in self?.startDemo() }
        [glyph, signIn, ownServer].forEach(addSubview)
        if offersDemo { addSubview(demo) }
        glyph.startBreathing()
    }

    override var preferredFocusView: View? { signIn }

    private var offersDemo: Bool { DemoMode.shared.isAvailable && purpose == .first }

    /// Starts the demo library and signs in to it, the button saying so meanwhile; a second press while it starts does
    /// nothing. When the library cannot start nothing has changed, and an alert says so.
    private func startDemo() {
        guard !isEnteringDemo else { return }
        setEnteringDemo(true)
        Task { [weak self] in
            do {
                try await DemoMode.shared.enter()
                guard let connection = ServerBootstrap.connection() else { throw DemoError.unavailable }
                self?.onDemo?(connection)
            } catch {
                MidgarLog.error("The demo could not start: \(String(describing: error))", category: .lifecycle)
                guard let self else { return }
                self.setEnteringDemo(false)
                guard let window = self.window else { return }
                AlertView.notice(title: String(localized: "Couldn’t Start the Demo"),
                                 message: String(localized: "The demo library didn't start. Try again, or sign in to your server to use your own library."),
                                 in: window)
            }
        }
    }

    private func setEnteringDemo(_ entering: Bool) {
        isEnteringDemo = entering
        demo.title = entering ? String(localized: "Starting the demo…") : DemoCopy.welcomeButton
        demo.isDimmed = entering
    }

    private var demoGap: Float { Theme.current.metrics.tv(20) }

    private func captionLayout(scale: Float) -> TextLayout {
        TextLayout(DemoCopy.welcomeCaption, font: Theme.current.type.callout, maxWidth: frame.width * 0.8, maxLines: 2, alignment: .center, scale: scale)
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        let buttons = [signIn, ownServer] + (offersDemo ? [demo] : [])
        let titles = [String(localized: "Starting the demo…")].map { ButtonView(style: .glass, title: $0) }
        let width = (buttons + (offersDemo ? titles : [])).map { $0.sizeThatFits(Size(width: 600, height: 200)).width }.max() ?? 0
        let top = (frame.height * (offersDemo ? 0.56 : 0.62)).rounded()
        for (place, button) in buttons.enumerated() {
            button.frame = Rect(x: ((frame.width - width) / 2).rounded(), y: top + Float(place) * (metrics.primaryControlHeight + demoGap),
                                width: width, height: metrics.primaryControlHeight)
        }
        let side = metrics.tv(220)
        glyph.frame = Rect(x: ((frame.width - side) / 2).rounded(), y: (frame.height * (offersDemo ? 0.12 : 0.16)).rounded(), width: side, height: side)
    }

    override func draw(_ context: inout DrawContext) {
        let theme = Theme.current
        guard let scale = window?.scale else { return }
        context.fill(bounds, color: theme.palette.canvas)
        context.glow(in: bounds, radius: 0, center: Point(x: bounds.midX, y: bounds.height * 0.4), glowRadius: bounds.width * 0.55,
                     color: theme.palette.welcomeGlow)
        let wordmark = TextLayout(purpose.title, font: Font(size: theme.type.largeTitle.size * 1.3, weight: .heavy), scale: scale)
        context.text(wordmark, at: Point(x: ((bounds.width - wordmark.size.width) / 2).rounded(), y: (bounds.height * 0.42 - wordmark.size.height / 2).rounded()),
                     color: theme.palette.label)
        let tagline = TextLayout(purpose.invitation, font: theme.type.title3, maxWidth: bounds.width * 0.8,
                                 alignment: .center, scale: scale)
        context.text(tagline, at: Point(x: ((bounds.width - tagline.size.width) / 2).rounded(), y: (bounds.height * 0.42 + wordmark.size.height / 2 + theme.metrics.tv(24)).rounded()),
                     color: theme.palette.labelSecondary)
        guard offersDemo else { return }
        let caption = captionLayout(scale: scale)
        context.text(caption, at: Point(x: ((bounds.width - caption.size.width) / 2).rounded(), y: demo.frame.maxY + theme.metrics.tv(20)),
                     color: theme.palette.labelSecondary)
    }
}

/// plex.tv's link session: the browser opens on the sign-in page at once (except in Steam's Game Mode, where a browser would
/// cover Crucible until Steam switched back, so Open plex.tv waits to be pressed); the short code for plex.tv/link and a QR
/// code of the same sign-in stay on screen for a phone, and whichever is approved first signs in.
@MainActor
final class LinkScreen: ScreenView {
    var onToken: ((String) -> Void)?
    private var task: Task<Void, Never>?
    private var codes: PlexLinkCodes?
    private let status = StatusLineView()
    private var openedBrowser = false
    private let openButton = ButtonView(style: .primary, title: String(localized: "Open plex.tv"), symbol: "arrow.up.right.circle")
    private let retryButton = ButtonView(style: .glass, title: String(localized: "Get a New Code"), symbol: "arrow.clockwise")
    private let qr = QRCodeView()
    private var column: Column?

    override init(frame: Rect = .zero) {
        super.init(frame: frame)
        openButton.onPress = { [weak self] in
            guard let url = self?.codes?.authURL else { return }
            Browser.open(url)
        }
        retryButton.onPress = { [weak self] in self?.start() }
        retryButton.isHidden = true
        openButton.isEnabled = false
        [openButton, retryButton, qr, status].forEach(addSubview)
    }

    override var preferredFocusView: View? { retryButton.isHidden ? openButton : retryButton }

    override func screenDidAppear() {
        if task == nil { start() }
    }

    override func screenWillDisappear() {
        task?.cancel()
        task = nil
    }

    private func start() {
        task?.cancel()
        codes = nil
        openedBrowser = false
        retryButton.isHidden = true
        qr.alpha = 1
        openButton.isEnabled = false
        qr.text = nil
        status.show(String(localized: "Requesting a code…"), busy: true)
        setNeedsDisplay()
        task = Task { [weak self] in
            for await state in PlexLinkSession().states() {
                guard !Task.isCancelled, let self else { return }
                self.apply(state)
            }
        }
    }

    private func apply(_ state: PlexLinkState) {
        switch state {
        case .requesting:
            status.show(String(localized: "Requesting a code…"), busy: true)
        case .waiting(let newCodes):
            codes = newCodes
            qr.text = newCodes.authURL.absoluteString
            openButton.isEnabled = true
            status.show(String(localized: "Waiting for approval…"), busy: true)
            if !openedBrowser && !LinuxDisplay.isGameMode(ProcessInfo.processInfo.environment) {
                openedBrowser = true
                Browser.open(newCodes.authURL)
            }
            window?.focus.focus(openButton, animated: false)
        case .claimed(let token):
            status.show(String(localized: "Signed in. Finding your servers…"), busy: true)
            task = nil
            onToken?(token)
        case .expired:
            status.show(String(localized: "This code has expired."), tone: .error)
            showRetry(String(localized: "Get a New Code"))
        case .failed(let message):
            status.show(message, tone: .error)
            showRetry(String(localized: "Try Again"))
        }
        setNeedsLayout()
        setNeedsDisplay()
    }

    private func showRetry(_ title: String) {
        retryButton.title = title
        retryButton.isHidden = false
        qr.alpha = 0.3
        openButton.isEnabled = false
        window?.focus.focus(retryButton, animated: false)
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        let qrSide = metrics.tv(360)
        qr.frame = Rect(x: frame.width * 0.62, y: frame.height * 0.3, width: qrSide, height: qrSide)
        let column = Column(in: frame, scale: window?.scale ?? 1, button: openButton.sizeThatFits(Size(width: 600, height: 200)), status: status)
        openButton.frame = column.button
        let retrySize = retryButton.sizeThatFits(Size(width: 600, height: 200))
        retryButton.frame = Rect(x: openButton.frame.maxX + metrics.tv(32), y: openButton.frame.y, width: retrySize.width, height: retrySize.height)
        status.frame = column.status
        self.column = column
    }

    override func draw(_ context: inout DrawContext) {
        let theme = Theme.current
        let palette = theme.palette
        guard let scale = window?.scale, let column else { return }
        context.fill(bounds, color: palette.canvas)
        context.text(column.title, at: Point(x: column.left, y: column.titleTop), color: palette.label)
        drawSteps(column, scale: scale, context: &context)
        if let code = codes?.shortCode {
            context.faded(isSpent ? 0.3 : 1) { faded in CodeTiles.draw(code, at: Point(x: column.left, y: column.codeTop), scale: scale, context: &faded) }
        }
        if qr.text != nil {
            let caption = TextLayout(String(localized: "Or scan with your phone's camera"), font: theme.type.callout, maxWidth: qr.frame.width * 1.8,
                                     alignment: .center, scale: scale)
            context.text(caption, at: Point(x: qr.frame.midX - caption.size.width / 2, y: qr.frame.maxY + theme.metrics.tv(24)), color: palette.labelSecondary)
        }
    }

    /// The code can no longer be used, so it and the QR code dim beside Get a New Code or Try Again (`TVLinkViewController`).
    private var isSpent: Bool { !retryButton.isHidden }

    /// The three steps on numbered badges, as the Apple TV lists them.
    private func drawSteps(_ column: Column, scale: Float, context: inout DrawContext) {
        let theme = Theme.current
        for (index, step) in column.steps.enumerated() {
            let circle = Rect(x: column.left, y: step.top + (step.height - column.badge) / 2, width: column.badge, height: column.badge)
            context.fill(circle, radius: column.badge / 2, color: theme.palette.accentTint)
            let number = TextLayout("\(index + 1)", font: Font(size: theme.type.body.size, weight: .bold), scale: scale)
            context.text(number, at: Point(x: (circle.midX - number.size.width / 2).rounded(), y: (circle.midY - number.size.height / 2).rounded()),
                         color: theme.palette.accentText)
            context.text(step.text, at: Point(x: column.textLeft, y: (step.top + (step.height - step.text.size.height) / 2).rounded()),
                         color: theme.palette.labelSecondary)
        }
    }

    /// Everything beside the QR code, one under the other: the title, the steps, the code, the buttons and how it goes. It begins where
    /// the page has its titles, and higher in a window too low for all of it.
    @MainActor
    private struct Column {
        struct Step {
            let text: TextLayout
            let top: Float
            let height: Float
        }

        let left: Float
        let badge: Float
        let textLeft: Float
        let title: TextLayout
        let titleTop: Float
        let steps: [Step]
        let codeTop: Float
        let button: Rect
        let status: Rect

        init(in frame: Rect, scale: Float, button size: Size, status line: StatusLineView) {
            let theme = Theme.current
            let metrics = theme.metrics
            let gap = metrics.tv(36)
            left = metrics.sideMargin * 2
            badge = metrics.tv(56)
            textLeft = left + badge + metrics.tv(24)
            let width = frame.width * 0.62 - left - metrics.tv(80)
            title = TextLayout(String(localized: "Link your Plex account"), font: theme.type.title1, maxWidth: width, maxLines: 2, scale: scale)
            let texts = Self.steps(in: width - badge - metrics.tv(24), scale: scale)
            let heights = texts.map { max(metrics.tv(56), $0.size.height) + metrics.tv(16) }
            let lineHeight = line.sizeThatFits(Size(width: width, height: 0)).height
            let codeHeight = CodeTiles.size(of: "0").height
            let whole = title.size.height + gap + heights.reduce(0, +) + gap + codeHeight + gap + size.height + metrics.tv(32) + lineHeight
            titleTop = max(metrics.tv(40), min(frame.height * 0.18, (frame.height - whole) / 2))
            var top = titleTop + title.size.height + gap
            steps = zip(texts, heights).map { text, height in
                defer { top += height }
                return Step(text: text, top: top, height: height - metrics.tv(16))
            }
            codeTop = top + gap
            button = Rect(x: left, y: codeTop + codeHeight + gap, width: size.width, height: size.height)
            status = Rect(x: left, y: button.maxY + metrics.tv(32), width: width, height: lineHeight)
        }

        /// The steps in the secondary colour, with plex.tv/link in the accent.
        private static func steps(in width: Float, scale: Float) -> [TextLayout] {
            let theme = Theme.current
            let hex = { (color: Color) in "#" + color.srgbComponents.prefix(3).map { String(format: "%02X", $0) }.joined() }
            let go = TextLayout.escapingMarkup(String(localized: "On your iPhone or computer, go to "))
            let first = "<span foreground=\"\(hex(theme.palette.labelSecondary))\">\(go)</span><span foreground=\"\(hex(theme.palette.accentText))\" weight=\"bold\">plex.tv/link</span>"
            let others = [String(localized: "Enter this code"), String(localized: "Approve Crucible")].map {
                "<span foreground=\"\(hex(theme.palette.labelSecondary))\">\(TextLayout.escapingMarkup($0))</span>"
            }
            return ([first] + others).map { TextLayout($0, font: theme.type.callout, maxWidth: width, maxLines: 2, scale: scale, markup: true, inColor: true) }
        }
    }
}

/// A code as a row of tiles, one letter each, as the Apple TV shows it.
@MainActor
enum CodeTiles {
    private static var side: Float { Theme.current.metrics.tv(96) }
    private static var gap: Float { Theme.current.metrics.tv(16) }

    static func size(of code: String) -> Size { Size(width: Float(code.count) * (side + gap) - gap, height: side * 1.2) }

    static func draw(_ code: String, at origin: Point, scale: Float, context: inout DrawContext) {
        let theme = Theme.current
        for (index, character) in code.enumerated() {
            let rect = Rect(x: origin.x + Float(index) * (side + gap), y: origin.y, width: side, height: side * 1.2)
            context.fill(rect, radius: theme.metrics.radiusM, color: theme.palette.surfaceRaised)
            let letter = TextLayout(String(character), font: Font(size: theme.type.title1.size, weight: .bold), scale: scale)
            context.text(letter, at: Point(x: rect.midX - letter.size.width / 2, y: rect.midY - letter.size.height / 2), color: theme.palette.label)
        }
    }
}

/// A QR code drawn with hard module edges on a white plate with its quiet zone.
@MainActor
final class QRCodeView: View {
    var text: String? { didSet { if text != oldValue { texture = nil; setNeedsDisplay() } } }
    private var texture: Texture?
    private var modules = 0

    private func makeTexture() {
        guard texture == nil, let text, let gpu = window?.gpu else { return }
        var width: Int32 = 0
        guard let raw = crucible_qr_encode(text, &width) else { return }
        defer { crucible_qr_free(raw) }
        let side = Int(width)
        let stride = (side + 3) & ~3
        var pixels = [UInt8](repeating: 0, count: stride * side)
        for y in 0..<side {
            for x in 0..<side where raw[y * side + x] != 0 { pixels[y * stride + x] = 255 }
        }
        guard let made = try? gpu.texture(width: side, height: side, format: .r8, renderable: false) else { return }
        _ = pixels.withUnsafeBytes { made.upload($0.baseAddress!, rowBytes: stride) }
        texture = made
        modules = side
    }

    override func draw(_ context: inout DrawContext) {
        makeTexture()
        guard let texture, modules > 0 else { return }
        context.fill(bounds, radius: Theme.current.metrics.radiusM, color: .white)
        let quiet = bounds.width * 4 / Float(modules + 8)
        context.mask(texture, in: bounds.insetBy(quiet, quiet), color: Color(hex: 0x111111), nearest: true)
    }
}
