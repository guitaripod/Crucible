import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// Move House: the two servers and how far the move between them is on the left, what to do and what comes along on the right.
@MainActor
final class MoveHouseScreen: SettingsScaffold {
    private let model: MoveHouseModel
    private let panel = MoveHousePanel()
    private var isOpening = false

    init(api: APIClient) {
        model = MoveHouseModel.underWay ?? MoveHouseModel(api: api)
        super.init(title: MoveHouseCopy.title)
        installContext(panel)
        model.onChange = { [weak self] in self?.render() }
        model.onStep = { [weak self] in self?.showStep() }
        if !model.isMoving { model.start() }
        render()
    }

    override func screenDidAppear() {
        model.onMoving = { [weak window] in ScreenAwake.hold($0, in: window) }
    }

    override func screenWillDisappear() {
        if !model.isMoving { model.stop() }
        if model.isHomeNew, !isOpening, navigation?.screens.contains(where: { $0 === self }) == false { rootView?.onReconnect?() }
    }

    private func render() {
        showStep()
        setRows(model.rows.map { row in
            if let isOn = row.isOn {
                return .onOff(id: row.id, title: row.title, subtitle: row.subtitle, isOn: isOn, symbol: Symbol(row.symbol), isEnabled: row.isEnabled)
            }
            return RowItem(id: row.id, title: row.title, subtitle: row.subtitle, value: row.value, symbol: Symbol(row.symbol), accessory: row.opens ? .chevron : .none, isEnabled: row.isEnabled)
        })
    }

    private func showStep() {
        panel.show(MoveHouseCopy.status(of: model), isKnown: model.new != nil)
    }

    override func rowSelected(_ id: String) {
        guard let row = model.row(id), row.isEnabled else { return }
        switch row.kind {
        case .action(let action): perform(action)
        case .from: choose(row, chosen: model.old) { [model] in model.choose(old: $0) }
        case .to: choose(row, chosen: model.new) { [model] in model.choose(new: $0) }
        case .turnAround: model.turnAround()
        case .belonging(let what): model.setTaken(row.isOn == false, what)
        case .inStep: model.setInStep(row.isOn == false)
        case .behind: navigation?.push(MoveHouseLinesScreen(title: row.title, detail: nil, lines: model.behind))
        case .guesses:
            guard let plan = model.plan else { return }
            navigation?.push(MoveHouseLinesScreen(title: row.title, detail: MoveHouseCopy.foundByNameBody, lines: MoveHouseCopy.guesses(plan)))
        }
    }

    private func perform(_ action: MoveHouseModel.Action) {
        switch action {
        case .signIn: signIn()
        case .move: model.move()
        case .stop: model.stop()
        case .again: model.again()
        case .open:
            guard model.open() != nil else { return }
            isOpening = true
            rootView?.onReconnect?()
        }
    }

    private func choose(_ row: MoveHouseRow, chosen: Home?, _ choose: @escaping (Home) -> Void) {
        guard let window else { return }
        let homes = model.homes
        let items = homes.map { MenuView.Item(id: $0.id, title: $0.name, symbol: "server.rack", isChecked: $0 == chosen) }
        let menu = MenuView(title: row.title, items: items + [.init(id: "", title: MoveHouseCopy.anotherServer, symbol: "plus")],
                            anchor: rows.row(id: row.id)?.frameInWindow ?? Rect(x: frameInWindow.midX, y: frameInWindow.midY, width: 1, height: 1))
        menu.onSelect = { [weak self] item in
            guard let home = homes.first(where: { $0.id == item.id }) else { return self?.signIn() ?? () }
            choose(home)
        }
        menu.present(in: window)
    }

    /// The server to move to takes part in the move and stands nowhere else.
    private func signIn() {
        guard let window else { return }
        let onboarding = OnboardingView(mode: .moveHouse)
        onboarding.onConnected = { [weak self, weak onboarding] _ in
            onboarding?.dismiss()
            self?.model.welcome()
        }
        onboarding.onCancel = { [weak onboarding] in onboarding?.dismiss() }
        onboarding.present(in: window)
    }
}

/// What stays behind, or what was recognised by its name alone: a line for each.
@MainActor
private final class MoveHouseLinesScreen: SettingsScaffold {
    init(title: String, detail: String?, lines: [MoveHouseCopy.Line]) {
        super.init(title: title, detail: detail)
        setRows(lines.map { RowItem(id: $0.id, title: $0.title, subtitle: $0.detail, isStatic: true) })
    }
}

/// Both servers with a path between them that fills as the move goes on, and what is going on in words.
@MainActor
private final class MoveHousePanel: ReadOnlyPanelView {
    private var status: MoveHouseCopy.Status?
    private var isKnown = false
    private var share = Animated(0)

    override var accessibilityLabel: String? { [status?.title, status?.detail].compactMap { $0 }.joined(separator: ". ") }
    override var accessibilityValue: String? { status?.progress.map { $0.formatted(.percent.precision(.fractionLength(0))) } }

    private var inset: Float { Theme.current.metrics.tv(36) }
    private var well: Float { Theme.current.metrics.tv(120) }

    func show(_ status: MoveHouseCopy.Status, isKnown: Bool) {
        let target = Float(status.path)
        let isLonger = status.title != self.status?.title || status.detail != self.status?.detail
        self.status = status
        self.isKnown = isKnown
        if target > share.value, window != nil {
            share.set(target, animation: .press)
            startAnimating()
        } else {
            share = Animated(target)
        }
        if isLonger { superview?.setNeedsLayout() }
        setNeedsDisplay()
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let isMoving = share.advance(dt)
        setNeedsDisplay()
        return isMoving
    }

    private func words(width: Float, scale: Float) -> (title: TextLayout, detail: TextLayout?) {
        let type = Theme.current.type
        return (TextLayout(status?.title ?? "", font: type.title3, maxWidth: width - inset * 2, maxLines: 3, scale: scale),
                status?.detail.map { TextLayout($0, font: type.callout, maxWidth: width - inset * 2, maxLines: 8, scale: scale) })
    }

    override func sizeThatFits(_ size: Size) -> Size {
        let metrics = Theme.current.metrics
        let words = words(width: size.width, scale: window?.scale ?? 1)
        let text = words.title.size.height + (words.detail.map { metrics.tv(10) + $0.size.height } ?? 0)
        return Size(width: size.width, height: (inset * 2 + well + metrics.tv(30) + text).rounded(.up))
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let theme = Theme.current
        let metrics = theme.metrics
        let palette = theme.palette
        context.fill(bounds, radius: metrics.radiusL, color: palette.surface)
        let old = Rect(x: inset, y: inset, width: well, height: well)
        let new = Rect(x: bounds.width - inset - well, y: inset, width: well, height: well)
        draw(server: old, plate: palette.accentTint, tint: palette.accentText, context: &context)
        context.faded(isKnown ? 1 : 0.4) { faded in
            draw(server: new, plate: palette.accent, tint: palette.onArt, context: &faded)
        }
        let gap = metrics.tv(24)
        let line = metrics.tv(8)
        let track = Rect(x: old.maxX + gap, y: old.midY - line / 2, width: max(0, new.x - old.maxX - gap * 2), height: line)
        context.fill(track, radius: line / 2, color: palette.labelTertiary.withAlpha(0.35))
        if share.value > 0 {
            context.fill(Rect(x: track.x, y: track.y, width: max(line, track.width * share.value), height: line), radius: line / 2, color: palette.accent)
        }
        let words = words(width: bounds.width, scale: scale)
        let top = old.maxY + metrics.tv(30)
        context.text(words.title, at: Point(x: inset, y: top), color: status?.tone == .failure ? palette.destructive : palette.label)
        if let detail = words.detail {
            context.text(detail, at: Point(x: inset, y: top + words.title.size.height + metrics.tv(10)), color: palette.labelSecondary)
        }
    }

    private func draw(server rect: Rect, plate: Color, tint: Color, context: inout DrawContext) {
        context.fill(rect, radius: Theme.current.metrics.radiusL, color: plate)
        let glyph = rect.width * 0.5
        context.symbol("server.rack", in: Rect(x: rect.midX - glyph / 2, y: rect.midY - glyph / 2, width: glyph, height: glyph), color: tint)
    }
}
