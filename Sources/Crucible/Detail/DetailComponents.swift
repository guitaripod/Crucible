import CrucibleCore
import CrucibleDesign
import CrucibleIntelligence
@preconcurrency import UIKit

/// Ember primary pill, then a 52pt glass download ring, a 52pt glass watched toggle or watchlist bookmark and a 52pt glass
/// star for the viewer's rating.
struct DetailActionsConfiguration: UIContentConfiguration {
    var primaryTitle: String = String(localized: "Play")
    var primarySymbol: String = "play.fill"
    var primaryAccessibilityLabel: String?
    var isPrimaryEnabled = true
    var downloadState: DownloadRingButton.State?
    var downloadAccessibilityLabel: String?
    var downloadMenu: UIMenu?
    var downloadMenuIsPrimary = false
    var isWatched = false
    var watchedMenu: UIMenu?
    var watchedAccessibilityLabel: String?
    var userRating: UserRating?
    /// The viewer has their stars blurred, so the button only says there is a rating.
    var coversRating = false
    var isRatable = true
    /// Whether a title the server holds shows the watched toggle; a discovery title turns it off.
    var showsWatchState = true
    /// Whether the title is on the viewer's watchlist; nil keeps the watchlist button off the row.
    var watchlist: Bool?
    var watchlistAccessibilityLabel: String?
    var onPrimary: (() -> Void)?
    var onDownload: ((UIView) -> Void)?
    var onToggleWatched: (() -> Void)?
    var onToggleWatchlist: (() -> Void)?
    var onRate: ((UIView) -> Void)?

    func makeContentView() -> UIView & UIContentView {
        DetailActionsContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DetailActionsConfiguration {
        self
    }
}

final class DetailActionsContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let primaryButton = ThemeButton.primary(title: String(localized: "Play"), symbol: "play.fill")
    private let downloadWrap = UIView()
    private let downloadBackground = UIButton(configuration: ThemeButton.glassConfiguration())
    private let downloadRing = DownloadRingButton()
    private let watchedButton = ThemeButton.icon(symbol: "checkmark.circle", label: String(localized: "Mark Watched"), size: Theme.Size.primaryButtonHeight)
    private let watchlistButton = ThemeButton.icon(
        symbol: "bookmark",
        label: String(localized: "Watchlist", comment: "Accessibility label of the button that puts a discovery title on the Trakt watchlist"),
        size: Theme.Size.primaryButtonHeight
    )
    private let rateButton = ThemeButton.icon(symbol: "star", label: UserRatingCopy.rate, size: Theme.Size.primaryButtonHeight)
    private var appliedPrimary: (String, String, Bool)?

    init(configuration: DetailActionsConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()

        primaryButton.setContentHuggingPriority(.defaultLow, for: .horizontal)
        primaryButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        primaryButton.addAction(UIAction { [weak self] _ in
            guard let config = self?.configuration as? DetailActionsConfiguration else { return }
            Haptics.light()
            config.onPrimary?()
        }, for: .primaryActionTriggered)

        downloadBackground.isUserInteractionEnabled = false
        downloadBackground.isAccessibilityElement = false
        downloadBackground.translatesAutoresizingMaskIntoConstraints = false
        downloadRing.diameter = 34
        downloadRing.translatesAutoresizingMaskIntoConstraints = false
        downloadRing.addAction(UIAction { [weak self] _ in
            guard let self, let config = self.configuration as? DetailActionsConfiguration else { return }
            config.onDownload?(self.downloadRing)
        }, for: .primaryActionTriggered)
        downloadWrap.addSubview(downloadBackground)
        downloadWrap.addSubview(downloadRing)
        downloadWrap.translatesAutoresizingMaskIntoConstraints = false

        watchedButton.addAction(UIAction { [weak self] _ in
            guard let config = self?.configuration as? DetailActionsConfiguration, config.watchedMenu == nil else { return }
            Haptics.light()
            config.onToggleWatched?()
        }, for: .primaryActionTriggered)

        watchlistButton.addAction(UIAction { [weak self] _ in
            guard let config = self?.configuration as? DetailActionsConfiguration else { return }
            Haptics.light()
            config.onToggleWatchlist?()
        }, for: .primaryActionTriggered)

        rateButton.addAction(UIAction { [weak self] _ in
            guard let self, let config = self.configuration as? DetailActionsConfiguration else { return }
            Haptics.light()
            config.onRate?(self.rateButton)
        }, for: .primaryActionTriggered)

        let stack = UIStackView(arrangedSubviews: [primaryButton, downloadWrap, watchedButton, watchlistButton, rateButton])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        let side = Theme.Size.primaryButtonHeight
        NSLayoutConstraint.activate([
            downloadWrap.widthAnchor.constraint(equalToConstant: side),
            downloadWrap.heightAnchor.constraint(equalToConstant: side),
            downloadBackground.topAnchor.constraint(equalTo: downloadWrap.topAnchor),
            downloadBackground.leadingAnchor.constraint(equalTo: downloadWrap.leadingAnchor),
            downloadBackground.trailingAnchor.constraint(equalTo: downloadWrap.trailingAnchor),
            downloadBackground.bottomAnchor.constraint(equalTo: downloadWrap.bottomAnchor),
            downloadRing.topAnchor.constraint(equalTo: downloadWrap.topAnchor),
            downloadRing.leadingAnchor.constraint(equalTo: downloadWrap.leadingAnchor),
            downloadRing.trailingAnchor.constraint(equalTo: downloadWrap.trailingAnchor),
            downloadRing.bottomAnchor.constraint(equalTo: downloadWrap.bottomAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.m),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Theme.Space.m),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let config = configuration as? DetailActionsConfiguration,
              appliedPrimary?.2 != isTight(for: config.primaryTitle, sideButtons: sideButtonCount(for: config)) else { return }
        apply()
    }

    /// Whether the primary button's title would be cut short with its usual padding and symbol beside the round buttons it
    /// shows, as on the narrowest iPhones and the folded iPhone Duo; the padding and the symbol then give way before the
    /// title does.
    private func isTight(for title: String, sideButtons: Int) -> Bool {
        guard bounds.width > 0 else { return false }
        let side = Theme.Size.primaryButtonHeight
        let room = bounds.width - 2 * Theme.Space.m - CGFloat(sideButtons) * (side + 10)
        let needed = (title as NSString).size(withAttributes: [.font: Theme.Font.buttonLabel]).width + 16 + 8 + 48
        return room < needed
    }

    /// The round buttons the row shows beside the primary one: a download ring, a watched toggle or a watchlist bookmark,
    /// and a star.
    private func sideButtonCount(for config: DetailActionsConfiguration) -> Int {
        var count = 0
        if config.downloadState != nil { count += 1 }
        if config.watchlist != nil || config.showsWatchState { count += 1 }
        if config.isRatable { count += 1 }
        return count
    }

    private func apply() {
        guard let config = configuration as? DetailActionsConfiguration else { return }
        let tight = isTight(for: config.primaryTitle, sideButtons: sideButtonCount(for: config))
        if appliedPrimary?.0 != config.primaryTitle || appliedPrimary?.1 != config.primarySymbol || appliedPrimary?.2 != tight {
            appliedPrimary = (config.primaryTitle, config.primarySymbol, tight)
            let title = tight ? config.primaryTitle.replacingOccurrences(of: " · ", with: "\u{00A0}·\u{00A0}") : config.primaryTitle
            var primary = ThemeButton.primaryConfiguration(title: title, symbol: config.primarySymbol)
            primary.titleLineBreakMode = tight ? .byWordWrapping : .byTruncatingTail
            if tight {
                primary.contentInsets.leading = Theme.Space.s
                primary.contentInsets.trailing = Theme.Space.s
                primary.image = nil
            }
            primaryButton.configuration = primary
            primaryButton.titleLabel?.numberOfLines = tight ? 0 : 1
            primaryButton.titleLabel?.textAlignment = .center
        }
        primaryButton.isEnabled = config.isPrimaryEnabled
        primaryButton.accessibilityLabel = config.primaryAccessibilityLabel ?? config.primaryTitle

        if let state = config.downloadState {
            downloadWrap.isHidden = false
            downloadRing.set(state)
            downloadRing.menu = config.downloadMenu
            downloadRing.showsMenuAsPrimaryAction = config.downloadMenuIsPrimary
            if let label = config.downloadAccessibilityLabel {
                downloadRing.accessibilityLabel = label
            }
        } else {
            downloadWrap.isHidden = true
        }

        let showsWatchlist = config.watchlist != nil
        watchedButton.isHidden = showsWatchlist || !config.showsWatchState
        watchlistButton.isHidden = !showsWatchlist
        if let watchlist = config.watchlist {
            var bookmark = watchlistButton.configuration ?? ThemeButton.glassConfiguration()
            bookmark.image = UIImage(
                systemName: watchlist ? "bookmark.fill" : "bookmark",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .medium)
            )
            watchlistButton.configuration = bookmark
            watchlistButton.menu = nil
            watchlistButton.showsMenuAsPrimaryAction = false
            watchlistButton.accessibilityLabel = config.watchlistAccessibilityLabel ?? String(localized: "Watchlist", comment: "Accessibility label of the button that puts a discovery title on the Trakt watchlist")
        }

        let symbol = config.isWatched ? "eye.slash" : "checkmark.circle"
        var watched = watchedButton.configuration ?? ThemeButton.glassConfiguration()
        watched.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .medium))
        watchedButton.configuration = watched
        watchedButton.menu = config.watchedMenu
        watchedButton.showsMenuAsPrimaryAction = config.watchedMenu != nil
        watchedButton.accessibilityLabel = config.watchedAccessibilityLabel ?? WatchedService.title(isWatched: config.isWatched)

        rateButton.isHidden = !config.isRatable
        var rate = rateButton.configuration ?? ThemeButton.glassConfiguration()
        let star = UIImage(
            systemName: config.userRating == nil ? "star" : "star.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .medium)
        )
        rate.image = config.userRating == nil ? star : star?.withTintColor(Theme.Color.accent, renderingMode: .alwaysOriginal)
        rateButton.configuration = rate
        rateButton.accessibilityLabel = UserRatingCopy.accessibilityLabel(for: config.userRating, isCovered: config.coversRating && config.userRating != nil)
    }
}

/// Ember progress bar with a trailing "1 h 12 m left".
struct DetailProgressConfiguration: UIContentConfiguration {
    var progress: Double = 0
    var text: String = ""
    var accessibilityText: String = ""

    func makeContentView() -> UIView & UIContentView {
        DetailProgressContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DetailProgressConfiguration {
        self
    }
}

final class DetailProgressContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let bar = ProgressBar()
    private let label = UILabel()

    init(configuration: DetailProgressConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        bar.style = .onSurface
        bar.setContentHuggingPriority(.defaultLow, for: .horizontal)
        label.font = Theme.Font.caption1Regular
        label.adjustsFontForContentSizeCategory = true
        label.textColor = Theme.Color.labelSecondary
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)

        let stack = UIStackView(arrangedSubviews: [bar, label])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = Theme.Space.s
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.m),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Theme.Space.m),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            bar.heightAnchor.constraint(equalToConstant: 4),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .updatesFrequently
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        guard let config = configuration as? DetailProgressConfiguration else { return }
        bar.progress = config.progress
        label.text = config.text
        accessibilityLabel = config.accessibilityText
    }
}

/// A leading-aligned row of glass pills, e.g. "Go to Show" and "Next Episode".
struct DetailPillsConfiguration: UIContentConfiguration {
    struct Pill {
        var title: String
        var symbol: String
        var accessibilityLabel: String?
        var action: () -> Void
    }

    var pills: [Pill] = []

    func makeContentView() -> UIView & UIContentView {
        DetailPillsContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DetailPillsConfiguration {
        self
    }
}

final class DetailPillsContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let stack = UIStackView()

    init(configuration: DetailPillsConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.m),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Theme.Space.m),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        guard let config = configuration as? DetailPillsConfiguration else { return }
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for pill in config.pills {
            var buttonConfig = ThemeButton.glassConfiguration(title: pill.title, symbol: pill.symbol)
            buttonConfig.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)
            buttonConfig.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
            buttonConfig.titleLineBreakMode = .byTruncatingTail
            buttonConfig.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var outgoing = incoming
                outgoing.font = Theme.Font.subheadlineSemibold
                return outgoing
            }
            let button = UIButton(configuration: buttonConfig)
            button.isPointerInteractionEnabled = true
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Size.minTarget).isActive = true
            button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            button.accessibilityLabel = pill.accessibilityLabel ?? pill.title
            let action = pill.action
            button.addAction(UIAction { _ in
                Haptics.selection()
                action()
            }, for: .primaryActionTriggered)
            stack.addArrangedSubview(button)
        }
    }
}

/// Side-by-side glass "Audio" and "Subtitles" menu buttons.
struct DetailTracksConfiguration: UIContentConfiguration {
    var audioValue: String?
    var audioMenu: UIMenu?
    var subtitleValue: String?
    var subtitleMenu: UIMenu?

    func makeContentView() -> UIView & UIContentView {
        DetailTracksContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DetailTracksConfiguration {
        self
    }
}

final class DetailTracksContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let audioButton = ThemeButton.menuButton(caption: String(localized: "Audio"), value: "")
    private let subtitleButton = ThemeButton.menuButton(caption: String(localized: "Subtitles"), value: "")

    init(configuration: DetailTracksConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        let stack = UIStackView(arrangedSubviews: [audioButton, subtitleButton])
        stack.axis = .horizontal
        stack.distribution = .fillEqually
        stack.alignment = .fill
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.m),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Theme.Space.m),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            audioButton.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Size.minTarget),
        ])
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        guard let config = configuration as? DetailTracksConfiguration else { return }
        configure(audioButton, caption: String(localized: "Audio"), value: config.audioValue, menu: config.audioMenu)
        configure(subtitleButton, caption: String(localized: "Subtitles"), value: config.subtitleValue, menu: config.subtitleMenu)
    }

    private func configure(_ button: UIButton, caption: String, value: String?, menu: UIMenu?) {
        guard let value, let menu else {
            button.isHidden = true
            return
        }
        button.isHidden = false
        ThemeButton.configureMenuButton(button, caption: caption, value: value)
        button.configuration?.subtitleLineBreakMode = .byWordWrapping
        button.menu = menu
        button.showsMenuAsPrimaryAction = true
    }
}

/// Overview clamped to a few lines with an ember "more" toggle that expands in place.
struct DetailOverviewConfiguration: UIContentConfiguration {
    var text: String = ""
    var collapsedLines: Int = 4
    var isExpanded = false
    var isTruncatable = false
    var onToggle: (() -> Void)?
    /// Names the description for its translation into the reader's language, which it offers or shows when it is in
    /// another; nil keeps it as written.
    var translationKey: String?
    /// Shows the synopsis, which is blurred while this is set; `text` is a stand-in for it then.
    var onReveal: (() -> Void)?

    func makeContentView() -> UIView & UIContentView {
        DetailOverviewContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DetailOverviewConfiguration {
        self
    }

    static func attributedText(_ text: String) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        return NSAttributedString(string: text, attributes: [
            .font: Theme.Font.subheadline,
            .foregroundColor: Theme.Color.labelSecondary,
            .paragraphStyle: paragraph,
        ])
    }

    /// Whether `text` needs more than `lines` lines at `width`, so the toggle is only offered when it does something.
    @MainActor
    static func needsTruncation(_ text: String, width: CGFloat, lines: Int) -> Bool {
        guard width > 0, !text.isEmpty else { return false }
        let attributed = attributedText(text)
        let full = attributed.boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        ).height
        let lineHeight = Theme.Font.subheadline.lineHeight + 4
        return full > lineHeight * CGFloat(lines) + 1
    }
}

final class DetailOverviewContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let label = CoverableLabel()
    private let reveal = UIControl()
    private let toggleButton = UIButton(configuration: .plain())
    private let translationButton = TranslationLineButton()
    private var translationObservers: [NSObjectProtocol] = []
    private var measuredWidth: CGFloat = 0

    init(configuration: DetailOverviewConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        label.adjustsFontForContentSizeCategory = true
        label.lineBreakMode = .byTruncatingTail

        var buttonConfig = UIButton.Configuration.plain()
        buttonConfig.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 12)
        buttonConfig.baseForegroundColor = Theme.Color.accentText
        buttonConfig.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = Theme.Font.subheadlineSemibold
            return outgoing
        }
        toggleButton.configuration = buttonConfig
        toggleButton.contentHorizontalAlignment = .leading
        toggleButton.isPointerInteractionEnabled = true
        toggleButton.addAction(UIAction { [weak self] _ in
            guard let config = self?.configuration as? DetailOverviewConfiguration else { return }
            Haptics.selection()
            (config.onReveal ?? config.onToggle)?()
        }, for: .primaryActionTriggered)
        reveal.translatesAutoresizingMaskIntoConstraints = false
        reveal.addAction(UIAction { [weak self] _ in
            guard let onReveal = (self?.configuration as? DetailOverviewConfiguration)?.onReveal else { return }
            Haptics.light()
            onReveal()
        }, for: .touchUpInside)

        translationButton.accessibilityIdentifier = "detail.overview.translation"
        translationButton.addAction(UIAction { [weak self] _ in self?.translationTapped() }, for: .primaryActionTriggered)

        let stack = UIStackView(arrangedSubviews: [label, toggleButton, translationButton])
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        addSubview(reveal)
        NSLayoutConstraint.activate([
            reveal.topAnchor.constraint(equalTo: label.topAnchor),
            reveal.bottomAnchor.constraint(equalTo: label.bottomAnchor),
            reveal.leadingAnchor.constraint(equalTo: label.leadingAnchor),
            reveal.trailingAnchor.constraint(equalTo: label.trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.m),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Theme.Space.m),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            label.widthAnchor.constraint(equalTo: stack.widthAnchor),
            toggleButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 32),
        ])
        apply()
        observeTranslations()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        translationObservers.forEach(NotificationCenter.default.removeObserver)
    }

    /// Shows the description's translation as it lands, growing the cell to fit.
    private func observeTranslations() {
        let refresh: @Sendable (Notification) -> Void = { [weak self] note in
            let key = note.object as? String
            MainActor.assumeIsolated {
                guard let self, let translationKey = self.translationKey, key == nil || key == translationKey else { return }
                self.apply()
                self.invalidateIntrinsicContentSize()
            }
        }
        translationObservers = [
            NotificationCenter.default.addObserver(forName: .translationChanged, object: nil, queue: .main, using: refresh),
            NotificationCenter.default.addObserver(forName: .translationPreferencesChanged, object: nil, queue: .main, using: refresh),
        ]
    }

    /// The description's key with its words in it, so an edited description is translated afresh.
    private var translationKey: String? {
        guard let config = configuration as? DetailOverviewConfiguration, let key = config.translationKey, config.onReveal == nil else { return nil }
        return "\(key).\(config.text.hashValue)"
    }

    /// Measures again once the width is known or changes, since a translation can need more lines than the description
    /// the page measured.
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width != measuredWidth else { return }
        measuredWidth = bounds.width
        let toggleWasHidden = toggleButton.isHidden
        apply()
        if toggleButton.isHidden != toggleWasHidden { invalidateIntrinsicContentSize() }
    }

    private func translationTapped() {
        guard let config = configuration as? DetailOverviewConfiguration, let key = translationKey else { return }
        let center = TranslationCenter.shared
        switch translationButton.phase {
        case .offer, .failed: center.translate(key: key, text: config.text)
        case .translated, .original: center.toggleOriginal(key: key)
        case .translating, .none: break
        }
        Haptics.light()
    }

    private func apply() {
        guard let config = configuration as? DetailOverviewConfiguration else { return }
        let translation = translationKey.map { TranslationCenter.shared.presentation(key: $0, text: config.text) } ?? .none
        let text = translation.showsTranslation ? translation.translation.map { TraktCommentText($0).plainText } ?? config.text : config.text
        translationButton.show(translation)
        let isCovered = config.onReveal != nil
        label.numberOfLines = config.isExpanded && !isCovered ? 0 : config.collapsedLines
        label.show(CoverableText(standIn: text, isCovered: isCovered), styled: DetailOverviewConfiguration.attributedText)
        label.accessibilityLabel = isCovered ? CoverCopy.spokenSynopsis : nil
        reveal.isHidden = !isCovered
        let width = bounds.width - 2 * Theme.Space.m
        let truncatable = text == config.text || width <= 0 ? config.isTruncatable
            : DetailOverviewConfiguration.needsTruncation(text, width: width, lines: config.collapsedLines)
        toggleButton.isHidden = !truncatable && !isCovered
        toggleButton.configuration?.image = isCovered ? UIImage(systemName: "eye", withConfiguration: UIImage.SymbolConfiguration(font: Theme.Font.subheadlineSemibold, scale: .small)) : nil
        toggleButton.configuration?.imagePadding = 6
        toggleButton.configuration?.title = isCovered ? CoverCopy.openSynopsis : config.isExpanded ? String(localized: "less") : String(localized: "more")
        toggleButton.accessibilityLabel = isCovered ? CoverCopy.openSynopsis : config.isExpanded ? String(localized: "Show less") : String(localized: "Show more")
        toggleButton.accessibilityHint = isCovered ? CoverCopy.openHint : nil
        toggleButton.accessibilityIdentifier = isCovered ? "detail.overview.reveal" : "detail.overview.toggle"
    }
}

/// Plain, non-interactive capsule chips (genres) in a horizontally scrolling row.
struct DetailChipsConfiguration: UIContentConfiguration {
    var chips: [String] = []
    var accessibilityPrefix = String(localized: "Genres")

    func makeContentView() -> UIView & UIContentView {
        DetailChipsContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DetailChipsConfiguration {
        self
    }
}

final class DetailChipsContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private var appliedChips: [String]?

    init(configuration: DetailChipsConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.spacing = Theme.Space.xs
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)
        addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: Theme.Space.m),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -Theme.Space.m),
            scrollView.frameLayoutGuide.heightAnchor.constraint(equalTo: stack.heightAnchor),
        ])
        isAccessibilityElement = true
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        guard let config = configuration as? DetailChipsConfiguration else { return }
        accessibilityLabel = String(localized: "\(config.accessibilityPrefix): \(config.chips.joined(separator: ", "))")
        guard config.chips != appliedChips else { return }
        appliedChips = config.chips
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        config.chips.forEach { stack.addArrangedSubview(Self.makeChip($0)) }
    }

    private static func makeChip(_ text: String) -> UIView {
        let chip = DetailCapsuleChip()
        chip.label.text = text
        return chip
    }
}

/// A 34pt capsule on the raised surface with a hairline edge.
final class DetailCapsuleChip: UIView {
    let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Theme.Color.surfaceRaised
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        layer.borderColor = Theme.Color.separator.cgColor
        label.font = Theme.Font.chip
        label.adjustsFontForContentSizeCategory = true
        label.textColor = Theme.Color.label
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 34),
        ])
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: DetailCapsuleChip, _: UITraitCollection) in
            view.layer.borderColor = Theme.Color.separator.cgColor
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }
}

/// One cell of the two-column "Details" grid: hairline top border, uppercase key, value.
struct DetailFactConfiguration: UIContentConfiguration {
    var key: String = ""
    var value: String = ""

    func makeContentView() -> UIView & UIContentView {
        DetailFactContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DetailFactConfiguration {
        self
    }
}

final class DetailFactContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let hairline = UIView()
    private let keyLabel = UILabel()
    private let valueLabel = UILabel()

    init(configuration: DetailFactConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        hairline.backgroundColor = Theme.Color.separator
        hairline.translatesAutoresizingMaskIntoConstraints = false
        keyLabel.adjustsFontForContentSizeCategory = true
        keyLabel.numberOfLines = 1
        valueLabel.font = Theme.Font.subheadline
        valueLabel.adjustsFontForContentSizeCategory = true
        valueLabel.textColor = Theme.Color.label
        valueLabel.numberOfLines = 0

        let stack = UIStackView(arrangedSubviews: [keyLabel, valueLabel])
        stack.axis = .vertical
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hairline)
        addSubview(stack)
        NSLayoutConstraint.activate([
            hairline.topAnchor.constraint(equalTo: topAnchor),
            hairline.leadingAnchor.constraint(equalTo: leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: trailingAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 1),
            stack.topAnchor.constraint(equalTo: hairline.bottomAnchor, constant: Theme.Space.xs),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
        ])
        isAccessibilityElement = true
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        guard let config = configuration as? DetailFactConfiguration else { return }
        keyLabel.attributedText = DetailFormat.eyebrow(config.key, color: Theme.Color.labelTertiary)
        valueLabel.text = config.value
        accessibilityLabel = String(localized: "\(config.key), \(config.value)")
    }
}

/// Show season row: a glass "Season 2 ⌄" menu capsule and a "3 of 10 watched" footnote.
struct DetailSeasonBarConfiguration: UIContentConfiguration {
    var seasonTitle: String = ""
    var menu: UIMenu?
    var watchedText: String?

    func makeContentView() -> UIView & UIContentView {
        DetailSeasonBarContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DetailSeasonBarConfiguration {
        self
    }
}

final class DetailSeasonBarContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let seasonButton = UIButton()
    private let watchedLabel = UILabel()

    init(configuration: DetailSeasonBarConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        seasonButton.showsMenuAsPrimaryAction = true
        seasonButton.isPointerInteractionEnabled = true
        seasonButton.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        seasonButton.setContentHuggingPriority(.required, for: .horizontal)
        watchedLabel.font = Theme.Font.footnote
        watchedLabel.adjustsFontForContentSizeCategory = true
        watchedLabel.textColor = Theme.Color.labelSecondary
        watchedLabel.textAlignment = .right
        watchedLabel.numberOfLines = 2
        watchedLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let stack = UIStackView(arrangedSubviews: [seasonButton, watchedLabel])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = Theme.Space.s
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.m),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Theme.Space.m),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            seasonButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 40),
        ])
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        guard let config = configuration as? DetailSeasonBarConfiguration else { return }
        var buttonConfig = ThemeButton.glassConfiguration(title: config.seasonTitle)
        buttonConfig.image = UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold))
        buttonConfig.imagePlacement = .trailing
        buttonConfig.imagePadding = 8
        buttonConfig.contentInsets = NSDirectionalEdgeInsets(top: 9, leading: 16, bottom: 9, trailing: 14)
        buttonConfig.titleLineBreakMode = .byTruncatingTail
        buttonConfig.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = Theme.Font.scaled(.callout, 16, .semibold, maximum: 24)
            return outgoing
        }
        seasonButton.configuration = buttonConfig
        seasonButton.menu = config.menu
        seasonButton.isEnabled = config.menu != nil
        seasonButton.accessibilityLabel = String(localized: "\(config.seasonTitle), choose season")
        watchedLabel.text = config.watchedText
        watchedLabel.isHidden = config.watchedText == nil
    }
}
