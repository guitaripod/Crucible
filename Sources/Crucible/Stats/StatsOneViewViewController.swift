import CrucibleCore
import CrucibleDesign
import CrucibleStats
import CrucibleStatsUI
@preconcurrency import UIKit

/// One View: the page reduced to the blocks the viewer picks, shown exactly as it will be shared, with
/// the format and every block under their control. Choices are kept on the device, so the card is
/// theirs the next time they open it.
final class StatsOneViewViewController: UIViewController {
    private let page: StatsPage
    private let api: APIClient
    private var modules: Set<StatsOneViewModule>
    private var format: StatsOneViewFormat
    private var posters: [String: UIImage] = [:]
    private var renderGeneration = 0
    private var renderTask: Task<Void, Never>?

    private let preview = UIImageView()
    private let previewCard = UIView()
    private let formatControl = UISegmentedControl(items: StatsOneViewFormat.allCases.map(\.title))
    private let modulesStack = UIStackView()
    private let shareButton = UIButton(configuration: .filled())
    private let progress = UIActivityIndicatorView(style: .medium)
    private var previewAspect: NSLayoutConstraint?
    private var switches: [StatsOneViewModule: UISwitch] = [:]
    private var essentialsButton = UIButton()
    private var everythingButton = UIButton()
    private var resetButton = UIButton()
    private let renderer = StatsOneViewRenderer()

    init(page: StatsPage, api: APIClient) {
        self.page = page
        self.api = api
        self.modules = StatsOneViewChoice.modules(for: page)
        self.format = StatsOneViewChoice.format()
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "One View")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.Color.canvas
        navigationItem.largeTitleDisplayMode = .never
        let close = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        close.accessibilityIdentifier = "oneView.close"
        navigationItem.leftBarButtonItem = close
        buildLayout()
        buildModuleRows()
        selectFormat(format, remember: false)
        renderPreview(animated: false)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        renderTask?.cancel()
    }

    // MARK: - Layout

    private func buildLayout() {
        let scroll = UIScrollView()
        scroll.alwaysBounceVertical = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)

        let caption = UILabel()
        caption.text = String(localized: "One card, your picks. Choose the blocks and the shape, then share it.")
        caption.font = Theme.Font.subheadline
        caption.adjustsFontForContentSizeCategory = true
        caption.textColor = Theme.Color.labelSecondary
        caption.numberOfLines = 0

        previewCard.backgroundColor = WrappedInk.canvas
        previewCard.layer.cornerRadius = 20
        previewCard.layer.cornerCurve = .continuous
        previewCard.layer.shadowColor = UIColor.black.cgColor
        previewCard.layer.shadowOpacity = 0.18
        previewCard.layer.shadowRadius = 18
        previewCard.layer.shadowOffset = CGSize(width: 0, height: 10)
        preview.translatesAutoresizingMaskIntoConstraints = false
        preview.contentMode = .scaleAspectFit
        preview.layer.cornerRadius = 20
        preview.layer.cornerCurve = .continuous
        preview.clipsToBounds = true
        preview.accessibilityIdentifier = "oneView.preview"
        preview.isAccessibilityElement = true
        preview.accessibilityTraits = .image
        preview.accessibilityLabel = String(localized: "Preview of your One View card")
        previewCard.addSubview(preview)
        preview.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            preview.topAnchor.constraint(equalTo: previewCard.topAnchor),
            preview.bottomAnchor.constraint(equalTo: previewCard.bottomAnchor),
            preview.leadingAnchor.constraint(equalTo: previewCard.leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: previewCard.trailingAnchor),
        ])
        previewCard.addSubview(progress)
        progress.translatesAutoresizingMaskIntoConstraints = false
        progress.color = Theme.Color.labelSecondary
        NSLayoutConstraint.activate([
            progress.centerXAnchor.constraint(equalTo: previewCard.centerXAnchor),
            progress.centerYAnchor.constraint(equalTo: previewCard.centerYAnchor),
        ])

        let formatTitle = sectionLabel(String(localized: "Shape"))
        formatControl.selectedSegmentIndex = StatsOneViewFormat.allCases.firstIndex(of: format) ?? 0
        formatControl.accessibilityIdentifier = "oneView.format"
        formatControl.addAction(UIAction { [weak self] _ in
            guard let self, let next = StatsOneViewFormat.allCases[safe: formatControl.selectedSegmentIndex] else { return }
            Haptics.selection()
            selectFormat(next, remember: true)
        }, for: .valueChanged)

        essentialsButton = presetButton(String(localized: "Essentials"), identifier: "oneView.preset.essentials") { [weak self] in self?.pickEssentials() }
        everythingButton = presetButton(String(localized: "Everything"), identifier: "oneView.preset.everything") { [weak self] in self?.pickEverything() }
        resetButton = presetButton(String(localized: "Reset"), symbol: "arrow.counterclockwise", identifier: "oneView.reset") { [weak self] in self?.resetToDefaults() }
        resetButton.accessibilityLabel = String(localized: "Reset to defaults")
        let presets = UIStackView(arrangedSubviews: [essentialsButton, everythingButton, UIView(), resetButton])
        presets.axis = .horizontal
        presets.spacing = 8

        let modulesTitle = sectionLabel(String(localized: "Blocks"))
        let modulesHint = UILabel()
        modulesHint.text = String(localized: "Every block can come and go. The card fits itself to what you keep.")
        modulesHint.font = Theme.Font.footnote
        modulesHint.adjustsFontForContentSizeCategory = true
        modulesHint.textColor = Theme.Color.labelTertiary
        modulesHint.numberOfLines = 0

        modulesStack.axis = .vertical
        modulesStack.spacing = 0

        let leftSpacer = UIView()
        let rightSpacer = UIView()
        let previewRow = UIStackView(arrangedSubviews: [leftSpacer, previewCard, rightSpacer])
        previewRow.axis = .horizontal
        previewRow.alignment = .top
        previewRow.distribution = .fill
        leftSpacer.widthAnchor.constraint(equalTo: rightSpacer.widthAnchor).isActive = true
        let cardWidth = previewCard.widthAnchor.constraint(lessThanOrEqualToConstant: 460)
        cardWidth.isActive = true
        let fillWidth = previewCard.widthAnchor.constraint(equalTo: previewRow.widthAnchor)
        fillWidth.priority = .defaultHigh
        fillWidth.isActive = true

        [caption, previewRow, formatTitle, formatControl, modulesTitle, modulesHint, presets, modulesStack].forEach(stack.addArrangedSubview)
        stack.setCustomSpacing(12, after: caption)
        stack.setCustomSpacing(8, after: formatTitle)
        stack.setCustomSpacing(10, after: formatControl)
        stack.setCustomSpacing(6, after: modulesTitle)
        stack.setCustomSpacing(8, after: modulesHint)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -72),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -20),
        ])

        let footer = UIView()
        footer.backgroundColor = Theme.Color.canvas
        footer.translatesAutoresizingMaskIntoConstraints = false
        let hairline = UIView()
        hairline.backgroundColor = Theme.Color.separator
        hairline.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(hairline)
        let locked = ProAccess.shared.showsLocks
        var shareConfig = ThemeButton.primaryConfiguration(title: String(localized: "Share"), symbol: locked ? ProLock.symbolName : "square.and.arrow.up")
        shareConfig.showsActivityIndicator = false
        shareButton.configuration = shareConfig
        shareButton.accessibilityIdentifier = "oneView.share"
        shareButton.accessibilityHint = locked ? String(localized: "Requires Crucible Pro") : nil
        shareButton.addAction(UIAction { [weak self] _ in self?.share() }, for: .primaryActionTriggered)
        shareButton.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(shareButton)
        view.addSubview(footer)

        NSLayoutConstraint.activate([
            footer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            footer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -64),
            hairline.topAnchor.constraint(equalTo: footer.topAnchor),
            hairline.leadingAnchor.constraint(equalTo: footer.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: footer.trailingAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 0.5),
            shareButton.topAnchor.constraint(equalTo: footer.topAnchor, constant: 8),
            shareButton.leadingAnchor.constraint(equalTo: footer.leadingAnchor, constant: 20),
            shareButton.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -20),
            shareButton.heightAnchor.constraint(equalToConstant: Theme.Size.primaryButtonHeight),
        ])

        updateAspect()
    }

    private func sectionLabel(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text.uppercased()
        label.font = Theme.Font.caption2
        label.adjustsFontForContentSizeCategory = true
        label.textColor = Theme.Color.labelTertiary
        return label
    }

    private func presetButton(_ title: String, symbol: String? = nil, identifier: String, action: @escaping () -> Void) -> UIButton {
        let button = UIButton(configuration: presetConfiguration(title: title, symbol: symbol, selected: false))
        button.isPointerInteractionEnabled = true
        button.accessibilityIdentifier = identifier
        button.addAction(UIAction { _ in action() }, for: .primaryActionTriggered)
        return button
    }

    /// A preset pill: glass while it is a choice, filled with the accent while the card is exactly that preset.
    private func presetConfiguration(title: String, symbol: String?, selected: Bool) -> UIButton.Configuration {
        var config = selected ? UIButton.Configuration.filled() : ThemeButton.glassConfiguration(title: title, symbol: symbol)
        config.title = title
        config.cornerStyle = .capsule
        if selected {
            config.baseBackgroundColor = Theme.Color.accent
            config.baseForegroundColor = .black
        }
        if let symbol {
            config.image = UIImage(systemName: symbol)
            config.imagePadding = 6
            config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .footnote, scale: .medium)
        }
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var next = attributes
            next.font = Theme.Font.subheadline
            return next
        }
        config.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 14, bottom: 7, trailing: 14)
        return config
    }

    /// Lights the preset the card matches and lets Reset act only when something differs from the defaults.
    private func refreshPresets() {
        let available = availableModules
        let essentials = essentialsSet
        essentialsButton.configuration = presetConfiguration(title: String(localized: "Essentials"), symbol: nil, selected: modules == essentials)
        everythingButton.configuration = presetConfiguration(title: String(localized: "Everything"), symbol: nil, selected: modules == available && modules != essentials)
        essentialsButton.accessibilityTraits = modules == essentials ? [.button, .selected] : .button
        everythingButton.accessibilityTraits = modules == available ? [.button, .selected] : .button
        let defaults = StatsOneViewModule.defaults(for: page.range).intersection(available)
        resetButton.isEnabled = modules != (defaults.isEmpty ? available : defaults) || format != .portrait
    }

    private var availableModules: Set<StatsOneViewModule> {
        Set(StatsOneViewModule.allCases.filter { $0.isAvailable(in: page) })
    }

    private var essentialsSet: Set<StatsOneViewModule> {
        let picked = StatsOneViewModule.essentials.intersection(availableModules)
        return picked.isEmpty ? availableModules : picked
    }

    private func buildModuleRows() {
        modulesStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        switches = [:]
        for module in StatsOneViewModule.allCases {
            let available = module.isAvailable(in: page)
            let row = ModuleRow(module: module)

            let symbol = UIImageView(image: UIImage(systemName: module.systemImage))
            symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            symbol.tintColor = available ? Theme.Color.accent : Theme.Color.labelTertiary
            symbol.contentMode = .center
            symbol.translatesAutoresizingMaskIntoConstraints = false

            let title = UILabel()
            title.text = module.title
            title.font = Theme.Font.body
            title.adjustsFontForContentSizeCategory = true
            title.textColor = available ? Theme.Color.label : Theme.Color.labelTertiary

            let caption = UILabel()
            caption.text = available ? moduleCaption(module) : String(localized: "Nothing in this range")
            caption.font = Theme.Font.footnote
            caption.adjustsFontForContentSizeCategory = true
            caption.textColor = Theme.Color.labelTertiary
            caption.numberOfLines = 1

            let text = UIStackView(arrangedSubviews: [title, caption])
            text.axis = .vertical
            text.spacing = 1

            let toggle = UISwitch()
            toggle.isOn = modules.contains(module)
            toggle.isEnabled = available
            toggle.onTintColor = Theme.Color.accent
            toggle.accessibilityLabel = module.title
            toggle.accessibilityIdentifier = "oneView.module.\(module.rawValue)"
            toggle.addAction(UIAction { [weak self] _ in self?.toggle(module, on: toggle.isOn) }, for: .valueChanged)
            switches[module] = toggle

            let rowStack = UIStackView(arrangedSubviews: [symbol, text, toggle])
            rowStack.axis = .horizontal
            rowStack.spacing = 12
            rowStack.alignment = .center
            rowStack.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(rowStack)
            let rowTap = UITapGestureRecognizer(target: self, action: #selector(rowTapped(_:)))
            rowTap.delegate = self
            row.addGestureRecognizer(rowTap)
            NSLayoutConstraint.activate([
                rowStack.topAnchor.constraint(equalTo: row.topAnchor, constant: 10),
                rowStack.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -10),
                rowStack.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 2),
                rowStack.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -2),
                symbol.widthAnchor.constraint(equalToConstant: 24),
            ])
            modulesStack.addArrangedSubview(row)
            if module != StatsOneViewModule.allCases.last {
                let divider = UIView()
                divider.backgroundColor = Theme.Color.separator
                divider.translatesAutoresizingMaskIntoConstraints = false
                divider.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
                modulesStack.addArrangedSubview(divider)
            }
        }
    }

    private func moduleCaption(_ module: StatsOneViewModule) -> String {
        switch module {
        case .hours: return String(localized: "Your big number and the period")
        case .vitals: return String(localized: "Days, streak, shows, movies")
        case .titles: return String(localized: "The three most-watched posters")
        case .taste: return String(localized: "Your genres and their share")
        case .rhythm: return String(localized: "The activity map and the best day")
        case .libraries: return String(localized: "Where the plays came from")
        }
    }

    // MARK: - State

    private func selectFormat(_ next: StatsOneViewFormat, remember: Bool) {
        format = next
        if let index = StatsOneViewFormat.allCases.firstIndex(of: next) {
            formatControl.selectedSegmentIndex = index
        }
        updateAspect()
        refreshPresets()
        if remember {
            StatsOneViewChoice.remember(modules, format: next)
            renderPreview(animated: true)
        }
    }

    private func updateAspect() {
        previewAspect?.isActive = false
        let ratio = format.size.height / format.size.width
        let constraint = previewCard.heightAnchor.constraint(equalTo: previewCard.widthAnchor, multiplier: ratio)
        constraint.priority = .required
        constraint.isActive = true
        previewAspect = constraint
        view.layoutIfNeeded()
    }

    private func toggle(_ module: StatsOneViewModule, on: Bool) {
        if on {
            modules.insert(module)
        } else {
            modules.remove(module)
            if modules.isEmpty {
                modules.insert(module)
                switches[module]?.setOn(true, animated: true)
                Haptics.error()
                refreshPresets()
                return
            }
        }
        StatsOneViewChoice.remember(modules, format: format)
        Haptics.selection()
        refreshPresets()
        renderPreview(animated: true)
    }

    /// A tap anywhere on a block's row flips it, the way a settings row does, so the words and the
    /// switch both answer; a tap that lands on the switch itself is left to the switch.
    @objc private func rowTapped(_ tap: UITapGestureRecognizer) {
        guard let row = tap.view as? ModuleRow, let toggle = switches[row.module], toggle.isEnabled else { return }
        toggle.setOn(!toggle.isOn, animated: true)
        toggle.sendActions(for: .valueChanged)
    }

    private func pickEssentials() {
        modules = essentialsSet
        applyPreset()
    }

    private func pickEverything() {
        modules = availableModules
        applyPreset()
    }

    private func resetToDefaults() {
        StatsOneViewChoice.reset()
        modules = StatsOneViewChoice.modules(for: page)
        if modules.isEmpty { modules = availableModules }
        selectFormat(StatsOneViewChoice.format(), remember: false)
        applyPreset()
        StatsOneViewChoice.reset()
    }

    private func applyPreset() {
        for (module, toggle) in switches {
            toggle.setOn(modules.contains(module), animated: true)
        }
        StatsOneViewChoice.remember(modules, format: format)
        Haptics.selection()
        refreshPresets()
        renderPreview(animated: true)
    }

    // MARK: - Rendering

    private func renderPreview(animated: Bool) {
        renderTask?.cancel()
        renderGeneration += 1
        let generation = renderGeneration
        let content = StatsOneView(page: page, modules: modules)
        preview.accessibilityValue = content.summary
        if preview.image == nil { progress.startAnimating() }
        renderTask = Task { [weak self] in
            guard let self else { return }
            var loaded = posters
            for thumb in content.titleThumbs where loaded[thumb] == nil {
                if let image = await ImageLoader.shared.loadImage(path: thumb, width: 480) {
                    loaded[thumb] = image
                }
            }
            guard !Task.isCancelled, generation == renderGeneration else { return }
            posters = loaded
            let image = renderer.render(content, format: format, posters: loaded)
            guard !Task.isCancelled, generation == renderGeneration else { return }
            progress.stopAnimating()
            let apply = { self.preview.image = image }
            if animated, !UIAccessibility.isReduceMotionEnabled {
                UIView.transition(with: preview, duration: 0.22, options: .transitionCrossDissolve, animations: apply)
            } else {
                apply()
            }
        }
    }

    // MARK: - Share

    private func share() {
        guard ProAccess.shared.hasFullAccess else {
            ProAccess.shared.requestUnlock(.yearInReviewPoster) { [weak self] unlocked in
                guard unlocked else { return }
                self?.share()
            }
            return
        }
        guard let image = preview.image else { return }
        let content = StatsOneView(page: page, modules: modules)
        let activity = UIActivityViewController(activityItems: [image, content.summary], applicationActivities: nil)
        if let popover = activity.popoverPresentationController {
            popover.sourceView = shareButton
            popover.sourceRect = shareButton.bounds
        }
        Haptics.success()
        present(activity, animated: true)
    }
}

/// A block's row: the symbol, the words and their switch, and a tap of its own anywhere along it.
private final class ModuleRow: UIView {
    let module: StatsOneViewModule

    init(module: StatsOneViewModule) {
        self.module = module
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

extension StatsOneViewViewController: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var view = touch.view
        while let current = view {
            if current is UISwitch { return false }
            view = current.superview
        }
        return true
    }
}
