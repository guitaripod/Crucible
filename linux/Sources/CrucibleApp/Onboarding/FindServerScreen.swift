import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// Signing in to Jellyfin or Emby, first step: the servers heard at home and a field for an address. Choosing one goes on to who
/// is watching.
@MainActor
final class FindServerScreen: ScreenView {
    private let model: ServerSignInModel
    private let page = PageView()
    private let heading = ScreenTitleView(title: ServerSignInCopy.serverTitle, detail: ServerSignInCopy.serverBody)
    private let form: FieldForm
    private let nearby = RowListView()
    private var viewer: ViewerSignInScreen?

    var onSignedIn: ((ServerPass) -> Void)?

    /// `known` is where a server the viewer used before, or is invited to, answers; it is opened without asking which.
    init(known: [URL] = [], id: String? = nil) {
        let entered = Entered()
        model = ServerSignInModel(known: known, id: id) { entered.pass?($0) }
        form = FieldForm(fields: [TextFieldView(placeholder: ServerSignInCopy.addressPlaceholder, symbol: nil)], button: ServerSignInCopy.continueButton)
        super.init()
        let column = Theme.current.metrics.formColumn
        heading.columnWidth = column
        nearby.columnWidth = column
        addSubview(page)
        page.setSections([heading, nearby, ColumnSection(form, width: column)])
        form.onSubmit = { [weak self] in
            guard let self else { return }
            self.model.open(self.form.fields[0].text)
        }
        entered.pass = { [weak self] in self?.onSignedIn?($0) }
        nearby.onSelect = { [weak self] row in
            guard let self, let server = self.model.nearby.first(where: { $0.id == row.id }) else { return }
            self.model.open(server)
        }
        model.onChange = { [weak self] in self?.render() }
        render()
    }

    /// Lets the model be made before there is a screen to tell.
    @MainActor
    private final class Entered {
        var pass: ((ServerPass) -> Void)?
    }

    override var preferredFocusView: View? { model.nearby.isEmpty ? form : nearby }

    override func screenDidAppear() {
        if viewer != nil {
            viewer = nil
            model.back()
        }
        model.start()
    }

    private func render() {
        if case .viewer(let door, let accounts) = model.step {
            if let viewer { return viewer.render() }
            let next = ViewerSignInScreen(model: model, door: door, accounts: accounts)
            viewer = next
            navigation?.push(next)
            form.setBusy(false)
            return
        }
        form.setBusy(model.isBusy, status: model.isBusy ? String(localized: "Connecting…") : nil)
        if let message = model.message { form.showError(message) }
        let isFirstHeard = nearby.items.first?.isStatic == true && !model.nearby.isEmpty
        let searching = RowItem(id: "searching", title: ServerSignInCopy.searching, symbol: "antenna.radiowaves.left.and.right", isStatic: true)
        nearby.setItems(model.nearby.isEmpty ? [searching] : model.nearby.map {
            RowItem(id: $0.id, title: $0.name, subtitle: $0.addresses.first?.host, symbol: "server.rack", accessory: .chevron)
        })
        if isFirstHeard, form.fields[0].text.isEmpty, containsFocus { window?.focus.focus(nearby, animated: false) }
        setNeedsLayout()
    }

    override func layoutSubviews() { page.stand(in: bounds) }

    override func draw(_ context: inout DrawContext) { context.fill(bounds, color: Theme.current.palette.canvas) }
}

/// The second step: the accounts the server shows, a name and a password, and beside them a code to approve where the viewer is
/// signed in already.
@MainActor
private final class ViewerSignInScreen: ScreenView {
    private let model: ServerSignInModel
    private let page = PageView()
    private let heading: ScreenTitleView
    private let accounts: [JellyfinAccount]
    private let people = RowListView()
    private let form: FieldForm
    private let code: ServerCodeView
    private var name: TextFieldView { form.fields[0] }
    private var password: TextFieldView { form.fields[1] }

    init(model: ServerSignInModel, door: ServerDoor, accounts: [JellyfinAccount]) {
        self.model = model
        self.accounts = accounts
        heading = ScreenTitleView(title: ServerSignInCopy.viewerTitle(door), detail: door.address.host)
        let fields = [TextFieldView(placeholder: ServerSignInCopy.name, symbol: nil), TextFieldView(placeholder: ServerSignInCopy.password, symbol: nil)]
        fields[1].isSecure = true
        form = FieldForm(fields: fields, button: ServerSignInCopy.signIn)
        code = ServerCodeView(body: ServerSignInCopy.codeBody(door))
        super.init()
        let column = Theme.current.metrics.formColumn
        heading.columnWidth = column
        people.columnWidth = column
        people.setItems(accounts.map { RowItem(id: $0.id, title: $0.name, symbol: "person.crop.circle.fill", accessory: $0.hasPassword ? .none : .chevron) })
        people.isHidden = accounts.isEmpty
        addSubview(page)
        page.setSections([heading, people, ColumnSection(form, width: column), ColumnSection(code, width: column)])
        people.onSelect = { [weak self] row in self?.choose(row.id) }
        form.onSubmit = { [weak self] in
            guard let self else { return }
            self.model.signIn(name: self.name.text, password: self.password.text)
        }
        render()
    }

    override var preferredFocusView: View? { accounts.isEmpty ? form : people }

    /// An account without a password goes straight in; any other waits for it.
    private func choose(_ id: String) {
        guard let account = accounts.first(where: { $0.id == id }) else { return }
        name.setText(account.name)
        guard account.hasPassword else { return model.signIn(name: account.name, password: "") }
        window?.focus.focus(password, animated: true)
    }

    func render() {
        form.setBusy(model.isBusy, status: model.isBusy ? String(localized: "Signing in…") : nil)
        if let message = model.message { form.showError(message) }
        code.code = model.code
        setNeedsLayout()
    }

    override func layoutSubviews() { page.stand(in: bounds) }

    override func draw(_ context: inout DrawContext) { context.fill(bounds, color: Theme.current.palette.canvas) }
}

/// The code to approve elsewhere with a line on how; nothing while there is none.
@MainActor
private final class ServerCodeView: View {
    var code: String? {
        didSet {
            guard code != oldValue else { return }
            superview?.setNeedsLayout()
            setNeedsDisplay()
        }
    }
    private let body: String

    init(body: String) {
        self.body = body
        super.init()
    }

    override var accessibilityLabel: String? { code.map { "\(ServerSignInCopy.codeTitle). \($0.map(String.init).joined(separator: " ")). \(body)" } }
    override var accessibilityRole: AccessibilityRole { .paragraph }

    private func lines(_ width: Float) -> (title: TextLayout, body: TextLayout) {
        let type = Theme.current.type
        let scale = window?.scale ?? 1
        return (TextLayout(ServerSignInCopy.codeTitle, font: type.title3, maxWidth: width, alignment: .center, scale: scale),
                TextLayout(body, font: type.callout, maxWidth: width, maxLines: 4, alignment: .center, scale: scale))
    }

    private var gap: Float { Theme.current.metrics.tv(28) }

    override func sizeThatFits(_ size: Size) -> Size {
        guard let code else { return Size(width: size.width, height: 0) }
        let lines = lines(size.width)
        return Size(width: size.width, height: gap * 2 + lines.title.size.height + gap + CodeTiles.size(of: code).height + gap + lines.body.size.height + gap)
    }

    override func draw(_ context: inout DrawContext) {
        guard let code, let scale = window?.scale else { return }
        let palette = Theme.current.palette
        let lines = lines(bounds.width)
        var y = gap * 2
        context.text(lines.title, at: Point(x: ((bounds.width - lines.title.size.width) / 2).rounded(), y: y), color: palette.label)
        y += lines.title.size.height + gap
        let tiles = CodeTiles.size(of: code)
        CodeTiles.draw(code, at: Point(x: ((bounds.width - tiles.width) / 2).rounded(), y: y), scale: scale, context: &context)
        y += tiles.height + gap
        context.text(lines.body, at: Point(x: ((bounds.width - lines.body.size.width) / 2).rounded(), y: y), color: palette.labelSecondary)
    }
}

private extension PageView {
    /// Fills `bounds` with the page, its sections in the middle while they fit, as the other steps of signing in stand.
    func stand(in bounds: Rect) {
        let height = sections.filter { !$0.isHidden }.reduce(0) { $0 + $1.sizeThatFits(bounds.size).height }
        topInset = max(Theme.current.metrics.tabBarClearance, ((bounds.height - height) * 0.42).rounded())
        frame = bounds
    }
}

/// A view centred in a page at a column's width.
@MainActor
private final class ColumnSection: View {
    private let content: View
    private let width: Float

    init(_ content: View, width: Float) {
        self.content = content
        self.width = width
        super.init()
        addSubview(content)
    }

    override var preferredFocusView: View? { content }

    private func column(_ width: Float) -> Float { min(self.width, width - pageSideMargin * 2) }

    override func sizeThatFits(_ size: Size) -> Size {
        let height = content.sizeThatFits(Size(width: column(size.width), height: 0)).height
        return Size(width: size.width, height: height > 0 ? height + Theme.current.metrics.tv(24) : 0)
    }

    override func layoutSubviews() {
        let width = column(frame.width)
        content.frame = Rect(x: ((frame.width - width) / 2).rounded(), y: 0, width: width, height: content.sizeThatFits(Size(width: width, height: 0)).height)
    }
}
