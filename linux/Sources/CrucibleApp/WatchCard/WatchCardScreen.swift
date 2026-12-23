import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// Makes a shareable card of something the viewer watched (`WatchCardComposerViewController`): the card as it will be
/// shared, live, over the choices that shape it (movie, episode, season or show; the viewer's rating, saved to Plex as
/// they set it; a few words of their own; the look; what it shows) with Save to Pictures, Copy Image and Copy Link, whose
/// page says what the card says, under them, where the phone has its share sheet. Ctrl+S saves, Ctrl+C copies the image,
/// Ctrl+1/2/3 pick the format. Every choice but the
/// words is remembered for the next card.
@MainActor
final class WatchCardScreen: ScreenView {
    static let title = String(localized: "Share Card", comment: "Menu item and button that open the screen making a shareable image of a watched movie, episode, season or show")

    private let api: APIClient
    private let origin: WatchCardOrigin
    private var scope: WatchCardScope
    private var contents: [WatchCardScope: WatchCardContent] = [:]
    private var options = WatchCardOptions.saved()
    private var take = ""
    private var ratings: [String: UserRating] = [:]
    private var loadTask: Task<Void, Never>?
    private var confirmationTask: Task<Void, Never>?
    private var isExporting = false

    private let heading: ScreenTitleView
    private let status = StatusLineView()
    private let formatButtons: [(format: WatchCardFormat, button: ButtonView)]
    private let scopeButtons: [(scope: WatchCardScope, button: ButtonView)]
    private let rateButton = ButtonView(style: .glass, title: UserRatingCopy.title, symbol: "star")
    private let takeEditor: TextEditorView
    private let styleButtons: [(style: WatchCardStyle, button: ButtonView)]
    private let optionButtons: [(id: String, title: String, button: ButtonView)]
    private let retryButton = ButtonView(style: .glass, title: String(localized: "Try Again"), symbol: "arrow.counterclockwise")
    private let saveButton = ButtonView(style: .primary, title: String(localized: "Save to Pictures"), symbol: "square.and.arrow.down")
    private let copyButton = ButtonView(style: .glass, title: String(localized: "Copy Image"), symbol: "doc.on.doc")
    private let linkButton = ButtonView(style: .glass, title: SharingCopy.copyLink, symbol: ShareLinks.symbol)
    private let cardView = WatchCardView(draft: nil, format: .card)

    init(api: APIClient, origin: WatchCardOrigin, rated: (ratingKey: String, rating: UserRating)? = nil) {
        self.api = api
        self.origin = origin
        self.scope = origin.startingScope
        if let rated { ratings[rated.ratingKey] = rated.rating }
        let saved = WatchCardOptions.saved()
        heading = ScreenTitleView(title: Self.title)
        formatButtons = WatchCardFormat.allCases.map { ($0, ButtonView(style: .chip(selected: saved.format == $0), title: $0.title)) }
        scopeButtons = origin.scopes.map { ($0, ButtonView(style: .chip(selected: $0 == origin.startingScope), title: origin.title(for: $0))) }
        styleButtons = WatchCardStyle.allCases.map { ($0, ButtonView(style: .chip(selected: saved.style == $0), title: $0.title)) }
        takeEditor = TextEditorView(placeholder: String(localized: "Add a few words of your own", comment: "Placeholder of the field where the viewer writes a short review onto their shared watch card"))
        optionButtons = [
            ("rating", String(localized: "Rating"), ButtonView(style: .chip(selected: saved.showsRating), title: String(localized: "Rating"))),
            ("scores", String(localized: "Scores", comment: "Chip on the watch card screen that shows or hides IMDb, Rotten Tomatoes and other scores on the card"), ButtonView(style: .chip(selected: saved.showsScores), title: String(localized: "Scores", comment: "Chip on the watch card screen that shows or hides IMDb, Rotten Tomatoes and other scores on the card"))),
            ("details", String(localized: "Details"), ButtonView(style: .chip(selected: saved.showsDetails), title: String(localized: "Details"))),
            ("watched", String(localized: "When Watched", comment: "Chip on the watch card screen that shows or hides when the title was watched and how much of it"), ButtonView(style: .chip(selected: saved.showsWatched), title: String(localized: "When Watched", comment: "Chip on the watch card screen that shows or hides when the title was watched and how much of it"))),
        ]
        super.init()
        status.isCentered = true
        addSubview(cardView)
        [heading, status].forEach(addSubview)
        for (_, button) in formatButtons { addSubview(button) }
        for (_, button) in scopeButtons { addSubview(button) }
        for (_, button) in styleButtons { addSubview(button) }
        for (_, _, button) in optionButtons { addSubview(button) }
        [rateButton, takeEditor, retryButton, saveButton, copyButton, linkButton].forEach(addSubview)
        formatButtons.forEach { (format, button) in button.onPress = { [weak self] in self?.select(format) } }
        scopeButtons.forEach { (scope, button) in button.onPress = { [weak self] in self?.switchScope(scope) } }
        styleButtons.forEach { (style, button) in button.onPress = { [weak self] in self?.select(style) } }
        optionButtons.forEach { entry in entry.button.onPress = { [weak self] in self?.toggle(entry.id) } }
        rateButton.onPress = { [weak self] in self?.presentRating() }
        retryButton.onPress = { [weak self] in guard let self else { return }; self.load(self.scope) }
        saveButton.onPress = { [weak self] in self?.export(.save) }
        copyButton.onPress = { [weak self] in self?.export(.copy) }
        linkButton.onPress = { [weak self] in self?.copyLink() }
        linkButton.isHidden = !SharedTitles.isAvailable
        takeEditor.minimumLines = 2
        takeEditor.maximumLines = 3
        takeEditor.onChange = { [weak self] text in self?.takeChanged(text) }
        cardView.isHidden = true
        retryButton.isHidden = true
        applyOptionsToControls()
    }

    override var preferredFocusView: View? { saveButton }
    override var remembersFocus: Bool { true }

    override func screenDidAppear() {
        guard contents[scope] == nil, loadTask == nil else { return }
        load(scope)
    }

    override func screenWillDisappear() {
        loadTask?.cancel()
        confirmationTask?.cancel()
    }

    // MARK: Loading

    private var currentContent: WatchCardContent? { contents[scope] }

    private var shownRating: UserRating? {
        guard let facts = currentContent?.facts else { return nil }
        return ratings[facts.ratingKey] ?? facts.servedRating
    }

    private var draft: WatchCardDraft? {
        guard let content = currentContent else { return nil }
        return WatchCardDraft(facts: content.facts, rating: shownRating, take: take, options: options, content: content)
    }

    private func load(_ scope: WatchCardScope) {
        loadTask?.cancel()
        if contents[scope] != nil {
            show(scope)
            return
        }
        setControlsEnabled(false)
        status.show(String(localized: "Loading…"), busy: true)
        retryButton.isHidden = true
        let api = api
        let origin = origin
        loadTask = Task { [weak self] in
            guard let self, let window = self.window else {
                self?.showFailure()
                return
            }
            let loaded = await WatchCardContent.load(scope: scope, origin: origin, api: api, window: window)
            guard !Task.isCancelled else { return }
            if let loaded {
                self.contents[scope] = loaded
                self.show(scope)
            } else {
                self.showFailure()
            }
        }
    }

    private func show(_ scope: WatchCardScope) {
        guard let content = contents[scope] else { return }
        heading.title = content.facts.shareTitle
        status.show(nil)
        retryButton.isHidden = true
        for (candidate, button) in scopeButtons { button.isEnabled = candidate != scope }
        setControlsEnabled(true)
        refreshCard()
        setNeedsLayout()
    }

    private func showFailure() {
        status.show(String(localized: "Couldn't Make the Card"), tone: .error)
        retryButton.isHidden = false
        setControlsEnabled(false)
        setNeedsLayout()
    }

    private func setControlsEnabled(_ enabled: Bool) {
        rateButton.isEnabled = enabled
        linkButton.isEnabled = enabled
        for (_, button) in scopeButtons { button.isEnabled = enabled }
        for (_, button) in styleButtons { button.isEnabled = enabled }
        for (_, _, button) in optionButtons { button.isEnabled = enabled }
    }

    // MARK: Choices

    private func select(_ format: WatchCardFormat) {
        guard options.format != format else { return }
        options.format = format
        options.save()
        for (candidate, button) in formatButtons { button.style = .chip(selected: candidate == format) }
        cardView.format = format
        setNeedsLayout()
    }

    private func switchScope(_ scope: WatchCardScope) {
        guard scope != self.scope else { return }
        self.scope = scope
        for (candidate, button) in scopeButtons { button.style = .chip(selected: candidate == scope) }
        load(scope)
    }

    private func select(_ style: WatchCardStyle) {
        guard options.style != style else { return }
        options.style = style
        options.save()
        for (candidate, button) in styleButtons { button.style = .chip(selected: candidate == style) }
        refreshCard()
    }

    private func toggle(_ id: String) {
        switch id {
        case "rating": options.showsRating.toggle()
        case "scores": options.showsScores.toggle()
        case "details": options.showsDetails.toggle()
        case "watched": options.showsWatched.toggle()
        default: return
        }
        options.save()
        applyOptionsToControls()
        refreshCard()
    }

    private func applyOptionsToControls() {
        for (candidate, button) in formatButtons { button.style = .chip(selected: candidate == options.format) }
        for (candidate, button) in styleButtons { button.style = .chip(selected: candidate == options.style) }
        for entry in optionButtons {
            let shown: Bool
            switch entry.id {
            case "rating": shown = options.showsRating
            case "scores": shown = options.showsScores
            case "details": shown = options.showsDetails
            default: shown = options.showsWatched
            }
            entry.button.style = .chip(selected: shown)
        }
    }

    private func refreshCard() {
        cardView.draft = draft
        cardView.isHidden = draft == nil
        updateRateButton()
        setNeedsLayout()
    }

    private func updateRateButton() {
        let rating = shownRating
        rateButton.symbol = rating == nil ? "star" : "star.fill"
        rateButton.title = rating.map { "\(UserRatingCopy.title) · \($0.text)" } ?? UserRatingCopy.title
    }

    // MARK: Rating

    private func presentRating() {
        guard let window, currentContent != nil else { return }
        let panel = RatingPanelView(title: currentContent?.facts.shareTitle ?? Self.title, halfStars: shownRating?.halfStars,
                                    clearTitle: String(localized: "Clear Rating"))
        panel.onCommit = { [weak self] halfStars in self?.setRating(halfStars.flatMap(UserRating.init(halfStars:))) }
        panel.present(in: window)
    }

    /// Saves the rating at once on the card and then on the server; one the server refuses goes back to what it was.
    private func setRating(_ rating: UserRating?) {
        guard let facts = currentContent?.facts else { return }
        let key = facts.ratingKey
        let previous = ratings[key]
        ratings[key] = rating
        refreshCard()
        let api = api
        Task { [weak self] in
            do {
                try await RatingService.setRating(rating, ratingKey: key, api: api)
            } catch {
                MidgarLog.error("Watch card rating ratingKey=\(key) not saved: \(error.localizedDescription)", category: .networking)
                guard let self, self.ratings[key] == rating else { return }
                self.ratings[key] = previous
                self.refreshCard()
                self.status.show(String(localized: "Couldn’t Update", comment: "Shown when the rating set from the watch card screen was not saved"), tone: .error)
            }
        }
    }

    // MARK: Words

    private func takeChanged(_ text: String) {
        if text.count > WatchCardTake.limit {
            takeEditor.setText(String(text.prefix(WatchCardTake.limit)), notify: false)
        }
        take = text
        refreshCard()
    }

    // MARK: Export

    private enum Export {
        case save, copy
    }

    /// Draws the card at full size and saves it to Pictures or puts it on the clipboard, confirming on the button.
    private func export(_ kind: Export) {
        guard let draft, let window, !isExporting else { return }
        isExporting = true
        let format = options.format
        let title = currentContent?.facts.shareTitle ?? Self.title
        guard let capture = WatchCardScreen.render(draft: draft, format: format, gpu: window.gpu) else {
            isExporting = false
            status.show(String(localized: "Couldn't Make the Card"), tone: .error)
            return
        }
        Task { [weak self] in
            let png = await Task.detached { PNGWriter.encode(linear: capture.pixels, width: capture.width, height: capture.height) }.value
            guard let self else { return }
            defer { self.isExporting = false }
            guard let png else {
                MidgarLog.error("The watch card did not encode as PNG", category: .networking)
                self.status.show(String(localized: "Couldn't Make the Card"), tone: .error)
                return
            }
            switch kind {
            case .copy:
                window.copy(png, mimeType: "image/png")
                self.status.show(nil)
                self.confirm(self.copyButton, title: String(localized: "Copied"), restoring: String(localized: "Copy Image"), symbol: "doc.on.doc")
            case .save:
                await self.save(png, name: "\(title) (\(format.title))")
            }
        }
    }

    /// Copies the link to the title's page, which says what the card shows: the viewer's stars, what they watched, their words.
    private func copyLink() {
        guard let facts = currentContent?.facts else { return }
        let said = facts.sharedTake(rating: shownRating, options: options, words: take)
        ShareLinks.copy(origin, scope: scope, take: said, api: api, from: self)
    }

    private func save(_ png: Data, name: String) async {
        let result = await Task.detached { () -> Result<URL, Error> in
            Result { try PicturesFolder.write(png, named: name) }
        }.value
        switch result {
        case .success(let url):
            MidgarLog.notice("Saved the watch card to \(url.path)", category: .networking)
            status.show(PicturesFolder.displayPath(url))
            confirm(saveButton, title: String(localized: "Saved"), restoring: String(localized: "Save to Pictures"), symbol: "square.and.arrow.down")
        case .failure(let error):
            MidgarLog.error("The watch card could not be saved: \(error.localizedDescription)", category: .networking)
            status.show(String(localized: "Couldn’t Save the Image"), tone: .error)
        }
    }

    /// Shows `title` with a check on `button` for a moment, then puts the button back.
    private func confirm(_ button: ButtonView, title: String, restoring original: String, symbol: Symbol) {
        confirmationTask?.cancel()
        for other in [saveButton, copyButton] where other !== button {
            other.title = other === saveButton ? String(localized: "Save to Pictures") : String(localized: "Copy Image")
            other.symbol = other === saveButton ? "square.and.arrow.down" : "doc.on.doc"
        }
        button.title = title
        button.symbol = "checkmark"
        confirmationTask = Task { [weak self, weak button] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled, let button else { return }
            button.title = original
            button.symbol = symbol
            self?.setNeedsLayout()
        }
        setNeedsLayout()
    }

    /// The card drawn offscreen at its full size on the app's GPU, as linear light; nil when no window could be made.
    static func render(draft: WatchCardDraft, format: WatchCardFormat, gpu: GPU) -> (width: Int, height: Int, pixels: [Float])? {
        let pixels = format.pixelSize
        let view = WatchCardView(draft: draft, format: format)
        guard let offscreen = try? Window(offscreen: Size(width: Float(pixels.width), height: Float(pixels.height)), scale: 1, gpu: gpu, contentView: view) else { return nil }
        offscreen.render()
        return offscreen.capture()
    }

    // MARK: Keys

    override func keyPressed(_ event: KeyEvent) -> Bool {
        guard event.modifiers.contains(.control), event.modifiers.isDisjoint(with: [.alt, .super, .shift]), !event.isRepeat else { return false }
        if event.clipboardCommand == .copy {
            export(.copy)
            return true
        }
        guard let scalar = Unicode.Scalar(event.key.rawValue) else { return false }
        switch Character(scalar).lowercased() {
        case "s":
            export(.save)
            return true
        case "1":
            select(.card)
            return true
        case "2":
            select(.story)
            return true
        case "3":
            select(.square)
            return true
        default:
            return false
        }
    }

    // MARK: Layout

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        let margin = metrics.sideMargin
        let spacing = metrics.tv(14)
        let headingHeight = heading.sizeThatFits(Size(width: bounds.width, height: 0)).height
        heading.frame = Rect(x: 0, y: metrics.tabBarClearance, width: bounds.width, height: headingHeight)
        var top = heading.frame.maxY + metrics.tv(10)

        let statusHeight = status.sizeThatFits(Size(width: bounds.width, height: 0)).height
        status.frame = Rect(x: margin, y: top, width: bounds.width - margin * 2, height: statusHeight)
        top += statusHeight + spacing

        top = placeChipRow([(formatButtons.map(\.button)), scopeButtons.map(\.button)].flatMap { $0 }, from: margin, top: top, spacing: spacing, limit: bounds.width - margin * 2)

        let rateSize = rateButton.sizeThatFits(.zero)
        let editorWidth = bounds.width - margin * 2 - rateSize.width - spacing
        let editorHeight = takeEditor.sizeThatFits(Size(width: editorWidth, height: 0)).height
        let rateRowHeight = max(rateSize.height, editorHeight)
        rateButton.frame = Rect(x: margin, y: top + (rateRowHeight - rateSize.height) / 2, width: rateSize.width, height: rateSize.height)
        takeEditor.frame = Rect(x: margin + rateSize.width + spacing, y: top, width: editorWidth, height: editorHeight)
        top += rateRowHeight + spacing

        top = placeChipRow(styleButtons.map(\.button), from: margin, top: top, spacing: spacing, limit: bounds.width - margin * 2)
        top = placeChipRow(optionButtons.map(\.button), from: margin, top: top, spacing: spacing, limit: bounds.width - margin * 2)

        let actions = (retryButton.isHidden ? [] : [retryButton]) + [saveButton, copyButton] + (linkButton.isHidden ? [] : [linkButton])
        let actionHeight = actions.map { $0.sizeThatFits(.zero).height }.max() ?? 0
        let actionsTop = bounds.height - margin - actionHeight
        let actionsWidth = actions.reduce(Float(0)) { $0 + $1.sizeThatFits(.zero).width } + spacing * Float(actions.count - 1)
        var actionX = bounds.width - margin - actionsWidth
        for button in actions {
            let width = button.sizeThatFits(.zero).width
            button.frame = Rect(x: actionX, y: actionsTop, width: width, height: actionHeight)
            actionX += width + spacing
        }

        let cardTop = top
        let available = actionsTop - spacing - cardTop
        guard available > 0, bounds.width > margin * 2 else {
            cardView.frame = .zero
            return
        }
        let pixels = options.format.pixelSize
        let aspect = Float(pixels.width) / Float(pixels.height)
        let availWidth = bounds.width - margin * 2
        var width = availWidth
        var height = width / aspect
        if height > available {
            height = available
            width = height * aspect
        }
        cardView.frame = Rect(x: margin + (availWidth - width) / 2, y: cardTop + (available - height) / 2, width: width, height: height)
    }

    /// Lays `buttons` out from (`from`, `top`), wrapping onto further rows where the row ends, and returns the top of
    /// what comes after.
    private func placeChipRow(_ buttons: [ButtonView], from: Float, top: Float, spacing: Float, limit: Float) -> Float {
        var x = from
        var rowTop = top
        var rowHeight: Float = 0
        for button in buttons {
            let size = button.sizeThatFits(.zero)
            if x > from, x + size.width > from + limit {
                x = from
                rowTop += rowHeight + spacing
                rowHeight = 0
            }
            button.frame = Rect(x: x, y: rowTop, width: size.width, height: size.height)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return rowTop + rowHeight + spacing
    }
}