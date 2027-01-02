import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// Two small glass buttons on the right edge of the player: one opens Crucible's own player menu (subtitles, audio, the sleep
/// timer, chapters), the other makes a clip of what is on screen, because the system player has no place for either. They show with a tap on the
/// video, like the system's controls, and fade a few seconds later; while the film is paused they stay, as the system's do, and with VoiceOver on
/// always.
@MainActor
final class PlayerMoreButton: NSObject, UIGestureRecognizerDelegate {
    private static let size: CGFloat = 44
    /// As long as the system keeps its own controls up after a tap. Were these to stay longer, the next tap would bring those back and take
    /// these away.
    private static let visibleFor: Duration = .seconds(3)

    private let column = UIStackView()
    private let button = MenuButton(configuration: .plain())
    private let clipButton = UIButton(configuration: .plain())
    private var hideTask: Task<Void, Never>?
    private var tap: UITapGestureRecognizer?
    private var tappedControl = false
    private let makeMenu: @MainActor () -> UIMenu
    private let isPaused: @MainActor () -> Bool

    init(
        onClip: @escaping @MainActor () -> Void, isPaused: @escaping @MainActor () -> Bool, makeMenu: @escaping @MainActor () -> UIMenu
    ) {
        self.makeMenu = makeMenu
        self.isPaused = isPaused
        super.init()
        clipButton.addAction(UIAction { _ in onClip() }, for: .primaryActionTriggered)
    }

    /// What a panel opened from the menu hangs from.
    var anchor: UIView { button }

    func install(in host: UIView, listeningOn playerView: UIView) {
        button.showsMenuAsPrimaryAction = true
        button.onMenu = { [weak self] open in if open { self?.letGoOfTheKeyboard() } }
        button.menu = makeMenu()
        button.accessibilityLabel = String(localized: "More", comment: "Accessibility label of the player's own menu button")
        button.accessibilityIdentifier = "player.more"
        button.isPointerInteractionEnabled = true
        button.addAction(UIAction { [weak self] _ in self?.keepVisible() }, for: .menuActionTriggered)
        clipButton.accessibilityLabel = ClipStudioCopy.make
        clipButton.accessibilityIdentifier = "player.clip"
        clipButton.isPointerInteractionEnabled = true
        column.axis = .vertical
        column.spacing = 12
        column.addArrangedSubview(plate(for: clipButton, symbol: ClipStudioCopy.symbol))
        column.addArrangedSubview(plate(for: button, symbol: "ellipsis"))
        column.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(column)
        NSLayoutConstraint.activate([
            column.trailingAnchor.constraint(equalTo: host.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            column.centerYAnchor.constraint(equalTo: host.safeAreaLayoutGuide.centerYAnchor),
        ])
        let recognizer = UITapGestureRecognizer(target: nil, action: nil)
        recognizer.cancelsTouchesInView = false
        recognizer.delegate = self
        recognizer.addTarget(self, action: #selector(videoTapped))
        playerView.addGestureRecognizer(recognizer)
        tap = recognizer
        setVisible(UIAccessibility.isVoiceOverRunning, animated: false)
    }

    /// A glass circle with `button` and its symbol in it.
    private func plate(for button: UIButton, symbol: String) -> UIView {
        let glass = Glass.effectView(fallback: .systemThinMaterialDark, interactive: true)
        glass.clipsToBounds = true
        if #available(iOS 26.0, *) {
            glass.cornerConfiguration = .capsule()
        } else {
            glass.layer.cornerRadius = Self.size / 2
        }
        button.configuration?.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold))
        button.configuration?.baseForegroundColor = .white
        button.translatesAutoresizingMaskIntoConstraints = false
        glass.contentView.addSubview(button)
        NSLayoutConstraint.activate([
            glass.widthAnchor.constraint(equalToConstant: Self.size),
            glass.heightAnchor.constraint(equalToConstant: Self.size),
            button.topAnchor.constraint(equalTo: glass.contentView.topAnchor),
            button.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor),
            button.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor),
        ])
        return glass
    }

    /// Rebuilds the menu, so it shows the sleep timer as it stands now.
    func refreshMenu() {
        button.menu = makeMenu()
    }

    /// Since iOS 27 a menu can be searched by typing, so over a first responder (the system player is one) it brings the software
    /// keyboard up over the film.
    private func letGoOfTheKeyboard() {
        button.window?.endEditing(true)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    func remove() {
        hideTask?.cancel()
        if let tap { tap.view?.removeGestureRecognizer(tap) }
        column.removeFromSuperview()
    }

    /// The tap recognizer must not take taps from the system's own controls; it only listens.
    nonisolated func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }

    nonisolated func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        MainActor.assumeIsolated {
            tappedControl = sequence(first: touch.view, next: { $0?.superview }).contains { $0 is UIControl }
            return true
        }
    }

    @objc private func videoTapped() {
        refreshMenu()
        guard !tappedControl else { return showAgain() }
        let showing = column.alpha > 0.5
        setVisible(!showing || UIAccessibility.isVoiceOverRunning, animated: true)
        if !showing { scheduleHide() }
    }

    /// A tap on one of the system's own controls keeps them all up, so these stay with them.
    private func showAgain() {
        setVisible(true, animated: true)
        scheduleHide()
    }

    private func keepVisible() {
        hideTask?.cancel()
        scheduleHide()
    }

    private func scheduleHide() {
        hideTask?.cancel()
        guard !UIAccessibility.isVoiceOverRunning else { return }
        hideTask = Task { @MainActor [weak self] in
            repeat { try? await Task.sleep(for: Self.visibleFor) } while !Task.isCancelled && self?.isPaused() == true
            guard !Task.isCancelled else { return }
            self?.setVisible(false, animated: true)
        }
    }

    private func setVisible(_ visible: Bool, animated: Bool) {
        let apply = { [column] in column.alpha = visible ? 1 : 0 }
        column.isUserInteractionEnabled = visible
        if animated, !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: apply)
        } else {
            apply()
        }
    }
}

/// A menu of audio or subtitle tracks; image-based subtitles are listed but cannot be picked.
@MainActor
enum PlayerTrackMenu {
    static func menu(title: String, symbol: String, options: [TrackOption], select: @escaping @MainActor (Int?) -> Void) -> UIMenu {
        let actions = options.map { option in
            let action = UIAction(title: option.title, subtitle: option.detail, state: option.isSelected ? .on : .off) { _ in select(option.id) }
            if !option.isEnabled { action.attributes.insert(.disabled) }
            return action
        }
        return UIMenu(title: title, image: UIImage(systemName: symbol), children: actions)
    }
}

/// The player menu's sleep timer section, shared with the keyboard command.
@MainActor
enum PlayerSleepMenu {
    static func menu(timer: SleepTimer?, isEpisode: Bool, set: @escaping @MainActor (SleepTimerChoice?) -> Void) -> UIMenu {
        let off = UIAction(title: SleepTimer.off, state: timer == nil ? .on : .off) { _ in set(nil) }
        let choices = SleepTimerChoice.all.map { choice in
            UIAction(title: choice.title(isEpisode: isEpisode), state: timer?.choice == choice ? .on : .off) { _ in
                Haptics.selection()
                set(choice)
            }
        }
        let title = timer?.menuTitle(isEpisode: isEpisode) ?? SleepTimer.title
        return UIMenu(title: title, image: UIImage(systemName: timer == nil ? "moon.zzz" : "moon.zzz.fill"), children: [off] + choices)
    }
}
