import CrucibleDesign
import UIKit

/// A short word over the picture that something the viewer asked for was done: glass in the top corner, gone by itself. It takes no focus.
@MainActor
final class TVPlayerNote: UIView {
    private static let reading: Duration = .seconds(6)

    private let glass = Glass.effectView(fallback: .dark)
    private var leaving: Task<Void, Never>?

    /// Shows the note in `host`, in place of one that is still there.
    static func show(_ title: String, detail: String?, symbol: String, in host: UIView) {
        host.subviews.compactMap { $0 as? TVPlayerNote }.forEach { $0.leave() }
        let note = TVPlayerNote(title, detail: detail, symbol: symbol)
        note.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(note)
        NSLayoutConstraint.activate([
            note.topAnchor.constraint(equalTo: host.safeAreaLayoutGuide.topAnchor),
            note.trailingAnchor.constraint(equalTo: host.safeAreaLayoutGuide.trailingAnchor),
        ])
        host.layoutIfNeeded()
        note.arrive()
        UIAccessibility.post(notification: .announcement, argument: [title, detail].compactMap { $0 }.joined(separator: ". "))
    }

    private init(_ title: String, detail: String?, symbol: String) {
        super.init(frame: .zero)
        alpha = 0
        isUserInteractionEnabled = false
        overrideUserInterfaceStyle = .dark
        isAccessibilityElement = true
        accessibilityIdentifier = "player.note"
        accessibilityLabel = [title, detail].compactMap { $0 }.joined(separator: ", ")
        let icon = UIImageView(image: UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 34, weight: .semibold)))
        icon.tintColor = Theme.Color.accent
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        let (name, line) = (UILabel(), UILabel())
        name.text = title
        name.font = Theme.Font.headline
        name.textColor = Theme.Color.onArt
        line.text = detail
        line.font = Theme.Font.callout
        line.textColor = Theme.Color.onArtSecondary
        line.isHidden = detail == nil
        for label in [name, line] { label.numberOfLines = 0 }
        let texts = UIStackView(arrangedSubviews: [name, line])
        texts.axis = .vertical
        texts.spacing = Theme.Space.xxs / 2
        let row = UIStackView(arrangedSubviews: [icon, texts])
        row.alignment = .center
        row.spacing = Theme.Space.m
        row.translatesAutoresizingMaskIntoConstraints = false
        glass.clipsToBounds = true
        glass.layer.cornerRadius = Theme.Radius.l
        glass.layer.cornerCurve = .continuous
        glass.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)
        glass.contentView.addSubview(row)
        NSLayoutConstraint.activate([
            texts.widthAnchor.constraint(lessThanOrEqualToConstant: 620),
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

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func arrive() {
        transform = UIAccessibility.isReduceMotionEnabled ? .identity : CGAffineTransform(translationX: 0, y: -24)
        UIView.animate(withDuration: 0.45, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0) {
            self.alpha = 1
            self.transform = .identity
        }
        leaving = Task { [weak self] in
            try? await Task.sleep(for: Self.reading)
            guard !Task.isCancelled else { return }
            self?.leave()
        }
    }

    private func leave() {
        leaving?.cancel()
        UIView.animate(withDuration: 0.3) { self.alpha = 0 } completion: { [weak self] _ in self?.removeFromSuperview() }
    }
}
