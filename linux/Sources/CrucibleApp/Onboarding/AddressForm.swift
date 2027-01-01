import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// Fields one under another, an error line, the step under way and the button that sends them (`TVAddressForm`). Return goes on
/// to the next field and, in the last one, submits as the button does; the screen around it reads the fields and reports back
/// through `setBusy` and `showError`.
@MainActor
class FieldForm: View {
    var onSubmit: (() -> Void)?

    let fields: [TextFieldView]
    private let title: String
    private let button: ButtonView
    private let errorLine = StatusLineView()
    private let statusLine = StatusLineView()
    private(set) var isBusy = false

    init(fields: [TextFieldView], button title: String) {
        self.fields = fields
        self.title = title
        button = ButtonView(style: .primary, title: title)
        super.init()
        for (place, field) in fields.enumerated() {
            field.onChange = { [weak self] _ in self?.clearError() }
            field.onSubmit = { [weak self] _ in self?.entered(place) }
        }
        button.onPress = { [weak self] in self?.submit() }
        for line in [errorLine, statusLine] { line.isCentered = true }
        (fields + [errorLine, statusLine, button]).forEach(addSubview)
    }

    override var preferredFocusView: View? { isBusy ? button : fields.first { $0.text.isEmpty } ?? fields.last }
    override var remembersFocus: Bool { true }

    private func clearError() {
        guard !errorLine.text.isEmpty else { return }
        errorLine.show(nil)
        linesChanged()
    }

    private func linesChanged() {
        superview?.setNeedsLayout()
        setNeedsLayout()
    }

    private func entered(_ place: Int) {
        guard place + 1 < fields.count else { return submit() }
        window?.focus.focus(fields[place + 1], animated: true)
    }

    /// Busy shows the step under way with a spinner; the button stays focusable so Escape still has somewhere to start.
    func setBusy(_ busy: Bool, status: String? = nil) {
        isBusy = busy
        statusLine.show(busy ? status : nil, busy: busy)
        button.title = busy ? String(localized: "Connecting…") : title
        if busy, fields.contains(where: \.isFocused) { window?.focus.focus(button, animated: false) }
        linesChanged()
    }

    func showError(_ message: String) {
        errorLine.show(message, tone: .error)
        linesChanged()
    }

    func updateStatus(_ text: String) {
        statusLine.show(text, busy: isBusy)
        linesChanged()
    }

    private func submit() {
        guard !isBusy else { return }
        onSubmit?()
    }

    /// The lines under the fields with the room after each, or nothing for a line that is empty.
    private func linesHeight(width: Float) -> Float {
        let gap = Theme.current.metrics.tv(16)
        return [errorLine, statusLine].reduce(0) { total, line in
            let height = line.sizeThatFits(Size(width: width, height: 0)).height
            return total + (height > 0 ? height + gap : 0)
        }
    }

    private var fieldsHeight: Float {
        let metrics = Theme.current.metrics
        return Float(fields.count) * metrics.primaryControlHeight + Float(fields.count - 1) * metrics.tv(20)
    }

    override func sizeThatFits(_ size: Size) -> Size {
        let metrics = Theme.current.metrics
        return Size(width: size.width, height: fieldsHeight + metrics.tv(24) + linesHeight(width: size.width) + metrics.primaryControlHeight)
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        for (place, field) in fields.enumerated() {
            field.frame = Rect(x: 0, y: Float(place) * (metrics.primaryControlHeight + metrics.tv(20)), width: frame.width, height: metrics.primaryControlHeight)
        }
        var y = fieldsHeight + metrics.tv(16)
        for line in [errorLine, statusLine] {
            let height = line.sizeThatFits(Size(width: frame.width, height: 0)).height
            line.frame = Rect(x: 0, y: y, width: frame.width, height: height)
            if height > 0 { y += height + metrics.tv(16) }
        }
        let size = button.sizeThatFits(Size(width: frame.width, height: metrics.primaryControlHeight))
        let top = fieldsHeight + metrics.tv(24) + linesHeight(width: frame.width)
        button.frame = Rect(x: ((frame.width - size.width) / 2).rounded(), y: top, width: size.width, height: size.height)
    }
}

/// The address of a Plex server and Connect.
@MainActor
final class AddressForm: FieldForm {
    static let placeholder = String(localized: "192.168.1.20 or https://host:32400")

    init(initialText: String?) {
        let field = TextFieldView(placeholder: Self.placeholder, symbol: nil)
        field.setText(initialText ?? "", notify: false)
        super.init(fields: [field], button: String(localized: "Connect", comment: "Button that connects to the entered server address"))
    }

    var text: String { fields[0].text }
}

/// Add by Address during onboarding (`TVAddressViewController`): an IP address, a hostname or a full URL; Crucible tries
/// https first, then http, and keeps the server's identity when it is the one the person was choosing.
@MainActor
final class AddressScreen: ScreenView {
    var onConnected: ((PlexConnection) -> Void)?

    private let discovery: ServerDiscovery
    private let known: ServerChoice?
    private let heading: ScreenTitleView
    private let form = AddressForm(initialText: RememberedServerAddress.text)
    private var connectTask: Task<Void, Never>?

    init(discovery: ServerDiscovery, known: ServerChoice?, message: String?) {
        self.discovery = discovery
        self.known = known
        heading = ScreenTitleView(title: String(localized: "Add by Address"), detail: Self.detail(for: known))
        super.init()
        heading.columnWidth = Theme.current.metrics.formColumn
        [heading, form].forEach(addSubview)
        form.onSubmit = { [weak self] in
            guard let self else { return }
            self.connect(self.form.text)
        }
        if let message { form.showError(message) }
    }

    override var preferredFocusView: View? { form }

    override func screenWillDisappear() {
        connectTask?.cancel()
        connectTask = nil
    }

    private static func detail(for known: ServerChoice?) -> String {
        let base = String(localized: "Enter your server’s IP address or hostname, such as 192.168.1.20 or a Tailscale name. The default port is 32400.")
        guard let known, TailnetPresence.isConnected, let note = ConnectRecovery.tailnetLookupNote(serverName: known.name) else { return base }
        return base + " " + note
    }

    private func connect(_ text: String) {
        guard connectTask == nil else { return }
        guard let address = ServerAddress.parse(text) else {
            form.showError(ServerAddress.invalidMessage)
            return
        }
        RememberedServerAddress.remember(address)
        form.setBusy(true, status: String(localized: "Connecting to \(address.host)…"))
        let (discovery, known) = (discovery, known)
        connectTask = Task { [weak self] in
            let outcome = await discovery.connect(toAddress: address, known: known) { [weak self] progress in
                self?.form.updateStatus(progress.message)
            }
            guard let self, !Task.isCancelled else { return }
            self.connectTask = nil
            switch outcome {
            case .connected(let connection):
                self.onConnected?(connection)
            case .failed(let message), .needsAddress(let message?):
                self.form.setBusy(false)
                self.form.showError(message)
            case .needsAddress(nil), .cancelled:
                self.form.setBusy(false)
            }
        }
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        let width = min(metrics.formColumn, frame.width - metrics.sideMargin * 2)
        let titleHeight = heading.sizeThatFits(bounds.size).height
        let formHeight = form.sizeThatFits(Size(width: width, height: 0)).height
        let top = max(metrics.tv(120), ((frame.height - titleHeight - metrics.tv(60) - formHeight) / 2).rounded())
        heading.frame = Rect(x: 0, y: top, width: frame.width, height: titleHeight)
        form.frame = Rect(x: ((frame.width - width) / 2).rounded(), y: heading.frame.maxY + metrics.tv(60), width: width, height: formHeight)
    }

    override func draw(_ context: inout DrawContext) {
        context.fill(bounds, color: Theme.current.palette.canvas)
    }
}
