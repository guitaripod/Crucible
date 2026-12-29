import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// Eye Comfort's switch over whatever is on screen, a playing film included, for the seconds after Play/Pause was held or the
/// player's button pressed. Left and right go from Off to Evening to Bedtime, up and down make the light brighter or darker,
/// Play/Pause goes to the other light again, and it leaves by itself once the remote rests, or at once on Select or Back.
@MainActor
final class TVEyeComfortSwitchViewController: UIViewController {
    private static let shown: Duration = .seconds(4)
    /// How many of a slider's steps one click or swipe moves the brightness.
    private static let stepsPerClick = 2

    private let card = TVEyeComfortCard()
    private var pad: TVRemotePad?
    private var watch: EyeComfortWatch?
    private var leaving: Task<Void, Never>?

    /// One press of Eye Comfort, with the switch brought up over the screen under `root`, or kept up when it already is.
    static func press(over root: UIViewController) {
        EyeComfort.press()
        let top = TVNavigation.topmost(over: root)
        if let open = top as? TVEyeComfortSwitchViewController { return open.stayLonger() }
        guard !(top is UIAlertController) else { return }
        top.present(TVEyeComfortSwitchViewController(), animated: TVMotion.animationsEnabled)
    }

    init() {
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] { [card] }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.accessibilityIdentifier = "eyeComfort.switch"
        card.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(card)
        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            card.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
        ])
        pad = TVRemotePad(on: view, takes: { _ in true }, onStep: { [weak self] in self?.step($0) })
        for (press, action) in [(UIPress.PressType.select, #selector(leave)), (.menu, #selector(leave)), (.playPause, #selector(pressedAgain))] {
            let tap = UITapGestureRecognizer(target: self, action: action)
            tap.allowedPressTypes = [NSNumber(value: press.rawValue)]
            view.addGestureRecognizer(tap)
        }
        watch = EyeComfortWatch { [weak self] in self?.card.refresh() }
        card.refresh()
        stayLonger()
    }

    private func step(_ direction: TVRemotePad.Direction) {
        stayLonger()
        switch direction {
        case .left: EyeComfort.step(-1)
        case .right: EyeComfort.step(1)
        case .up: EyeComfort.adjust(.brightness, of: Preferences.eyeComfort, by: Self.stepsPerClick)
        case .down: EyeComfort.adjust(.brightness, of: Preferences.eyeComfort, by: -Self.stepsPerClick)
        }
    }

    @objc private func pressedAgain() {
        stayLonger()
        EyeComfort.press()
    }

    private func stayLonger() {
        leaving?.cancel()
        leaving = Task { [weak self] in
            try? await Task.sleep(for: Self.shown)
            guard !Task.isCancelled else { return }
            self?.leave()
        }
    }

    /// Goes, unless something was put over it meanwhile, which a dismissal would take away instead.
    @objc private func leave() {
        guard presentedViewController == nil else { return stayLonger() }
        leaving?.cancel()
        guard !isBeingDismissed else { return }
        presentingViewController?.dismiss(animated: TVMotion.animationsEnabled)
    }
}

/// The switch's face: the three places with the one that is on lit, the brightness of its light, and what the remote does.
private final class TVEyeComfortCard: UIView {
    private static let gaugeSize = CGSize(width: 420, height: 12)

    private var places: [(level: EyeComfort.Level, view: Place)] = []
    private let gauge = TVGauge()
    private let percent = UILabel()
    private let brightness = UIStackView()

    init() {
        super.init(frame: .zero)
        overrideUserInterfaceStyle = .dark
        build()
        isAccessibilityElement = true
        accessibilityLabel = EyeComfortCopy.title
        accessibilityHint = EyeComfortCopy.hint
        accessibilityIdentifier = "eyeComfort.card"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var canBecomeFocused: Bool { true }

    func refresh() {
        let level = Preferences.eyeComfort
        for place in places { place.view.isLit = place.level == level }
        let value = EyeComfort.value(.brightness, of: level)
        gauge.show(level == .off ? 1 : EyeComfort.fraction(.brightness, of: level), track: UIColor.white.withAlphaComponent(0.18), animated: true)
        percent.text = EyeComfortCopy.percent(value)
        TVMotion.animate { self.brightness.alpha = level == .off ? 0.35 : 1 }
        let spoken = level == .off ? level.title : "\(level.title), \(EyeComfortCopy.title(.brightness)) \(EyeComfortCopy.percent(value))"
        guard accessibilityValue != spoken else { return }
        accessibilityValue = spoken
        UIAccessibility.post(notification: .announcement, argument: spoken)
    }

    private func build() {
        let glass = Glass.effectView(fallback: .dark)
        glass.clipsToBounds = true
        glass.layer.cornerRadius = Theme.Radius.hero
        glass.layer.cornerCurve = .continuous
        glass.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)

        places = EyeComfort.Level.allCases.map { ($0, Place($0)) }
        let row = UIStackView(arrangedSubviews: places.map(\.view))
        row.spacing = Theme.Space.xs
        row.distribution = .fillEqually

        let icon = UIImageView(image: UIImage(systemName: EyeComfortCopy.symbol(.brightness)))
        icon.tintColor = Theme.Color.onArt
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: TVFont.cardSubtitle)
        percent.font = .monospacedDigitSystemFont(ofSize: TVFont.cardSubtitle.pointSize, weight: .semibold)
        percent.textColor = Theme.Color.onArt
        percent.textAlignment = .right
        [icon, gauge, percent].forEach(brightness.addArrangedSubview)
        brightness.alignment = .center
        brightness.spacing = Theme.Space.s

        let hint = UILabel()
        hint.text = EyeComfortCopy.hint
        hint.font = TVFont.artCaption
        hint.textColor = Theme.Color.onArt.withAlphaComponent(0.7)
        hint.textAlignment = .center

        let stack = UIStackView(arrangedSubviews: [row, brightness, hint])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = Theme.Space.s
        stack.translatesAutoresizingMaskIntoConstraints = false
        glass.contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: glass.contentView.topAnchor, constant: Theme.Space.m),
            stack.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor, constant: -Theme.Space.m),
            stack.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor, constant: Theme.Space.l),
            stack.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor, constant: -Theme.Space.l),
            gauge.widthAnchor.constraint(equalToConstant: Self.gaugeSize.width),
            gauge.heightAnchor.constraint(equalToConstant: Self.gaugeSize.height),
            percent.widthAnchor.constraint(greaterThanOrEqualToConstant: 84),
        ])
    }

    /// One of the three: its symbol over its name on a plate that lights up while it is on.
    private final class Place: UIView {
        private static let size = CGSize(width: 230, height: 132)
        private let icon = UIImageView()
        private let name = UILabel()

        var isLit = false {
            didSet {
                guard isLit != oldValue else { return }
                TVMotion.dissolve(self, duration: TVMetrics.Duration.focus) { self.paint() }
            }
        }

        init(_ level: EyeComfort.Level) {
            super.init(frame: .zero)
            layer.cornerRadius = Theme.Radius.m
            layer.cornerCurve = .continuous
            icon.image = UIImage(systemName: level.symbol)
            icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 40, weight: .semibold)
            icon.contentMode = .center
            name.text = level.title
            name.font = TVFont.cardTitle
            name.textAlignment = .center
            name.adjustsFontSizeToFitWidth = true
            name.minimumScaleFactor = 0.7
            let stack = UIStackView(arrangedSubviews: [icon, name])
            stack.axis = .vertical
            stack.spacing = Theme.Space.xxs
            stack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(stack)
            NSLayoutConstraint.activate([
                widthAnchor.constraint(greaterThanOrEqualToConstant: Self.size.width),
                heightAnchor.constraint(equalToConstant: Self.size.height),
                stack.centerYAnchor.constraint(equalTo: centerYAnchor),
                stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.xs),
                stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Theme.Space.xs),
            ])
            paint()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        private func paint() {
            backgroundColor = isLit ? TVColor.focusFill : .clear
            let ink = isLit ? TVColor.onFocusFill : Theme.Color.onArt
            icon.tintColor = ink
            name.textColor = ink
        }
    }
}
