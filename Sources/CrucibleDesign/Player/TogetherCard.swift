import CrucibleCore
import UIKit

/// What a group says over the picture: who came or went, and, while the picture stands still for someone else's player, that it does. A glass
/// line under the top edge that takes no touches and no focus, and that goes again by itself.
@MainActor
package final class TogetherCard: UIView {
    private static let readingTime: Duration = .seconds(3)
    /// Under the system player's own buttons on an iPhone or iPad; Apple TV has none up there.
    private static let topInset: CGFloat = Theme.metric(phone: CGFloat(64), tv: 0)

    private let glass = Glass.effectView(fallback: .dark)
    private let symbol = UIImageView()
    private let label = UILabel()
    private var watch: TogetherWatch?
    private var reading: Task<Void, Never>?

    package static func install(in host: UIView) -> TogetherCard {
        let card = TogetherCard()
        card.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(card)
        let safe = host.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: safe.topAnchor, constant: topInset),
            card.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: Theme.Space.m),
        ])
        return card
    }

    private init() {
        super.init(frame: .zero)
        alpha = 0
        isUserInteractionEnabled = false
        overrideUserInterfaceStyle = .dark
        isAccessibilityElement = true
        accessibilityIdentifier = "player.together"
        build()
        watch = TogetherWatch { [weak self] change in
            guard let word = Together.shared.word(for: change) else { return }
            self?.take(word)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func take(_ word: TogetherWord) {
        reading?.cancel()
        switch word {
        case .say(let text, let name):
            show(text, symbol: name)
            reading = Task { [weak self] in
                try? await Task.sleep(for: Self.readingTime)
                guard !Task.isCancelled else { return }
                self?.hide()
            }
        case .stand(let text, let name): show(text, symbol: name)
        case .rest: hide()
        }
    }

    private func show(_ text: String, symbol name: String) {
        label.text = text
        symbol.image = UIImage(systemName: name)
        accessibilityLabel = text
        UIAccessibility.post(notification: .announcement, argument: text)
        superview?.bringSubviewToFront(self)
        fade(to: 1)
    }

    private func hide() { fade(to: 0) }

    private func fade(to alpha: CGFloat) {
        UIView.animate(withDuration: 0.3, delay: 0, options: .beginFromCurrentState) { self.alpha = alpha }
    }

    private func build() {
        glass.clipsToBounds = true
        glass.layer.cornerCurve = .continuous
        glass.layer.cornerRadius = Theme.Radius.l
        glass.translatesAutoresizingMaskIntoConstraints = false
        label.font = Theme.metric(phone: Theme.Font.subheadlineSemibold, tv: Theme.Font.headline)
        label.textColor = Theme.Color.onArt
        label.numberOfLines = 2
        symbol.tintColor = Theme.Color.onArt
        symbol.contentMode = .scaleAspectFit
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: label.font)
        symbol.setContentCompressionResistancePriority(.required, for: .horizontal)
        symbol.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [symbol, label])
        row.alignment = .center
        row.spacing = Theme.Space.s
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)
        glass.contentView.addSubview(row)
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: glass.contentView.topAnchor, constant: Theme.Space.s),
            row.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor, constant: -Theme.Space.s),
            row.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor, constant: Theme.Space.m),
            row.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor, constant: -Theme.Space.m),
        ])
    }
}
